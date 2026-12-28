// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal

/// The pipelines the roads of the road tiles draw with (RoadTile.metal):
/// the opaque world-pass pipeline over the vertex a prepared road tile
/// carries (`PreparedRoadTile`), and the depth-only pipeline of its shadow
/// mesh.
final class RoadTilePipeline {
    let pipelineState: MTLRenderPipelineState
    /// Depth-only into the shadow map, of a tile's shadow mesh.
    let shadowPipelineState: MTLRenderPipelineState

    init(metalDevice: MTLDevice,
         pixelFormat: MTLPixelFormat,
         library: MTLLibrary,
         sampleCount: Int = 1) throws {
        // The place, the height and the object as four shorts, the normal
        // as two signed bytes, then u and v.
        let vertexDescriptor = MTLVertexDescriptor()
        vertexDescriptor.attributes[0].format = .ushort4
        vertexDescriptor.attributes[0].offset = 0
        vertexDescriptor.attributes[0].bufferIndex = 0
        vertexDescriptor.attributes[1].format = .char2Normalized
        vertexDescriptor.attributes[1].offset = 8
        vertexDescriptor.attributes[1].bufferIndex = 0
        vertexDescriptor.attributes[2].format = .float2
        vertexDescriptor.attributes[2].offset = 12
        vertexDescriptor.attributes[2].bufferIndex = 0
        vertexDescriptor.layouts[0].stride = PreparedRoadTile.vertexStride
        vertexDescriptor.layouts[0].stepFunction = .perVertex

        let pipelineDescriptor = MTLRenderPipelineDescriptor()
        pipelineDescriptor.vertexFunction = library.makeFunction(name: "roadTileVertexShader")
        pipelineDescriptor.fragmentFunction = library.makeFunction(name: "roadTileFragmentShader")
        pipelineDescriptor.vertexDescriptor = vertexDescriptor
        pipelineDescriptor.rasterSampleCount = sampleCount
        pipelineDescriptor.colorAttachments[0].pixelFormat = pixelFormat
        pipelineDescriptor.depthAttachmentPixelFormat = .mapDepthStencil
        pipelineDescriptor.stencilAttachmentPixelFormat = .mapDepthStencil
        self.pipelineState = try metalDevice.makeRenderPipelineState(descriptor: pipelineDescriptor)

        // A vertex of the shadow mesh: the place and the height as the
        // first three of four shorts.
        let shadowVertexDescriptor = MTLVertexDescriptor()
        shadowVertexDescriptor.attributes[0].format = .ushort4
        shadowVertexDescriptor.attributes[0].offset = 0
        shadowVertexDescriptor.attributes[0].bufferIndex = 0
        shadowVertexDescriptor.layouts[0].stride = RoadTile.shadowVertexStride
        shadowVertexDescriptor.layouts[0].stepFunction = .perVertex
        let shadowDescriptor = MTLRenderPipelineDescriptor()
        shadowDescriptor.vertexFunction = library.makeFunction(name: "roadTileShadowVertexShader")
        shadowDescriptor.fragmentFunction = nil
        shadowDescriptor.vertexDescriptor = shadowVertexDescriptor
        shadowDescriptor.rasterSampleCount = 1
        shadowDescriptor.depthAttachmentPixelFormat = ShadowCascadeAtlas.depthPixelFormat
        shadowDescriptor.inputPrimitiveTopology = .triangle
        self.shadowPipelineState = try metalDevice.makeRenderPipelineState(descriptor: shadowDescriptor)
    }
}

/// Shared by every renderer of the process (`SharedRenderResources`).
extension RoadTilePipeline: SharedGPUResources {
    static func make(_ build: SharedGPUResourceBuild) throws -> RoadTilePipeline {
        try RoadTilePipeline(metalDevice: build.device,
                         pixelFormat: build.pixelFormat,
                         library: build.library,
                         sampleCount: build.sampleCount)
    }
}
