// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import simd

/// One model tile, placed for the frame and ready to encode.
struct ModelTileDrawItem {
    let mesh: ModelTileMesh
    /// The tile's stored positions into the frame's flat world: the mesh's
    /// own matrix into tile space (`ModelTileMesh.positionMatrix`), then
    /// the matrix the map's own buildings of the same tile take, lowered
    /// while the tile comes up out of the ground (`ExtrusionRise`).
    let modelMatrix: matrix_float4x4
    /// IMSI placements are already in tile units, before box normalization.
    var tileMatrix: matrix_float4x4 = matrix_identity_float4x4
    /// Whether the tile is still partly under the ground, coming up: what
    /// is below the ground is not drawn.
    var isRising = false
    /// The runs of the tile's indices the frame draws, nil for every one
    /// (`ModelTileMesh.runs`): the cells of the tile the camera may see
    /// (`ModelTileCells`), less the models the app has hidden
    /// (`ModelTileCut`).
    var runs: [ModelTileRun]?
}

/// The models of a tile that cast shadows of their own, placed for the
/// frame: the tile's shadow meshes and the runs of their indices to draw.
struct ModelTileCasterItem {
    let shadow: ModelTileShadowMesh
    /// As `ModelTileDrawItem.modelMatrix`, of a tile that stands.
    let modelMatrix: matrix_float4x4
    var tileMatrix: matrix_float4x4 = matrix_identity_float4x4
    /// Every index of the shadow meshes, or what is left without the
    /// models the app has hidden.
    var runs: [ModelTileRun]
    /// Where the tile stands: its south-west corner in the flat world, and
    /// the world units a unit of tile space takes.
    var origin = SIMD2<Float>(0, 0)
    var scale: Float = 0

    /// The item without the models whose whole shadow falls in a hole of
    /// the shadow map's far window, nil when none is left. A model taller
    /// than the hole allows for may throw past it, and stays.
    func outside(_ hole: ShadowCasterHole, hidden: Set<String>) -> ModelTileCasterItem? {
        let models = shadow.models.filter { model in
            guard let bounds = model.bounds, bounds.maximum.z * scale <= hole.maxCasterHeight else { return true }
            return hole.holds(minimum: origin + SIMD2<Float>(bounds.minimum.x, bounds.minimum.y) * scale,
                              maximum: origin + SIMD2<Float>(bounds.maximum.x, bounds.maximum.y) * scale) == false
        }
        if models.count == shadow.models.count { return self }
        var item = self
        // Intersect with the original runs so a neighbouring finer
        // tile's casters do not reappear outside the near shadow window.
        item.runs = ModelTileCells.intersection(of: runs, and: ModelTileCut.runs(of: models, without: hidden))
        return item.runs.isEmpty ? nil : item
    }
}

