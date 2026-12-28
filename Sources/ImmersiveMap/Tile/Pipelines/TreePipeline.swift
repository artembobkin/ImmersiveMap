// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import MetalKit

/// The trees of the flat map (Trees.metal): the tree model drawn once per
/// instance of a tile, opaque, straight into the world pass as the
/// buildings are, the sprite a tree far from the camera draws as in its
/// place, and their shadows, a quad on the ground with the picture of the
/// kind's shadow, written into the ground shadow mask. The pictures are
/// drawn from the models by the two bake pipelines (`TreeImpostor`).
final class TreePipeline {
    let pipelineState: MTLRenderPipelineState
    /// A tree as a quad turned to the camera, into the world pass like the
    /// model, cut to the tree's shape by its picture.
    let spritePipelineState: MTLRenderPipelineState
    /// The shadows, into the ground shadow mask's pass: the darker of the
    /// tree's shadow and what the mask has (a minimum blend).
    let shadowPipelineState: MTLRenderPipelineState
    /// A sprite's picture of a model, one layer of the impostor's textures.
    let impostorBakePipelineState: MTLRenderPipelineState
    /// The picture of a model's shadow on the ground.
    let shadowBakePipelineState: MTLRenderPipelineState
    let bakeDepthState: MTLDepthStencilState
    /// The pictures' sampler: smooth between texels and between mip levels,
    /// since a sprite is drawn at every size below its picture's.
    let pictureSampler: MTLSamplerState

    /// One single-channel pattern per kind, shared by the models and their sprite bake.
    let brushes: [ImmersiveMapTreeKind: MTLTexture]

