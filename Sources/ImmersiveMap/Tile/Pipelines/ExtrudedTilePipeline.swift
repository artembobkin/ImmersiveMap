// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import MetalKit

final class ExtrudedTilePipeline {
    /// Opaque building geometry, straight into the world pass.
    let pipelineState: MTLRenderPipelineState
    /// Depth-only replay of the same geometry from the light's camera into the
    /// shadow map. No color attachments and no fragment stage: the placeIn
    /// clip rides on the vertex stage's clip distances.
    let shadowPipelineState: MTLRenderPipelineState
    /// The same two with the ground relief (TileExtruded.metal,
    /// kExtrudedRelief): each building lifted by its tile's lifts in
    /// metres at vertex buffer 4, times the world units a metre spans at
    /// vertex buffer 5, for the tiles whose terrain is in.
    let reliefPipelineState: MTLRenderPipelineState
    let reliefShadowPipelineState: MTLRenderPipelineState
    /// The buildings with a look (`BuildingLook`, TileExtruded.metal's look
    /// entries), on the plane and on the relief, each made at the first
    /// frame that draws by it: a map that never asks for a look makes
    /// neither. Main-thread, as the frame is.
    private var lookPipelineStates: [MTLRenderPipelineState?] = [nil, nil]
    private let metalDevice: MTLDevice
    private let makeLookDescriptor: (_ relief: Bool) -> MTLRenderPipelineDescriptor

    init(metalDevice: MTLDevice,
         pixelFormat: MTLPixelFormat,
         library: MTLLibrary,
         sampleCount: Int = 1) throws {
        func function(_ name: String, relief: Bool) throws -> MTLFunction {
            let values = MTLFunctionConstantValues()
            var reliefValue = relief
            values.setConstantValue(&reliefValue, type: .bool, index: 0)
            return try library.makeFunction(name: name, constantValues: values)
        }
        let vertexFunction = try function("tileExtrudedVertexShader", relief: false)
        let fragmentFunction = library.makeFunction(name: "tileExtrudedFragmentShader")

        // The 12-byte layout of ExtrudedVertexIn: quantized positions fed
        // as raw Int16 triples (the fetch converts integer formats to float
        // with the numeric value; the shader applies the inverse fixed-point
        // scale), normals as char3Normalized, the style index, and two
        // bytes of padding to the stride Metal requires.
        assert(MemoryLayout<ExtrudedVertexIn>.stride == 12,
               "The vertex descriptor mirrors ExtrudedVertexIn byte for byte")
        let vertexDescriptor = MTLVertexDescriptor()
        vertexDescriptor.attributes[0].format = .short3
        vertexDescriptor.attributes[0].offset = 0
        vertexDescriptor.attributes[0].bufferIndex = 0
        vertexDescriptor.attributes[1].format = .char3Normalized
        vertexDescriptor.attributes[1].offset = 6
        vertexDescriptor.attributes[1].bufferIndex = 0
        vertexDescriptor.attributes[2].format = .uchar
        vertexDescriptor.attributes[2].offset = 9
        vertexDescriptor.attributes[2].bufferIndex = 0
        vertexDescriptor.attributes[3].format = .ushort
        vertexDescriptor.attributes[3].offset = 10
        vertexDescriptor.attributes[3].bufferIndex = 0
        vertexDescriptor.layouts[0].stride = MemoryLayout<ExtrudedVertexIn>.stride
        vertexDescriptor.layouts[0].stepFunction = .perVertex

        let pipelineDescriptor = MTLRenderPipelineDescriptor()
        pipelineDescriptor.vertexFunction = vertexFunction
        pipelineDescriptor.fragmentFunction = fragmentFunction
        pipelineDescriptor.vertexDescriptor = vertexDescriptor
        pipelineDescriptor.rasterSampleCount = sampleCount
        pipelineDescriptor.colorAttachments[0].pixelFormat = pixelFormat
        pipelineDescriptor.depthAttachmentPixelFormat = .mapDepthStencil
        pipelineDescriptor.stencilAttachmentPixelFormat = .mapDepthStencil

        let shadowDescriptor = MTLRenderPipelineDescriptor()
        shadowDescriptor.vertexFunction = try function("tileExtrudedShadowVertexShader", relief: false)
        shadowDescriptor.fragmentFunction = nil
        shadowDescriptor.vertexDescriptor = vertexDescriptor
        shadowDescriptor.rasterSampleCount = 1
        shadowDescriptor.depthAttachmentPixelFormat = ShadowCascadeAtlas.depthPixelFormat
        // The caster pass writes a plain 2D depth attachment: one shadow
        // window, so no instancing and no [[render_target_array_index]].
        shadowDescriptor.inputPrimitiveTopology = .triangle

        self.metalDevice = metalDevice
        makeLookDescriptor = { relief in
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = try! function("tileExtrudedLookVertexShader", relief: relief)
            descriptor.fragmentFunction = library.makeFunction(name: "tileExtrudedLookFragmentShader")
            descriptor.vertexDescriptor = vertexDescriptor
            descriptor.rasterSampleCount = sampleCount
            descriptor.colorAttachments[0].pixelFormat = pixelFormat
            descriptor.depthAttachmentPixelFormat = .mapDepthStencil
            descriptor.stencilAttachmentPixelFormat = .mapDepthStencil
            return descriptor
        }
        self.pipelineState = try metalDevice.makeRenderPipelineState(descriptor: pipelineDescriptor)
        self.shadowPipelineState = try metalDevice.makeRenderPipelineState(descriptor: shadowDescriptor)
        pipelineDescriptor.vertexFunction = try function("tileExtrudedVertexShader", relief: true)
        self.reliefPipelineState = try metalDevice.makeRenderPipelineState(descriptor: pipelineDescriptor)
        shadowDescriptor.vertexFunction = try function("tileExtrudedShadowVertexShader", relief: true)
        self.reliefShadowPipelineState = try metalDevice.makeRenderPipelineState(descriptor: shadowDescriptor)
    }

    /// `relief` for a tile whose lifts are bound at vertex buffer 4, `look`
    /// for a frame whose buildings have one (`BuildingLook`).
    func selectPipeline(renderEncoder: MTLRenderCommandEncoder, relief: Bool = false, look: Bool = false) {
        guard look else {
            renderEncoder.setRenderPipelineState(relief ? reliefPipelineState : pipelineState)
            return
        }
        renderEncoder.setRenderPipelineState(lookPipelineState(relief: relief))
    }

    /// The look's pipeline, made when first asked for.
    private func lookPipelineState(relief: Bool) -> MTLRenderPipelineState {
        let index = relief ? 1 : 0
        if let made = lookPipelineStates[index] {
            return made
        }
        let made = try! metalDevice.makeRenderPipelineState(descriptor: makeLookDescriptor(relief))
        lookPipelineStates[index] = made
        return made
    }

    func selectShadowPipeline(renderEncoder: MTLRenderCommandEncoder, relief: Bool = false) {
        renderEncoder.setRenderPipelineState(relief ? reliefShadowPipelineState : shadowPipelineState)
    }
}

/// Shared by every renderer of the process (`SharedRenderResources`).
extension ExtrudedTilePipeline: SharedGPUResources {
    static func make(_ build: SharedGPUResourceBuild) throws -> ExtrudedTilePipeline {
        try ExtrudedTilePipeline(metalDevice: build.device,
                             pixelFormat: build.pixelFormat,
                             library: build.library,
                             sampleCount: build.sampleCount)
    }
}
