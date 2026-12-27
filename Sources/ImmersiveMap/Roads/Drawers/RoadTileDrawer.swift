// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import simd

/// One piece of a road tile, placed for the frame and ready to encode.
struct RoadTileDrawItem {
    let piece: RoadTileMeshPiece
    /// The piece's grid steps and centimetres into the frame's flat world
    /// (`RoadTileRenderSubsystem.placement`).
    let modelMatrix: matrix_float4x4
}

/// The frame's colours of the roads, the Swift side of `RoadStyle` in
/// RoadTile.metal: a material's by its code, a paint's by its code, and
/// what a surface's colour is multiplied by, 1 by day.
struct RoadTileStyleUniform: Equatable {
    static let materialCount = 16
    static let paintCount = 4

    /// The materials, the paints, then the light.
    let vectors: [SIMD4<Float>]

    /// `light` is what the night leaves of the models' walls
    /// (`ModelTileLightingUniform`): the roads darken with them. A code past
    /// the ones there are draws as the first of its kind.
    init(roads: ImmersiveMapSettings.RoadArchiveSettings, light: SIMD3<Float>) {
        let materials = roads.materials
        let byCode = [materials.asphalt, materials.concreteDeck, materials.boards, materials.cycleLane, materials.body,
                      materials.rail, materials.pier, materials.steel, materials.stone, materials.cable, materials.tunnel]
        let paints = [roads.paints.white, roads.paints.yellow]
        var vectors: [SIMD4<Float>] = []
        vectors.reserveCapacity(Self.materialCount + Self.paintCount + 1)
        for code in 0 ..< Self.materialCount {
            vectors.append(SIMD4(code < byCode.count ? byCode[code] : byCode[0], 1))
        }
        for code in 0 ..< Self.paintCount {
            vectors.append(SIMD4(code < paints.count ? paints[code] : paints[0], 1))
        }
        vectors.append(SIMD4(light, 1))
        self.vectors = vectors
    }
}

enum RoadTileDrawer {
    /// The roads in the world pass: opaque, depth tested and written,
    /// raising the surface mask bit where they land so the horizon's haze
    /// passes them by, as the models do. A tile binds its buffers and its
    /// paint table and draws in one call.
    static func draw(renderEncoder: MTLRenderCommandEncoder,
                     cameraUniform: CameraUniform,
                     shadowBinding: ShadowReceiverBinding,
                     items: [RoadTileDrawItem],
                     style: RoadTileStyleUniform,
                     pipeline: RoadTilePipeline,
                     surfaceMaskState: MTLDepthStencilState,
                     depthDisabledState: MTLDepthStencilState) {
        guard items.isEmpty == false else { return }

        var cameraUniformValue = cameraUniform
        renderEncoder.setRenderPipelineState(pipeline.pipelineState)
        renderEncoder.setCullMode(.back)
        // The roads are counterclockwise-wound. Metal defaults to clockwise.
        renderEncoder.setFrontFacing(.counterClockwise)
        renderEncoder.setVertexBytes(&cameraUniformValue, length: MemoryLayout<CameraUniform>.stride, index: 1)
        renderEncoder.setFragmentBytes(style.vectors,
                                       length: MemoryLayout<SIMD4<Float>>.stride * style.vectors.count,
                                       index: 3)
        var shadowUniformValue = shadowBinding.uniform
        renderEncoder.setFragmentBytes(&shadowUniformValue, length: MemoryLayout<ShadowUniform>.stride, index: 4)
        renderEncoder.setFragmentTexture(shadowBinding.texture, index: 1)
        renderEncoder.setDepthStencilState(surfaceMaskState)
        renderEncoder.setStencilReferenceValue(TileSourceStencilPriority.surfaceMaskBit)

        for item in items {
            var modelMatrix = item.modelMatrix
            renderEncoder.setVertexBuffer(item.piece.vertexBuffer, offset: 0, index: 0)
            renderEncoder.setVertexBytes(&modelMatrix, length: MemoryLayout<matrix_float4x4>.stride, index: 2)
            renderEncoder.setFragmentBuffer(item.piece.paintBuffer, offset: 0, index: 2)
            renderEncoder.drawIndexedPrimitives(type: .triangle,
                                                indexCount: item.piece.indexCount,
                                                indexType: .uint32,
                                                indexBuffer: item.piece.indexBuffer,
                                                indexBufferOffset: 0)
        }

        renderEncoder.setCullMode(.none)
        renderEncoder.setFrontFacing(.clockwise)
        renderEncoder.setDepthStencilState(depthDisabledState)
    }

    /// Depth-only draw of the tiles' shadow meshes from the light's
    /// orthographic camera, both faces, one draw a tile.
    static func drawShadowCasters(renderEncoder: MTLRenderCommandEncoder,
                                  lightProjectionView: matrix_float4x4,
                                  items: [RoadTileDrawItem],
                                  pipeline: RoadTilePipeline,
                                  extrudedDepthState: MTLDepthStencilState) {
        guard items.isEmpty == false else { return }

        renderEncoder.setRenderPipelineState(pipeline.shadowPipelineState)
        renderEncoder.setCullMode(.none)
        renderEncoder.setDepthStencilState(extrudedDepthState)
        renderEncoder.setDepthClipMode(.clamp)

        var castersValue = ShadowCasterUniform(lightProjectionView: lightProjectionView)
        renderEncoder.setVertexBytes(&castersValue, length: MemoryLayout<ShadowCasterUniform>.stride, index: 1)

        for item in items {
            guard let shadow = item.piece.shadow else { continue }
            var modelMatrix = item.modelMatrix
            renderEncoder.setVertexBuffer(shadow.vertexBuffer, offset: 0, index: 0)
            renderEncoder.setVertexBytes(&modelMatrix, length: MemoryLayout<matrix_float4x4>.stride, index: 2)
            renderEncoder.drawIndexedPrimitives(type: .triangle,
                                                indexCount: shadow.indexCount,
                                                indexType: .uint32,
                                                indexBuffer: shadow.indexBuffer,
                                                indexBufferOffset: 0)
        }

        renderEncoder.setDepthClipMode(.clip)
    }
}
