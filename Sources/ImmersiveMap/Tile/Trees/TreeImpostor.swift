// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import simd

/// A kind's shadow on the ground, in the model's metres about the trunk's
/// foot: the mirror of `TreeShadowShape` in Trees.metal. The quad a tree's
/// shadow draws as and the picture on it are both laid out by this, so the
/// two agree.
struct TreeShadowShape: Equatable {
    /// The unit direction the shadow falls in, then how far a point slides
    /// towards the sun for each metre of its height.
    var axis: SIMD4<Float>
    /// The model's radius, and how far the top's shadow falls from the foot.
    var extent: SIMD4<Float>

    /// `lightDirection` points towards the light. The sun never below a
    /// fifth of the sky, so a shadow stays in bounds whatever the settings
    /// say.
    init(lightDirection: SIMD3<Float>, radiusMetres: Float, heightMetres: Float) {
        let length = simd_length(lightDirection)
        let light = length > 1e-6 ? lightDirection / length : SIMD3<Float>(0, 0, 1)
        let slide = SIMD2<Float>(light.x, light.y) / max(light.z, 0.2)
        let reach = simd_length(slide)
        let fall = reach > 1e-5 ? -slide / reach : SIMD2<Float>(1, 0)
        axis = SIMD4<Float>(fall.x, fall.y, slide.x, slide.y)
        extent = SIMD4<Float>(radiusMetres, reach * heightMetres, 0, 0)
    }
}

/// Mirror of `TreeImpostorBake` in Trees.metal.
struct TreeImpostorBakeUniform {
    var shape: SIMD4<Float>
    var angles: SIMD4<Float>
}

/// The flat pictures of one tree model, drawn from the model itself on the
/// GPU: what a tree far from the camera draws as, a quad of four vertices
/// for the model's hundreds, and the shadow every tree of the kind lays on
/// the ground.
///
/// The sprite's pictures are `elevationCount` heights of the camera, from
/// the horizon to straight above, times `azimuthCount` sides of the tree,
/// one layer each. They hold no colour: where each point faces (`normals`,
/// in the picture's own axes, the alpha the tree's cover) and where in the
/// tree it lies (`shading`: how far up its part, and whether it is of the
/// trunk), so the frame colours and lights a sprite as it does the model.
/// The shadow's picture is the model laid on the ground along the sun's
/// rays, drawn again when the sun moves.
final class TreeImpostor {
    static let elevationCount = 7
    static let azimuthCount = 4
    /// The side of a sprite's picture, in texels: a tree draws as a sprite
    /// while it is lower on the screen than a few dozen pixels.
    static let side = 64
    static let shadowWidth = 64
    static let shadowHeight = 128
    static let normalsPixelFormat: MTLPixelFormat = .rgba8Unorm
    static let shadingPixelFormat: MTLPixelFormat = .rg8Unorm
    static let shadowPixelFormat: MTLPixelFormat = .r8Unorm
    static let depthPixelFormat: MTLPixelFormat = .depth32Float
    /// The share of the model's radius the pictures leave empty about it, so
    /// a picture's edge texels are empty and a quad's edge shows nothing.
    private static let radiusMargin: Float = 1.06
    /// How far up the tree the middle of its crown is taken to be: the
    /// sprite's plane passes through it.
    private static let centreHeightShare: Float = 0.6

    let mesh: TreeModelMesh
    let normals: MTLTexture
    let shading: MTLTexture
    let shadow: MTLTexture
    let radiusMetres: Float
    let heightMetres: Float
    var centreHeightMetres: Float { heightMetres * Self.centreHeightShare }

    /// Whether the sprite's pictures are drawn, and the shadow the shadow's
    /// picture is of. Both are of frames that were committed
    /// (`frameCommitted`): a frame dropped after its passes were encoded
    /// drew nothing.
    private(set) var hasPictures = false
    private(set) var drawnShadow: TreeShadowShape?
    private var pendingPictures = false
    private var pendingShadow: TreeShadowShape?