enum ModelTileDrawer {
    /// The models in the world pass: opaque, depth tested and written,
    /// raising the surface mask bit where they land so the horizon's haze
    /// passes them by. They are drawn nearer in depth than they stand by
    /// `depthBias`, a share of their distance from the eye
    /// (`BuildingModelsSettings.depthBias`), and lit by `lighting`, the
    /// frame's hour. A tile binds its buffer and its texture array, if it
    /// has one, once and draws a call a run: every model it holds in one
    /// for a tile whole in the view.
    static func draw(renderEncoder: MTLRenderCommandEncoder,
                     cameraUniform: CameraUniform,
                     shadowBinding: ShadowReceiverBinding,
                     items: [ModelTileDrawItem],
                     depthBias: Float,
                     lighting: ModelTileFrameLighting,
                     pipeline: ModelTilePipeline,
                     surfaceMaskState: MTLDepthStencilState,
                     depthDisabledState: MTLDepthStencilState) {
        guard items.isEmpty == false else { return }

        var cameraUniformValue = cameraUniform
        renderEncoder.setCullMode(.back)
        // The models are counterclockwise-wound; Metal defaults to clockwise.
        renderEncoder.setFrontFacing(.counterClockwise)
        renderEncoder.setVertexBytes(&cameraUniformValue, length: MemoryLayout<CameraUniform>.stride, index: 1)
        // The glass of a curtain wall reflects the sky by the eye.
        renderEncoder.setFragmentBytes(&cameraUniformValue, length: MemoryLayout<CameraUniform>.stride, index: 1)
        var depthBiasValue = depthBias
        renderEncoder.setVertexBytes(&depthBiasValue, length: MemoryLayout<Float>.stride, index: 3)

        var shadowUniformValue = shadowBinding.uniform
        renderEncoder.setFragmentBytes(&shadowUniformValue, length: MemoryLayout<ShadowUniform>.stride, index: 4)
        renderEncoder.setFragmentBytes(lighting.vectors,
                                       length: MemoryLayout<SIMD4<Float>>.stride * lighting.vectors.count,
                                       index: 5)
        renderEncoder.setFragmentTexture(shadowBinding.texture, index: 1)
        renderEncoder.setDepthStencilState(surfaceMaskState)
        renderEncoder.setStencilReferenceValue(TileSourceStencilPriority.surfaceMaskBit)
        // The tiles of a pipeline together: the standing ones, then the
        // ones coming up out of the ground, with what is still below the
        // ground dropped, the two versions of the format apart in each.
        for (isRising, isCompact) in [(false, false), (false, true), (true, false), (true, true)] {
            let drawn = items.filter {
                $0.mesh.indexCount > 0 && $0.isRising == isRising && $0.mesh.isCompact == isCompact
            }
            guard drawn.isEmpty == false else { continue }
            renderEncoder.setRenderPipelineState(pipeline.state(isCompact: isCompact, clipsBelowGround: isRising))
            if isCompact {
                renderEncoder.setFragmentTexture(pipeline.surfaces.texture, index: 0)
                renderEncoder.setFragmentSamplerState(pipeline.surfaces.sampler, index: 0)
            } else {
                renderEncoder.setFragmentSamplerState(pipeline.baseColorSampler, index: 0)
            }
            for item in drawn {
                var runs = item.runs ?? item.mesh.runs
                if let parts = item.mesh.instances {
                    runs = ModelTileCells.intersection(of: runs, and: parts.ordinary)
                }
                guard !runs.isEmpty else { continue }
                bind(item, renderEncoder: renderEncoder, withTextures: true)
                drawIndices(of: item, runs: runs, renderEncoder: renderEncoder)
            }
            guard isCompact, drawn.contains(where: { $0.mesh.instances != nil }) else { continue }
            renderEncoder.setRenderPipelineState(isRising ? pipeline.instancedClipped : pipeline.instanced)
            for item in drawn {
                guard let parts = item.mesh.instances else { continue }
                drawParts(parts, matrix: item.tileMatrix, runs: item.runs, shadow: false, renderEncoder: renderEncoder)
            }
        }

        renderEncoder.setCullMode(.none)
        renderEncoder.setFrontFacing(.clockwise)
        renderEncoder.setDepthStencilState(depthDisabledState)
    }