    init(metalDevice: MTLDevice,
         resourceBundle: Bundle,
         pixelFormat: MTLPixelFormat,
         library: MTLLibrary,
         sampleCount: Int = 1) throws {
        // Keep the authored mips. A missing brush leaves the palette gradient intact.
        let loader = MTKTextureLoader(device: metalDevice)
        var brushes: [ImmersiveMapTreeKind: MTLTexture] = [:]
        for kind in ImmersiveMapTreeKind.allCases {
            guard let url = resourceBundle.url(forResource: kind.resourceName + "_brush", withExtension: "ktx") else { continue }
            brushes[kind] = try? loader.newTexture(URL: url, options: [.SRGB: false])
        }
        self.brushes = brushes

        // The 20-byte vertex of the model file (`TreeModelContents`): the
        // position in metres, four signed normal bytes including the
        // surface type, and four unsigned shading bytes.
        let vertexDescriptor = MTLVertexDescriptor()
        vertexDescriptor.attributes[0].format = .float3
        vertexDescriptor.attributes[0].offset = 0
        vertexDescriptor.attributes[0].bufferIndex = 0
        vertexDescriptor.attributes[1].format = .char4Normalized
        vertexDescriptor.attributes[1].offset = 12
        vertexDescriptor.attributes[1].bufferIndex = 0
        vertexDescriptor.attributes[2].format = .uchar4Normalized
        vertexDescriptor.attributes[2].offset = 16
        vertexDescriptor.attributes[2].bufferIndex = 0
        vertexDescriptor.layouts[0].stride = TreeModelContents.vertexStride
        vertexDescriptor.layouts[0].stepFunction = .perVertex

        let pipelineDescriptor = MTLRenderPipelineDescriptor()
        pipelineDescriptor.vertexFunction = library.makeFunction(name: "treeVertexShader")
        pipelineDescriptor.fragmentFunction = library.makeFunction(name: "treeFragmentShader")
        pipelineDescriptor.vertexDescriptor = vertexDescriptor
        pipelineDescriptor.rasterSampleCount = sampleCount
        pipelineDescriptor.colorAttachments[0].pixelFormat = pixelFormat
        pipelineDescriptor.depthAttachmentPixelFormat = .mapDepthStencil
        pipelineDescriptor.stencilAttachmentPixelFormat = .mapDepthStencil
        self.pipelineState = try metalDevice.makeRenderPipelineState(descriptor: pipelineDescriptor)

        // The quads are made in the vertex stage, from the tree alone.
        let spriteDescriptor = MTLRenderPipelineDescriptor()
        spriteDescriptor.vertexFunction = library.makeFunction(name: "treeSpriteVertexShader")
        spriteDescriptor.fragmentFunction = library.makeFunction(name: "treeSpriteFragmentShader")
        spriteDescriptor.rasterSampleCount = sampleCount
        spriteDescriptor.colorAttachments[0].pixelFormat = pixelFormat
        spriteDescriptor.depthAttachmentPixelFormat = .mapDepthStencil
        spriteDescriptor.stencilAttachmentPixelFormat = .mapDepthStencil
        self.spritePipelineState = try metalDevice.makeRenderPipelineState(descriptor: spriteDescriptor)

        let impostorBakeDescriptor = MTLRenderPipelineDescriptor()
        impostorBakeDescriptor.vertexFunction = library.makeFunction(name: "treeImpostorBakeVertexShader")
        impostorBakeDescriptor.fragmentFunction = library.makeFunction(name: "treeImpostorBakeFragmentShader")
        impostorBakeDescriptor.vertexDescriptor = vertexDescriptor
        impostorBakeDescriptor.rasterSampleCount = 1
        impostorBakeDescriptor.colorAttachments[0].pixelFormat = TreeImpostor.normalsPixelFormat
        impostorBakeDescriptor.colorAttachments[1].pixelFormat = TreeImpostor.shadingPixelFormat
        impostorBakeDescriptor.depthAttachmentPixelFormat = TreeImpostor.depthPixelFormat
        self.impostorBakePipelineState = try metalDevice.makeRenderPipelineState(descriptor: impostorBakeDescriptor)

        let shadowBakeDescriptor = MTLRenderPipelineDescriptor()
        shadowBakeDescriptor.vertexFunction = library.makeFunction(name: "treeShadowBakeVertexShader")
        shadowBakeDescriptor.fragmentFunction = library.makeFunction(name: "treeShadowBakeFragmentShader")
        shadowBakeDescriptor.vertexDescriptor = vertexDescriptor
        shadowBakeDescriptor.rasterSampleCount = 1
        shadowBakeDescriptor.colorAttachments[0].pixelFormat = TreeImpostor.shadowPixelFormat
        self.shadowBakePipelineState = try metalDevice.makeRenderPipelineState(descriptor: shadowBakeDescriptor)

        let depthDescriptor = MTLDepthStencilDescriptor()
        depthDescriptor.depthCompareFunction = .less
        depthDescriptor.isDepthWriteEnabled = true
        self.bakeDepthState = metalDevice.makeDepthStencilState(descriptor: depthDescriptor)!

        let samplerDescriptor = MTLSamplerDescriptor()
        samplerDescriptor.minFilter = .linear
        samplerDescriptor.magFilter = .linear
        samplerDescriptor.mipFilter = .linear
        samplerDescriptor.sAddressMode = .clampToEdge
        samplerDescriptor.tAddressMode = .clampToEdge
        self.pictureSampler = metalDevice.makeSamplerState(descriptor: samplerDescriptor)!

        let shadowDescriptor = MTLRenderPipelineDescriptor()
        shadowDescriptor.vertexFunction = library.makeFunction(name: "treeShadowVertexShader")
        shadowDescriptor.fragmentFunction = library.makeFunction(name: "treeShadowFragmentShader")
        shadowDescriptor.rasterSampleCount = 1
        shadowDescriptor.colorAttachments[0].pixelFormat = GroundShadowMaskPipeline.pixelFormat
        shadowDescriptor.colorAttachments[0].isBlendingEnabled = true
        shadowDescriptor.colorAttachments[0].rgbBlendOperation = .min
        shadowDescriptor.colorAttachments[0].sourceRGBBlendFactor = .one
        shadowDescriptor.colorAttachments[0].destinationRGBBlendFactor = .one
        // The mask's red is the sun's shadow, the trees' with it. Its green
        // is the ground shade's, which a tree's shadow leaves alone.
        shadowDescriptor.colorAttachments[0].writeMask = .red
        self.shadowPipelineState = try metalDevice.makeRenderPipelineState(descriptor: shadowDescriptor)
    }
}

/// Shared by every renderer of the process (`SharedRenderResources`).
extension TreePipeline: SharedGPUResources {
    static func make(_ build: SharedGPUResourceBuild) throws -> TreePipeline {
        try TreePipeline(metalDevice: build.device,
                     resourceBundle: build.resourceBundle,
                     pixelFormat: build.pixelFormat,
                     library: build.library,
                     sampleCount: build.sampleCount)
    }
}