    init?(mesh: TreeModelMesh, device: MTLDevice) {
        let pictures = MTLTextureDescriptor()
        pictures.textureType = .type2DArray
        pictures.width = Self.side
        pictures.height = Self.side
        pictures.arrayLength = Self.elevationCount * Self.azimuthCount
        pictures.mipmapLevelCount = Self.mipmapLevelCount(width: Self.side, height: Self.side)
        pictures.usage = [.renderTarget, .shaderRead]
        pictures.storageMode = .private
        pictures.pixelFormat = Self.normalsPixelFormat
        let normals = device.makeTexture(descriptor: pictures)
        pictures.pixelFormat = Self.shadingPixelFormat
        let shading = device.makeTexture(descriptor: pictures)

        let shadowDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.shadowPixelFormat,
                                                                        width: Self.shadowWidth,
                                                                        height: Self.shadowHeight,
                                                                        mipmapped: true)
        shadowDescriptor.usage = [.renderTarget, .shaderRead]
        shadowDescriptor.storageMode = .private
        guard let normals, let shading, let shadow = device.makeTexture(descriptor: shadowDescriptor) else { return nil }
        normals.label = "TreeImpostorNormals"
        shading.label = "TreeImpostorShading"
        shadow.label = "TreeShadowPicture"
        self.mesh = mesh
        self.normals = normals
        self.shading = shading
        self.shadow = shadow
        radiusMetres = max(mesh.contents.radiusMetres, 0.01) * Self.radiusMargin
        heightMetres = mesh.contents.heightMetres
    }

    private static func mipmapLevelCount(width: Int, height: Int) -> Int {
        Int(log2(Double(max(width, height)))) + 1
    }

    func shadowShape(lightDirection: SIMD3<Float>) -> TreeShadowShape {
        TreeShadowShape(lightDirection: lightDirection, radiusMetres: radiusMetres, heightMetres: heightMetres)
    }

    /// Whether this frame may draw the kind's sprites and shadows: their
    /// pictures are drawn, or are being drawn by this frame's own command
    /// buffer (`encodeMissing`).
    var canDrawSprites: Bool { hasPictures || pendingPictures }
    func canDrawShadow(_ shape: TreeShadowShape) -> Bool { drawnShadow == shape || pendingShadow == shape }

    /// Encodes into the frame's command buffer, ahead of its passes, the
    /// pictures the frame needs and has not: the sprite's once, the
    /// shadow's for each new direction of the sun.
    func encodeMissing(lightDirection: SIMD3<Float>,
                       commandBuffer: MTLCommandBuffer,
                       pipeline: TreePipeline,
                       brush: MTLTexture?,
                       depthTexture: MTLTexture) {
        pendingPictures = false
        pendingShadow = nil
        let near = mesh.contents.levels[0]
        func drawModel(_ encoder: MTLRenderCommandEncoder) {
            encoder.setCullMode(.none)
            encoder.setVertexBuffer(mesh.buffer, offset: near.vertexOffset, index: 0)
            encoder.drawIndexedPrimitives(type: .triangle,
                                          indexCount: near.indexCount,
                                          indexType: .uint16,
                                          indexBuffer: mesh.buffer,
                                          indexBufferOffset: near.indexOffset)
        }
        var didDraw = false
        if hasPictures == false {
            for elevationIndex in 0..<Self.elevationCount {
                let elevation = Float(elevationIndex) / Float(Self.elevationCount - 1) * .pi / 2
                for azimuthIndex in 0..<Self.azimuthCount {
                    let turn = Float(azimuthIndex) / Float(Self.azimuthCount) * 2 * .pi
                    let pass = MTLRenderPassDescriptor()
                    let layer = elevationIndex * Self.azimuthCount + azimuthIndex
                    pass.colorAttachments[0].texture = normals
                    pass.colorAttachments[0].slice = layer
                    pass.colorAttachments[0].loadAction = .clear
                    pass.colorAttachments[0].storeAction = .store
                    // Facing the camera, and no cover.
                    pass.colorAttachments[0].clearColor = MTLClearColor(red: 0.5, green: 0.5, blue: 1, alpha: 0)
                    pass.colorAttachments[1].texture = shading
                    pass.colorAttachments[1].slice = layer
                    pass.colorAttachments[1].loadAction = .clear
                    pass.colorAttachments[1].storeAction = .store
                    pass.colorAttachments[1].clearColor = MTLClearColor(red: 0.5, green: 0, blue: 0, alpha: 0)
                    pass.depthAttachment.texture = depthTexture
                    pass.depthAttachment.loadAction = .clear
                    pass.depthAttachment.storeAction = .dontCare
                    pass.depthAttachment.clearDepth = 1
                    guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { continue }
                    encoder.label = "TreeImpostorBake"
                    var uniform = TreeImpostorBakeUniform(shape: SIMD4<Float>(radiusMetres, heightMetres, 0, 0),
                                                          angles: SIMD4<Float>(sin(elevation), cos(elevation), sin(turn), cos(turn)))
                    encoder.setRenderPipelineState(pipeline.impostorBakePipelineState)
                    encoder.setFragmentTexture(brush, index: 0)
                    encoder.setDepthStencilState(pipeline.bakeDepthState)
                    encoder.setVertexBytes(&uniform, length: MemoryLayout<TreeImpostorBakeUniform>.stride, index: 1)
                    drawModel(encoder)
                    encoder.endEncoding()
                }
            }
            pendingPictures = true
            didDraw = true
        }
        var shape = shadowShape(lightDirection: lightDirection)
        if drawnShadow != shape {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = shadow
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .store
            pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) {
                encoder.label = "TreeShadowBake"
                encoder.setRenderPipelineState(pipeline.shadowBakePipelineState)
                encoder.setVertexBytes(&shape, length: MemoryLayout<TreeShadowShape>.stride, index: 1)
                drawModel(encoder)
                encoder.endEncoding()
                pendingShadow = shape
                didDraw = true
            }
        }
        guard didDraw, let blit = commandBuffer.makeBlitCommandEncoder() else { return }
        blit.label = "TreeImpostorMipmaps"
        if pendingPictures {
            blit.generateMipmaps(for: normals)
            blit.generateMipmaps(for: shading)
        }
        if pendingShadow != nil {
            blit.generateMipmaps(for: shadow)
        }
        blit.endEncoding()
    }

    /// The frame that encoded the pictures was committed.
    func frameCommitted() {
        if pendingPictures {
            hasPictures = true
            pendingPictures = false
        }
        if let pendingShadow {
            drawnShadow = pendingShadow
            self.pendingShadow = nil
        }
    }
}

