// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import MetalKit

/// The trees of the flat map (Trees.metal): the tree model drawn once per
/// instance of a tile, opaque, straight into the world pass as the
/// buildings are, and their shadows, the same model laid on the ground along
/// the sun's rays, written into the ground shadow mask.
final class TreePipeline {
    let pipelineState: MTLRenderPipelineState
    /// The shadows, into the ground shadow mask's pass: the darker of the
    /// tree's shadow and what the mask has (a minimum blend).
    let shadowPipelineState: MTLRenderPipelineState

    init(metalDevice: MTLDevice,
         pixelFormat: MTLPixelFormat,
         library: MTLLibrary,
         sampleCount: Int = 1) {
        // The 20-byte vertex of the model file (`TreeModelContents`): the
        // position in metres, the normal as signed bytes with a padding
        // byte, the shading as four bytes.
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
        self.pipelineState = try! metalDevice.makeRenderPipelineState(descriptor: pipelineDescriptor)

        let shadowDescriptor = MTLRenderPipelineDescriptor()
        shadowDescriptor.vertexFunction = library.makeFunction(name: "treeShadowVertexShader")
        shadowDescriptor.fragmentFunction = library.makeFunction(name: "treeShadowFragmentShader")
        shadowDescriptor.vertexDescriptor = vertexDescriptor
        shadowDescriptor.rasterSampleCount = 1
        shadowDescriptor.colorAttachments[0].pixelFormat = GroundShadowMaskPipeline.pixelFormat
        shadowDescriptor.colorAttachments[0].isBlendingEnabled = true
        shadowDescriptor.colorAttachments[0].rgbBlendOperation = .min
        shadowDescriptor.colorAttachments[0].sourceRGBBlendFactor = .one
        shadowDescriptor.colorAttachments[0].destinationRGBBlendFactor = .one
        self.shadowPipelineState = try! metalDevice.makeRenderPipelineState(descriptor: shadowDescriptor)
    }
}

/// Shared by every renderer of the process (`SharedRenderResources`).
extension TreePipeline: SharedGPUResources {
    static func make(_ build: SharedGPUResourceBuild) -> TreePipeline {
        TreePipeline(metalDevice: build.device,
                     pixelFormat: build.pixelFormat,
                     library: build.library,
                     sampleCount: build.sampleCount)
    }
}
