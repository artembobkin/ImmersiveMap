// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import ModelTileFormat

/// The pipelines the models of the model tiles draw with (ModelTile.metal):
/// the opaque world-pass pipeline, its variant that drops the fragments
/// below the ground for a tile coming up out of it, over the vertex a model
/// tile carries, in the tile's space. The tiles of version 7 of the format,
/// whose vertices carry their colours, draw by a world-pass pair of their
/// own, and the shadow meshes of their models that stand in for no building
/// by the shadow caster pipeline.
final class ModelTilePipeline {
    let pipelineState: MTLRenderPipelineState
    /// The opaque pipeline with `kModelTileClipsBelowGround` on: the draw
    /// of a tile still rising out of the ground (`ExtrusionRise`).
    let belowGroundClippedPipelineState: MTLRenderPipelineState
    /// The same two for the tiles of version 7 (`CompactModelTile`).
    let compactPipelineState: MTLRenderPipelineState
    let compactBelowGroundClippedPipelineState: MTLRenderPipelineState
    /// Depth-only into the shadow map, of the shadow meshes a tile of
    /// version 7 carries (`CompactModelTile.shadowVertices`).
    let shadowPipelineState: MTLRenderPipelineState
    let baseColorSampler: MTLSamplerState

    init(metalDevice: MTLDevice,
         pixelFormat: MTLPixelFormat,
         library: MTLLibrary,
         sampleCount: Int = 1) throws {
        // The vertex of a model tile, as the baker wrote it.
        let vertexDescriptor = MTLVertexDescriptor()
        // A place in the tile's bounding box: the tile's draw puts it into
        // tile space (`ModelTileContents.positionMatrix`).
        vertexDescriptor.attributes[0].format = .ushort3Normalized
        vertexDescriptor.attributes[0].offset = 0
        vertexDescriptor.attributes[0].bufferIndex = 0
        vertexDescriptor.attributes[1].format = .char3Normalized
        vertexDescriptor.attributes[1].offset = ModelTileContents.normalOffset
        vertexDescriptor.attributes[1].bufferIndex = 0
        vertexDescriptor.attributes[2].format = .uchar
        vertexDescriptor.attributes[2].offset = ModelTileContents.layerOffset
        vertexDescriptor.attributes[2].bufferIndex = 0
        vertexDescriptor.attributes[3].format = .ushort2Normalized
        vertexDescriptor.attributes[3].offset = ModelTileContents.textureCoordinateOffset
        vertexDescriptor.attributes[3].bufferIndex = 0
        vertexDescriptor.layouts[0].stride = ModelTileContents.vertexStride
        vertexDescriptor.layouts[0].stepFunction = .perVertex

        // The vertex of a tile of version 7, as the decoder makes it: the
        // position as above, the normal on the octahedron, the colour and
        // the light, then where on a wall with drawn windows it stands and
        // the window with its glass, zero on any other face, and how tall
        // its model is.
        let compactVertexDescriptor = MTLVertexDescriptor()
        compactVertexDescriptor.attributes[0].format = .ushort3Normalized
        compactVertexDescriptor.attributes[0].offset = 0
        compactVertexDescriptor.attributes[0].bufferIndex = 0
        compactVertexDescriptor.attributes[1].format = .char2Normalized
        compactVertexDescriptor.attributes[1].offset = CompactModelTile.normalOffset
        compactVertexDescriptor.attributes[1].bufferIndex = 0
        compactVertexDescriptor.attributes[2].format = .uchar3Normalized
        compactVertexDescriptor.attributes[2].offset = CompactModelTile.colorOffset
        compactVertexDescriptor.attributes[2].bufferIndex = 0
        compactVertexDescriptor.attributes[3].format = .uchar
        compactVertexDescriptor.attributes[3].offset = CompactModelTile.lightOffset
        compactVertexDescriptor.attributes[3].bufferIndex = 0
        compactVertexDescriptor.attributes[4].format = .ushort2
        compactVertexDescriptor.attributes[4].offset = CompactModelTile.wallOffset
        compactVertexDescriptor.attributes[4].bufferIndex = 0
        compactVertexDescriptor.attributes[5].format = .uchar4
        compactVertexDescriptor.attributes[5].offset = CompactModelTile.windowOffset
        compactVertexDescriptor.attributes[5].bufferIndex = 0
        compactVertexDescriptor.attributes[6].format = .ushort
        compactVertexDescriptor.attributes[6].offset = CompactModelTile.heightOffset
        compactVertexDescriptor.attributes[6].bufferIndex = 0
        compactVertexDescriptor.layouts[0].stride = CompactModelTile.vertexStride
        compactVertexDescriptor.layouts[0].stepFunction = .perVertex

        func makeFragmentFunction(isCompact: Bool, clipsBelowGround: Bool) throws -> MTLFunction {
            let constants = MTLFunctionConstantValues()
            var clips = clipsBelowGround
            constants.setConstantValue(&clips, type: .bool, index: 0)
            return try library.makeFunction(name: isCompact ? "compactModelTileFragmentShader" : "modelTileFragmentShader",
                                             constantValues: constants)
        }

        func makeMainDescriptor(isCompact: Bool = false, clipsBelowGround: Bool) throws -> MTLRenderPipelineDescriptor {
            let pipelineDescriptor = MTLRenderPipelineDescriptor()
            pipelineDescriptor.vertexFunction = library.makeFunction(
                name: isCompact ? "compactModelTileVertexShader" : "modelTileVertexShader")
            pipelineDescriptor.fragmentFunction = try makeFragmentFunction(isCompact: isCompact,
                                                                       clipsBelowGround: clipsBelowGround)
            pipelineDescriptor.vertexDescriptor = isCompact ? compactVertexDescriptor : vertexDescriptor
            pipelineDescriptor.rasterSampleCount = sampleCount
            pipelineDescriptor.colorAttachments[0].pixelFormat = pixelFormat
            pipelineDescriptor.depthAttachmentPixelFormat = .mapDepthStencil
            pipelineDescriptor.stencilAttachmentPixelFormat = .mapDepthStencil
            return pipelineDescriptor
        }

        self.pipelineState = try metalDevice.makeRenderPipelineState(
            descriptor: makeMainDescriptor(clipsBelowGround: false))
        self.belowGroundClippedPipelineState = try metalDevice.makeRenderPipelineState(
            descriptor: makeMainDescriptor(clipsBelowGround: true))
        self.compactPipelineState = try metalDevice.makeRenderPipelineState(
            descriptor: makeMainDescriptor(isCompact: true, clipsBelowGround: false))
        self.compactBelowGroundClippedPipelineState = try metalDevice.makeRenderPipelineState(
            descriptor: makeMainDescriptor(isCompact: true, clipsBelowGround: true))

        let shadowDescriptor = MTLRenderPipelineDescriptor()
        shadowDescriptor.vertexFunction = library.makeFunction(name: "modelTileShadowVertexShader")
        shadowDescriptor.fragmentFunction = nil
        let shadowVertexDescriptor = MTLVertexDescriptor()
        shadowVertexDescriptor.attributes[0].format = .ushort3Normalized
        shadowVertexDescriptor.attributes[0].offset = 0
        shadowVertexDescriptor.attributes[0].bufferIndex = 0
        shadowVertexDescriptor.layouts[0].stride = CompactModelTile.shadowVertexStride
        shadowVertexDescriptor.layouts[0].stepFunction = .perVertex
        shadowDescriptor.vertexDescriptor = shadowVertexDescriptor
        shadowDescriptor.rasterSampleCount = 1
        shadowDescriptor.depthAttachmentPixelFormat = ShadowCascadeAtlas.depthPixelFormat
        shadowDescriptor.inputPrimitiveTopology = .triangle
        self.shadowPipelineState = try metalDevice.makeRenderPipelineState(descriptor: shadowDescriptor)

        // The array has no repeat: a model tile's texture coordinates stay
        // inside the unit square, so the edge is clamped and a layer never
        // wraps into its own far side.
        let samplerDescriptor = MTLSamplerDescriptor()
        samplerDescriptor.minFilter = .linear
        samplerDescriptor.magFilter = .linear
        samplerDescriptor.mipFilter = .linear
        samplerDescriptor.sAddressMode = .clampToEdge
        samplerDescriptor.tAddressMode = .clampToEdge
        // A facade is seen at a slant more often than head on.
        samplerDescriptor.maxAnisotropy = 4
        self.baseColorSampler = metalDevice.makeSamplerState(descriptor: samplerDescriptor)!
    }

    /// The world-pass pipeline of a tile: of its version of the format, and
    /// standing or still coming up out of the ground.
    func state(isCompact: Bool, clipsBelowGround: Bool) -> MTLRenderPipelineState {
        if isCompact {
            return clipsBelowGround ? compactBelowGroundClippedPipelineState : compactPipelineState
        }
        return clipsBelowGround ? belowGroundClippedPipelineState : pipelineState
    }
}

/// Shared by every renderer of the process (`SharedRenderResources`).
extension ModelTilePipeline: SharedGPUResources {
    static func make(_ build: SharedGPUResourceBuild) throws -> ModelTilePipeline {
        try ModelTilePipeline(metalDevice: build.device,
                          pixelFormat: build.pixelFormat,
                          library: build.library,
                          sampleCount: build.sampleCount)
    }
}
