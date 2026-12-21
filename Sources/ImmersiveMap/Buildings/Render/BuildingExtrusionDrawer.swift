// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import simd

enum BuildingExtrusionDrawer {
    /// One placement as the frame draws it.
    struct Item {
        let placement: BuildingPlacement
        /// The share of their height the buildings draw at: how far they
        /// have risen out of the ground (`ExtrusionRise`), or
        /// `flatHeightScale` for buildings lying flat.
        let heightScale: Float
        /// The same for the shadows, which rise in steps
        /// (`ShadowMapReuseController.riseStep`). At 0 nothing is cast.
        let shadowHeightScale: Float
        let isFlat: Bool
        /// The buildings' lifts over the ground relief, the terrain's
        /// metres under each (`BuildingReliefLifts`), nil for a placement
        /// that stands on the plane.
        let liftBuffer: MTLBuffer?
    }

    /// The frame's relief the lifts are drawn by (`GroundReliefFrame`): the
    /// terrain's height under the point the camera looks at, in the lifts'
    /// own metres, the frame's strength, and the world units a metre of
    /// terrain rises by this frame, one for every tile. So the lifts hold at
    /// any zoom and through the relief's fade.
    struct ReliefLift {
        static let plane = ReliefLift(unitsPerMetre: 0, datumMetres: 0, strength: 1)

        let unitsPerMetre: Float
        let datumMetres: Float
        let strength: Float
    }

    /// The share of their height the buildings lying flat draw at: off zero,
    /// since the roofs' normals come out of the scaled matrix, and far under
    /// what shows. Any standing surface draws over the ground's plane, at
    /// any height, so a flat building does not flicker against it.
    static let flatHeightScale: Float = 0.001

    /// Opaque building geometry with depth test and depth write, straight
    /// into the world pass. Nothing keeps tiles apart per pixel: the
    /// building coverage draws each piece of ground from one tile
    /// (`BuildingCoveragePlanner`), so no two of them draw over the same.
    static func drawBuildings(renderEncoder: MTLRenderCommandEncoder,
                              cameraUniform: CameraUniform,
                              shadowBinding: ShadowReceiverBinding,
                              items: [Item],
                              indexBuffers: HiddenBuildingIndexBuffers,
                              flatRenderState: FlatRenderState,
                              lift: ReliefLift,
                              extrudedTilePipeline: ExtrudedTilePipeline,
                              extrudedStencilTestState: MTLDepthStencilState,
                              depthDisabledState: MTLDepthStencilState) {
        var cameraUniformValue = cameraUniform
        // The walls and lids are wound clockwise on purpose (the exterior
        // ring is forced clockwise in BuildingExtrusionMeshBuilder and the
        // lids match it), so their front face is Metal's
        // default. Declared here rather than inherited: the tile drawers in
        // the same encoder declare counter-clockwise for the ground.
        renderEncoder.setFrontFacing(.clockwise)
        renderEncoder.setCullMode(.back)

        extrudedTilePipeline.selectPipeline(renderEncoder: renderEncoder)
        renderEncoder.setDepthStencilState(extrudedStencilTestState)
        renderEncoder.setVertexBytes(&cameraUniformValue, length: MemoryLayout<CameraUniform>.stride, index: 1)

        var shadowUniformValue = shadowBinding.uniform
        renderEncoder.setFragmentBytes(&shadowUniformValue, length: MemoryLayout<ShadowUniform>.stride, index: 5)
        renderEncoder.setFragmentTexture(shadowBinding.texture, index: 0)

        // World-units-per-meter along z for the depth-cue vertical gradient.
        // Local vertex z = meters * 2^(tileZoom - anchorZoom) and the model
        // matrix scales by renderMapSize / (4096 * 2^tileZoom), so the tile
        // zoom cancels and one per-frame constant serves every tile (assumes
        // the default style extrusionAnchorZoom of 16; a style with a custom
        // anchor shifts the gradient proportionally, which is only a tonal
        // cue).
        let metersToWorldZ = Float(flatRenderState.renderMapSize / (4096.0 * 65536.0))

        var selectedRelief = false
        var boundFlat: Bool?
        for item in items where item.heightScale > 0 {
            if (item.liftBuffer != nil) != selectedRelief {
                selectedRelief = item.liftBuffer != nil
                extrudedTilePipeline.selectPipeline(renderEncoder: renderEncoder, relief: selectedRelief)
            }
            if boundFlat != item.isFlat {
                boundFlat = item.isFlat
                // The gradient darkens toward the ground, and a building
                // lying on it is no wall's foot: with no scale any height is
                // past the gradient's end (the shader guards the division).
                var metres = item.isFlat ? 0 : metersToWorldZ
                renderEncoder.setFragmentBytes(&metres, length: MemoryLayout<Float>.stride, index: 6)
            }
            let buildingTile = item.placement.buildingTile
            renderEncoder.setVertexBuffer(buildingTile.styles.buffer, offset: buildingTile.styles.offset, index: 2)
            // The surface mask bit the state writes where the building
            // lands. The priority below it is not tested, it only keeps the
            // reference shaped like every other tile pass's.
            renderEncoder.setStencilReferenceValue(TileSourceStencilPriority.reference(sourceZoom: buildingTile.tile.z)
                                                   | TileSourceStencilPriority.surfaceMaskBit)
            drawGeometry(of: item,
                         heightScale: item.heightScale,
                         projection: cameraUniform.matrix,
                         indexBuffers: indexBuffers,
                         flatRenderState: flatRenderState,
                         lift: lift,
                         renderEncoder: renderEncoder)
        }

        renderEncoder.setCullMode(.none)
        renderEncoder.setDepthStencilState(depthDisabledState)
    }

