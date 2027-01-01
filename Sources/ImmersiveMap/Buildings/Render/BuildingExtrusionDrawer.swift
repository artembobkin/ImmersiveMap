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
        /// The lowest and the highest the frame's ground stands, in world
        /// units, between which a lifted building's foot is. Nil when the
        /// relief does not know: its buildings are then never culled.
        var groundHeights: ClosedRange<Float>? = nil
    }

    /// The height no building reaches, in the flat world's units: 2 km at
    /// the equator, more than any tower at any latitude the map draws.
    static func standingCeiling(renderMapSize: Double) -> Float {
        Float(renderMapSize * 2000 / ImmersiveMapProjection.earthCircumferenceMeters)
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
                              projectionView: matrix_float4x4,
                              flatRenderState: FlatRenderState,
                              lift: ReliefLift,
                              look: BuildingLook.Frame? = nil,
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

        // A frame with a look draws every building by the look's shader,
        // a frame without one by the plain shader, which binds none of it.
        let hasLook = look != nil
        extrudedTilePipeline.selectPipeline(renderEncoder: renderEncoder, look: hasLook)
        if var look {
            renderEncoder.setFragmentBytes(&look.uniform, length: MemoryLayout<BuildingLookUniform>.stride, index: 7)
            renderEncoder.setFragmentBuffer(look.heightColors, offset: 0, index: 8)
        }
        renderEncoder.setDepthStencilState(extrudedStencilTestState)
        renderEncoder.setVertexBytes(&cameraUniformValue, length: MemoryLayout<CameraUniform>.stride, index: 1)

        var shadowUniformValue = shadowBinding.uniform
        renderEncoder.setFragmentBytes(&shadowUniformValue, length: MemoryLayout<ShadowUniform>.stride, index: 5)
        renderEncoder.setFragmentTexture(shadowBinding.texture, index: 0)

        var selectedRelief = false
        var boundMetres: Float?
        for item in items where item.heightScale > 0 {
            if (item.liftBuffer != nil) != selectedRelief {
                selectedRelief = item.liftBuffer != nil
                extrudedTilePipeline.selectPipeline(renderEncoder: renderEncoder, relief: selectedRelief, look: hasLook)
            }
            // World units a metre of the tile's heights, by which the shader
            // reads them back in metres. The gradient darkens toward the
            // ground, and a building lying on it is no wall's foot: with no
            // scale any height is past the gradient's end (the shader
            // guards the division).
            var metersToWorldZ = item.isFlat
                ? 0
                : BuildingLook.worldUnitsPerMetre(tile: item.placement.buildingTile.tile,
                                                  renderMapSize: flatRenderState.renderMapSize)
            if let look {
                // The look's draw says its metres and its height colours'
                // scale together, each building's by how far it has risen:
                // a rising building is the colour of its finished height.
                var draw = BuildingLookDrawUniform(
                    metersToWorldZ: metersToWorldZ,
                    heightColorScale: item.isFlat
                        ? 0
                        : look.heightColorScale / item.heightScale)
                renderEncoder.setFragmentBytes(&draw, length: MemoryLayout<BuildingLookDrawUniform>.stride, index: 6)
            } else if boundMetres != metersToWorldZ {
                boundMetres = metersToWorldZ
                renderEncoder.setFragmentBytes(&metersToWorldZ, length: MemoryLayout<Float>.stride, index: 6)
            }
            let buildingTile = item.placement.buildingTile
            renderEncoder.setVertexBuffer(buildingTile.styles.buffer, offset: buildingTile.styles.offset, index: 2)
            // The surface mask bit the state writes where the building
            // lands, the flat surface bit for one lying on the ground, which
            // the app's layers draw over. The priority below it is not
            // tested, it only keeps the reference shaped like every other
            // tile pass's.
            renderEncoder.setStencilReferenceValue(TileSourceStencilPriority.reference(sourceZoom: buildingTile.tile.z)
                                                   | (item.isFlat
                                                       ? TileSourceStencilPriority.flatSurfaceBit
                                                       : TileSourceStencilPriority.surfaceMaskBit))
            drawGeometry(of: item,
                         heightScale: item.heightScale,
                         indexBuffers: indexBuffers,
                         cullingBy: projectionView,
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
    ///
    /// A building a model stands in for (left out of `indexBuffers`) casts
    /// by its faces turned away from the light alone: the map then holds
    /// the far side of its box, the model inside the box stands before it
    /// and is not in its own building's shadow, and the ground and the
    /// neighbours behind are. Such a tile draws a second time from
    /// `farFaceIndexBuffers`, every building of it but the ones of a model
    /// the app has hidden, with the front faces culled: a far face of a
    /// building that casts whole lies behind its near ones and changes
    /// nothing in the map. The light's camera keeps the handedness of the
    /// eye's, so the front face is the world pass's.
    ///
    /// The quarters inside `hole` are left out: no receiver reads their
    /// shadows from the window (`ShadowCasterHole`).
    static func drawShadowCasters(renderEncoder: MTLRenderCommandEncoder,
                                  lightProjectionView: matrix_float4x4,
                                  hole: ShadowCasterHole? = nil,
                                  items: [Item],
                                  indexBuffers: HiddenBuildingIndexBuffers,
                                  farFaceIndexBuffers: HiddenBuildingIndexBuffers,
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
                         indexBuffers: indexBuffers,
                         cullingBy: lightProjectionView,
                         outside: hole,
                         flatRenderState: flatRenderState,
                         lift: lift,
                         renderEncoder: renderEncoder)
        }
        renderEncoder.setFrontFacing(.clockwise)
        renderEncoder.setCullMode(.front)
        for item in items where item.shadowHeightScale > 0 {
            if case .whole = indexBuffers.indices(of: item.placement.buildingTile) { continue }
            if (item.liftBuffer != nil) != selectedRelief {
                selectedRelief = item.liftBuffer != nil
                extrudedTilePipeline.selectShadowPipeline(renderEncoder: renderEncoder, relief: selectedRelief)
            }
            drawGeometry(of: item,
                         heightScale: item.shadowHeightScale,
                         indexBuffers: farFaceIndexBuffers,
                         cullingBy: lightProjectionView,
                         outside: hole,
                         flatRenderState: flatRenderState,
                         lift: lift,
                         renderEncoder: renderEncoder)
        }
        renderEncoder.setCullMode(.none)
        renderEncoder.setDepthClipMode(.clip)
    }

    /// The buildings from straight above into the ground shade's heights
    /// (`GroundShadeWindow`), by the casters' depth-only pipeline and both
    /// faces of every triangle, so the roofs are drawn however they wind.
    static func drawGroundShadeCasters(renderEncoder: MTLRenderCommandEncoder,
                                       projectionView: matrix_float4x4,
                                       items: [Item],
                                       indexBuffers: HiddenBuildingIndexBuffers,
                                       flatRenderState: FlatRenderState,
                                       lift: ReliefLift,
                                       extrudedTilePipeline: ExtrudedTilePipeline,
                                       extrudedDepthState: MTLDepthStencilState) {
        renderEncoder.setCullMode(.none)
        renderEncoder.setDepthStencilState(extrudedDepthState)
        renderEncoder.setDepthClipMode(.clamp)
        var castersValue = ShadowCasterUniform(lightProjectionView: projectionView)
        renderEncoder.setVertexBytes(&castersValue, length: MemoryLayout<ShadowCasterUniform>.stride, index: 1)
        var selectedRelief: Bool?
        for item in items where item.shadowHeightScale > 0 {
            if (item.liftBuffer != nil) != selectedRelief {
                selectedRelief = item.liftBuffer != nil
                extrudedTilePipeline.selectShadowPipeline(renderEncoder: renderEncoder, relief: item.liftBuffer != nil)
            }
            drawGeometry(of: item,
                         heightScale: item.shadowHeightScale,
                         indexBuffers: indexBuffers,
                         cullingBy: projectionView,
                         flatRenderState: flatRenderState,
                         lift: lift,
                         renderEncoder: renderEncoder)
        }
        renderEncoder.setDepthClipMode(.clip)
    }

    /// What the world pass and the casters draw of a placement alike: its
    /// buildings in their square at `heightScale`, less the ones
    /// `indexBuffers` leaves out.
    private static func drawGeometry(of item: Item,
                                     heightScale: Float,
                                     indexBuffers: HiddenBuildingIndexBuffers,
                                     cullingBy projectionView: matrix_float4x4,
                                     outside hole: ShadowCasterHole? = nil,
                                     flatRenderState: FlatRenderState,
                                     lift: ReliefLift,
                                     renderEncoder: MTLRenderCommandEncoder) {
        let buildingTile = item.placement.buildingTile
        let tile = buildingTile.tile
        let originAndSize = ImmersiveMapProjection.flatTileOriginAndSize(x: tile.x,
                                                                         y: tile.y,
                                                                         z: tile.z,
                                                                         worldWrap: item.placement.placeIn.worldWrap,
                                                                         flatRenderPan: flatRenderState.pan,
                                                                         renderMapSize: flatRenderState.renderMapSize)
        // The quarters the pass's camera may see, the frame's or a light's
        // (`TileQuarters.visible`): the rest send nothing to the GPU. On the
        // relief the buildings stand between the frame's lowest and highest
        // ground.
        var quarters = BuildingTileCells.quarters(of: item.placement.cells)
        let byQuarters = buildingTile.cellIndexStarts.isEmpty == false
        let ceiling = standingCeiling(renderMapSize: flatRenderState.renderMapSize)
        let heights: ClosedRange<Float>? = item.liftBuffer == nil
            ? 0...ceiling
            : lift.groundHeights.map { min($0.lowerBound, 0)...(max($0.upperBound, 0) + ceiling) }
        if let heights {
            quarters = TileQuarters.visible(of: quarters,
                                            byQuarters: byQuarters,
                                            projectionView: projectionView,
                                            origin: SIMD2<Float>(originAndSize.x, originAndSize.y),
                                            size: originAndSize.z,
                                            heights: heights)
        }
        // The hole holds the longest shadow on the plane: a building lifted by
        // the relief may throw farther, down a slope, and always casts.
        if let hole, item.liftBuffer == nil {
            quarters = TileQuarters.outside(hole,
                                            of: quarters,
                                            byQuarters: byQuarters,
                                            origin: SIMD2<Float>(originAndSize.x, originAndSize.y),
                                            size: originAndSize.z)
        }
        guard quarters != 0 else { return }
        if let liftBuffer = item.liftBuffer {
            var uniform = BuildingLiftUniform(unitsPerMetre: lift.unitsPerMetre,
                                              datumMetres: lift.datumMetres,
                                              strength: lift.strength)
            renderEncoder.setVertexBuffer(liftBuffer, offset: 0, index: 4)
            renderEncoder.setVertexBytes(&uniform, length: MemoryLayout<BuildingLiftUniform>.stride, index: 5)
        }
        renderEncoder.setVertexBuffer(buildingTile.vertices.buffer, offset: buildingTile.vertices.offset, index: 0)
        var modelMatrix = Self.modelMatrix(tile: tile, originAndSize: originAndSize, heightScale: heightScale)
        renderEncoder.setVertexBytes(&modelMatrix, length: MemoryLayout<matrix_float4x4>.stride, index: 3)
        drawIndices(of: buildingTile,
                    cells: item.placement.cells & BuildingTileCells.mask(ofQuarters: quarters),
                    indexBuffers: indexBuffers,
                    renderEncoder: renderEncoder)
    }

    /// A tile's packed buildings into the flat world: its square at
    /// `originAndSize`, and its heights at true metres
    /// (`BuildingLook.heightCorrection`), `heightScale` of them. The relief's
    /// lift is added after it, in world units, so nothing here scales it.
    static func modelMatrix(tile: Tile, originAndSize: SIMD3<Float>, heightScale: Float) -> matrix_float4x4 {
        let scale = originAndSize.z / TileCoordinateSpace.tileExtent
        return Matrix.translationMatrix(x: originAndSize.x, y: originAndSize.y, z: 0)
            * Matrix.scaleMatrix(sx: scale, sy: scale, sz: scale * heightScale * BuildingLook.heightCorrection(tile: tile))
    }

    /// The tile's buildings in the cells the placement draws
    /// (`BuildingPlacement.cells`), one draw for every run of consecutive
    /// cells, one for a whole tile: from the tile's own index buffer,
    /// or from its working buffer when the frame leaves some buildings out
    /// (`HiddenBuildingIndexBuffers`).
    private static func drawIndices(of buildingTile: BuildingTile,
                                    cells: UInt64,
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
            runs = BuildingTileCells.runs(starts: buildingTile.cellIndexStarts, whole: 0..<indices.count, mask: cells)
        case .working(let working, let indexCount, let cellStarts):
            buffer = working
            offset = 0
            runs = BuildingTileCells.runs(starts: cellStarts, whole: 0..<indexCount, mask: cells)
        case .none:
            return
        }
        for run in runs {
            renderEncoder.drawIndexedPrimitives(type: .triangle,
                                                indexCount: run.count,
                                                indexType: buildingTile.indexType,
                                                indexBuffer: buffer,
                                                indexBufferOffset: offset + run.lowerBound * indexByteCount)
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