    /// Depth-only draw of the tiles' shadow meshes from the light's
    /// orthographic camera, cull `.none`, like the scene models' casters:
    /// one draw a tile, or one a run of what is left of it.
    static func drawShadowCasters(renderEncoder: MTLRenderCommandEncoder,
                                  lightProjectionView: matrix_float4x4,
                                  items: [ModelTileCasterItem],
                                  pipeline: ModelTilePipeline,
                                  extrudedDepthState: MTLDepthStencilState) {
        guard items.isEmpty == false else { return }

        renderEncoder.setRenderPipelineState(pipeline.shadowPipelineState)
        renderEncoder.setCullMode(.none)
        renderEncoder.setDepthStencilState(extrudedDepthState)
        renderEncoder.setDepthClipMode(.clamp)

        var castersValue = ShadowCasterUniform(lightProjectionView: lightProjectionView)
        renderEncoder.setVertexBytes(&castersValue, length: MemoryLayout<ShadowCasterUniform>.stride, index: 1)

        for item in items {
            guard let indexBuffer = item.shadow.indexBuffer else { continue }
            var runs = item.runs
            if let parts = item.shadow.instances {
                runs = ModelTileCells.intersection(of: runs, and: parts.ordinaryShadows)
            }
            var modelMatrix = item.modelMatrix
            renderEncoder.setVertexBuffer(item.shadow.vertexBuffer, offset: 0, index: 0)
            renderEncoder.setVertexBytes(&modelMatrix, length: MemoryLayout<matrix_float4x4>.stride, index: 2)
            for run in runs where run.indices.isEmpty == false {
                renderEncoder.drawIndexedPrimitives(type: .triangle,
                                                    indexCount: run.indices.count,
                                                    indexType: .uint32,
                                                    indexBuffer: indexBuffer,
                                                    indexBufferOffset: run.indices.lowerBound * MemoryLayout<UInt32>.stride)
            }
        }

        if items.contains(where: { $0.shadow.instances != nil }) {
            renderEncoder.setRenderPipelineState(pipeline.instancedShadow)
            for item in items {
                guard let parts = item.shadow.instances else { continue }
                drawParts(parts, matrix: item.tileMatrix, runs: item.runs == item.shadow.runs ? nil : item.runs,
                          shadow: true, renderEncoder: renderEncoder)
            }
        }
        renderEncoder.setDepthClipMode(.clip)
    }

    private static func drawParts(_ parts: ModelTileInstanceMesh,
                                  matrix: matrix_float4x4,
                                  runs: [ModelTileRun]?,
                                  shadow: Bool,
                                  renderEncoder: MTLRenderCommandEncoder) {
        var matrix = matrix
        renderEncoder.setVertexBytes(&matrix, length: MemoryLayout<matrix_float4x4>.stride, index: 2)
        renderEncoder.setVertexBuffer(parts.placements, offset: 0, index: 4)
        for batch in parts.batches(visible: runs, shadow: shadow) {
            let shape = batch.shape
            renderEncoder.setVertexBuffer(shape.buffer, offset: shape.vertexOffset, index: 0)
            renderEncoder.drawIndexedPrimitives(type: .triangle,
                                                indexCount: shape.indexCount,
                                                indexType: .uint32,
                                                indexBuffer: shape.buffer,
                                                indexBufferOffset: shape.indexOffset,
                                                instanceCount: batch.instances.count,
                                                baseVertex: 0,
                                                baseInstance: batch.instances.lowerBound)
        }
    }

    /// The tile's indices, every one or the runs left of it.
    private static func drawIndices(of item: ModelTileDrawItem, runs: [ModelTileRun], renderEncoder: MTLRenderCommandEncoder) {
        let mesh = item.mesh
        guard let indexBuffer = mesh.indexBuffer else { return }
        for run in runs where run.indices.isEmpty == false {
            renderEncoder.drawIndexedPrimitives(type: .triangle,
                                                indexCount: run.indices.count,
                                                indexType: mesh.indexType,
                                                indexBuffer: indexBuffer,
                                                indexBufferOffset: run.indices.lowerBound * MemoryLayout<UInt32>.stride)
        }
    }

    /// A tile's vertex buffer and matrix, and its texture array for a
    /// colour pass, none for a tile of version 7.
    private static func bind(_ item: ModelTileDrawItem,
                             renderEncoder: MTLRenderCommandEncoder,
                             withTextures: Bool) {
        var modelMatrix = item.modelMatrix
        renderEncoder.setVertexBuffer(item.mesh.vertexBuffer, offset: 0, index: 0)
        renderEncoder.setVertexBytes(&modelMatrix, length: MemoryLayout<matrix_float4x4>.stride, index: 2)
        if withTextures, let texture = item.mesh.texture {
            renderEncoder.setFragmentTexture(texture, index: 0)
        }
    }
}