    /// Same geometry replayed depth-only from the light's orthographic
    /// camera, one draw per geometry (one window, so nothing to instance
    /// over). Cull `.none`: winding juggling is
    /// pointless in a depth-only pass, and drawing both faces partially
    /// covers the wall quads missing on tile boundaries. No encoder depth
    /// bias: the receiver-side bias is computed per frame from the actual
    /// texel footprint (ShadowFrameStateResolver), which keeps shadows
    /// attached to building bases. Depth clamp (pancaking) keeps casters
    /// taller than the fitted near plane instead of clipping them away.
    static func drawShadowCasters(renderEncoder: MTLRenderCommandEncoder,
                                  lightProjectionView: matrix_float4x4,
                                  region: ShadowRegion? = nil,
                                  items: [Item],
                                  indexBuffers: HiddenBuildingIndexBuffers,
                                  flatRenderState: FlatRenderState,
                                  lift: ReliefLift,
                                  extrudedTilePipeline: ExtrudedTilePipeline,
                                  extrudedDepthState: MTLDepthStencilState) {
        renderEncoder.setCullMode(.none)
        extrudedTilePipeline.selectShadowPipeline(renderEncoder: renderEncoder)
        renderEncoder.setDepthStencilState(extrudedDepthState)
        renderEncoder.setDepthClipMode(.clamp)
        var castersValue = ShadowCasterUniform(lightProjectionView: lightProjectionView)
        renderEncoder.setVertexBytes(&castersValue, length: MemoryLayout<ShadowCasterUniform>.stride, index: 1)
        var selectedRelief = false
        for item in items where item.shadowHeightScale > 0 {
            if (item.liftBuffer != nil) != selectedRelief {
                selectedRelief = item.liftBuffer != nil
                extrudedTilePipeline.selectShadowPipeline(renderEncoder: renderEncoder, relief: selectedRelief)
            }
            drawGeometry(of: item,
                         heightScale: item.shadowHeightScale,
                         projection: lightProjectionView,
                         region: region,
                         indexBuffers: indexBuffers,
                         flatRenderState: flatRenderState,
                         lift: lift,
                         renderEncoder: renderEncoder)
        }
        renderEncoder.setDepthClipMode(.clip)
    }