/// The impostors of the tree models that have landed, one a kind, made as
/// the models land and drawn by the frames that need them. Used from the
/// render loop only, like the subsystem that owns it.
final class TreeImpostorStore {
    private var impostors: [ImmersiveMapTreeKind: TreeImpostor] = [:]
    private var depthTexture: MTLTexture?

    func impostor(of kind: ImmersiveMapTreeKind) -> TreeImpostor? {
        impostors[kind]
    }

    /// Makes the impostors of `meshes` that have none, and encodes the
    /// pictures this frame needs ahead of its passes.
    func prepare(meshes: [ImmersiveMapTreeKind: TreeModelMesh],
                 lightDirection: SIMD3<Float>,
                 commandBuffer: MTLCommandBuffer,
                 pipeline: TreePipeline) {
        let device = commandBuffer.device
        if depthTexture == nil {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: TreeImpostor.depthPixelFormat,
                                                                      width: TreeImpostor.side,
                                                                      height: TreeImpostor.side,
                                                                      mipmapped: false)
            descriptor.usage = .renderTarget
            descriptor.storageMode = .private
            depthTexture = device.makeTexture(descriptor: descriptor)
            depthTexture?.label = "TreeImpostorBakeDepth"
        }
        guard let depthTexture else { return }
        for (kind, mesh) in meshes {
            if impostors[kind]?.mesh !== mesh {
                impostors[kind] = TreeImpostor(mesh: mesh, device: device)
            }
            impostors[kind]?.encodeMissing(lightDirection: lightDirection,
                                           commandBuffer: commandBuffer,
                                           pipeline: pipeline,
                                           brush: pipeline.brushes[kind],
                                           depthTexture: depthTexture)
        }
    }

    func frameCommitted() {
        for impostor in impostors.values {
            impostor.frameCommitted()
        }
    }
}