    /// What the world pass and the casters draw of a placement alike: its
    /// buildings in their square at `heightScale`, less the ones a model
    /// stands in for (`indexBuffers`), which cast no shadow either.
    private static func drawGeometry(of item: Item,
                                     heightScale: Float,
                                     projection: matrix_float4x4,
                                     region: ShadowRegion? = nil,
                                     indexBuffers: HiddenBuildingIndexBuffers,
                                     flatRenderState: FlatRenderState,
                                     lift: ReliefLift,
                                     renderEncoder: MTLRenderCommandEncoder) {
        if let liftBuffer = item.liftBuffer {
            var uniform = BuildingLiftUniform(unitsPerMetre: lift.unitsPerMetre,
                                              datumMetres: lift.datumMetres,
                                              strength: lift.strength)
            renderEncoder.setVertexBuffer(liftBuffer, offset: 0, index: 4)
            renderEncoder.setVertexBytes(&uniform, length: MemoryLayout<BuildingLiftUniform>.stride, index: 5)
        }
        let buildingTile = item.placement.buildingTile
        var modelMatrix = placementMatrix(item.placement, heightScale: heightScale, flatRenderState: flatRenderState)
        var clip: MeshClip?
        if item.liftBuffer == nil {
            let matrix = projection * modelMatrix
            clip = region?.clip(matrix) ?? MeshClip(matrix)
            let box = buildingTile.bounds.whole
            if clip?.intersects(minimum: box.minimum, maximum: box.maximum) == false { return }
        }
        renderEncoder.setVertexBuffer(buildingTile.vertices.buffer, offset: buildingTile.vertices.offset, index: 0)
        renderEncoder.setVertexBytes(&modelMatrix, length: MemoryLayout<matrix_float4x4>.stride, index: 3)
        drawIndices(of: buildingTile,
                    quarters: item.placement.quarters,
                    clip: clip,
                    indexBuffers: indexBuffers,
                    renderEncoder: renderEncoder)
    }

    /// The same matrix places the vertices and their shadow footprint.
    static func placementMatrix(_ placement: BuildingPlacement, heightScale: Float,
                                flatRenderState: FlatRenderState) -> matrix_float4x4 {
        let tile = placement.buildingTile.tile
        let square = ImmersiveMapProjection.flatTileOriginAndSize(x: tile.x, y: tile.y, z: tile.z,
                                                                  worldWrap: placement.placeIn.worldWrap,
                                                                  flatRenderPan: flatRenderState.pan,
                                                                  renderMapSize: flatRenderState.renderMapSize)
        let scale = square.z / TileCoordinateSpace.tileExtent
        return Matrix.translationMatrix(x: square.x, y: square.y, z: 0)
            * Matrix.scaleMatrix(sx: scale, sy: scale, sz: scale * heightScale)
    }

    /// The tile's buildings in the quarters the placement draws
    /// (`BuildingPlacement.quarters`), from the tile's own index buffer,
    /// or from its working buffer when the frame leaves some buildings out
    /// (`HiddenBuildingIndexBuffers`).
    private static func drawIndices(of buildingTile: BuildingTile,
                                    quarters: UInt8,
                                    clip: MeshClip?,
                                    indexBuffers: HiddenBuildingIndexBuffers,
                                    renderEncoder: MTLRenderCommandEncoder) {
        let indices = buildingTile.indices
        let indexByteCount = buildingTile.indexType == .uint16 ? MemoryLayout<UInt16>.stride : MemoryLayout<UInt32>.stride
        let buffer: MTLBuffer
        let offset: Int
        let runs: [Range<Int>]
        switch indexBuffers.indices(of: buildingTile) {
        case .whole:
            buffer = indices.buffer
            offset = indices.offset
            runs = TileQuarters.runs(starts: buildingTile.quarterIndexStarts, whole: 0..<indices.count, mask: quarters)
        case .working(let working, let indexCount, let quarterStarts):
            buffer = working
            offset = 0
            runs = TileQuarters.runs(starts: quarterStarts, whole: 0..<indexCount, mask: quarters)
        case .none:
            return
        }
        func draw(_ run: Range<Int>) {
            renderEncoder.drawIndexedPrimitives(type: .triangle,
                                                indexCount: run.count,
                                                indexType: buildingTile.indexType,
                                                indexBuffer: buffer,
                                                indexBufferOffset: offset + run.lowerBound * indexByteCount)
        }
        // A lift can take a roof outside the loader's box. A working
        // buffer has other offsets and its tile never has a block table.
        for run in runs {
            if let clip {
                buildingTile.visibility.forEachRun(in: run, clip: clip, draw)
            } else {
                draw(run)
            }
        }
    }
}

/// Mirror of `BuildingLift` in TileExtruded.metal (vertex buffer 5): the
/// world units a metre spans over the tile, the datum in metres that the
/// tile's lifts are drawn from, and the frame's strength
/// (`GroundReliefFrame.strength`), as the ground's
/// `GroundReliefUniform`.
struct BuildingLiftUniform {
    var unitsPerMetre: Float
    var datumMetres: Float
    var strength: Float
    var padding: Float = 0

    init(unitsPerMetre: Float, datumMetres: Float, strength: Float) {
        self.unitsPerMetre = unitsPerMetre
        self.datumMetres = datumMetres
        self.strength = strength
    }
}
