// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import Metal

/// Draws the map's buildings from zoom 11 on: opaque geometry straight into
/// the world pass, before the ground, which then fails its depth test under
/// them. Always solid, there is no translucent path. Each frame it names the
/// building tiles in view, takes the ones the store has on the GPU and what
/// stands in for the rest (`BuildingCoveragePlanner`). A map without a
/// source of buildings draws none.
///
/// The buildings a drawn model stands in for
/// (`SceneModelFrameState.drawnModelIDs`) are left out of the world pass of
/// the same frame, and their tile still draws in one call, from a working
/// index buffer without them (`HiddenBuildingIndexBuffers`). Until its model
/// draws a building stands as any other, so there is never a frame with
/// neither and none with both. In the shadow casters they stay: the model
/// casts nothing, and its building's plain box casts for it.
///
/// The buildings stand from a camera zoom on
/// (`ExtrusionSettings.buildingsMinimumZoom`). Each tile's grow out of the
/// flat map from the frame they first stand in (`ExtrusionRise`), their
/// shadows with them in steps (`ShadowMapReuseController.riseSteps`): all of
/// them when the camera reaches the zoom, and a tile on ground no buildings
/// stood on. A tile taking over from the tiles that drew there keeps their
/// height. Short of that zoom, in tiles coarser than the ones that rise, and
/// under a style that raises no building, they lie flat on the ground and
/// cast nothing.
///
/// Runs before the model tiles, whose models take the height of the
/// buildings they come in over (`BuildingFrameState.standing`), and before
/// the labels and the trees, which read the roofs. Its passes are encoded
/// after every update, so what they leave out is the frame's own.
final class BuildingExtrusionRenderSubsystem: RenderSubsystem {
    let name: String = "BuildingExtrusion"

    /// The source's store, asked for every frame: another source set on the
    /// open map is another store (`RenderPersistentContext`).
    private let storeProvider: () -> BuildingTileStore?
    private let extrudedTilePipeline: ExtrudedTilePipeline
    /// Depth-only state of the shadow-caster pass (no stencil attachment there).
    private let extrudedDepthState: MTLDepthStencilState
    /// World-pass buildings: scene depth plus the surface mask bit.
    private let extrudedStencilTestState: MTLDepthStencilState
    private let depthDisabledState: MTLDepthStencilState
    private let shadowMapTextureProvider: () -> MTLTexture?
    private let shadowFallbackTexture: MTLTexture
    /// The index buffers the tiles draw from while the frame's models
    /// stand in for some of their buildings, shared by the world pass and
    /// the casters that cast by both faces.
    private let hiddenBuildingIndexBuffers = HiddenBuildingIndexBuffers()
    /// The index buffers the far faces cast from, in a tile a model stands
    /// in for a building of: every building, the ones models stand in for
    /// too, less those of the models the app has hidden.
    private let casterIndexBuffers = HiddenBuildingIndexBuffers()
    private let reliefLifts = BuildingReliefLifts()
    private var rise = ExtrusionRise<VisibleTile>()
    /// The buildings' look, made at the first frame that has one.
    private var buildingLook: BuildingLook?
    private var items: [BuildingExtrusionDrawer.Item] = []
    /// The squares the last frame drew, for what stands in for a tile on
    /// its way (`BuildingCoveragePlanner.placements`).
    private var shownSquares: Set<VisibleTile> = []
    /// The ground the frame wants buildings on (`PyramidCoverage.pieces`).
    private var wantedPieces: [PyramidCoverage.Piece] = []

    /// `store` is nil for a map without a source of buildings.
    init(store: @escaping @autoclosure () -> BuildingTileStore?,
         extrudedTilePipeline: ExtrudedTilePipeline,
         extrudedDepthState: MTLDepthStencilState,
         extrudedStencilTestState: MTLDepthStencilState,
         depthDisabledState: MTLDepthStencilState,
         shadowMapTextureProvider: @escaping () -> MTLTexture?,
         shadowFallbackTexture: MTLTexture) {
        self.storeProvider = store
        self.extrudedTilePipeline = extrudedTilePipeline
        self.extrudedDepthState = extrudedDepthState
        self.extrudedStencilTestState = extrudedStencilTestState
        self.depthDisabledState = depthDisabledState
        self.shadowMapTextureProvider = shadowMapTextureProvider
        self.shadowFallbackTexture = shadowFallbackTexture
    }

    func update(frameContext: FrameContext) {
        let planned = planPlacements(frameContext: frameContext)
        // A tile with models alone is placed as any other, and has no
        // building to draw. The tiles next to the view are placed for
        // their models: the buildings draw, and cast, over the ground in
        // view alone (`BuildingCoveragePlanner.placements(_:onGroundOf:)`).
        let placed = planned.filter(\.buildingTile.hasBuildings)
        let placements = BuildingCoveragePlanner.placements(placed, onGroundOf: wantedPieces.map(\.square))
        // The frame's settings: a change applies to the open map.
        let extrusion = frameContext.services.settings.scene.extrusion
        let cameraRaises = frameContext.planningZoom >= extrusion.buildingsMinimumZoom
        let coarsestRaisedZoom = BuildingCoveragePlanner.coarsestRaisedZoom(minimumZoom: extrusion.buildingsMinimumZoom)
        func isStanding(_ placement: BuildingPlacement) -> Bool {
            cameraRaises && placement.placeIn.z >= coarsestRaisedZoom && placement.buildingTile.isFlat == false
        }
        let stands = placements.map(isStanding)
        let time = frameContext.time
        // A tile taking over the ground of standing buildings (a coarser
        // tile's children, or the other way) keeps their height. The tiles
        // next to the view rise with the rest, undrawn, so their buildings
        // stand when the view reaches them.
        rise.advance(keys: placed.lazy.filter(isStanding).map(\.placeIn),
                     time: time,
                     seconds: extrusion.riseSeconds,
                     overlaps: { $0.worldWrap == $1.worldWrap && $0.tile.sharesGround(with: $1.tile) })
        let liftBuffers = reliefLifts.update(
            placements: placements,
            groundPlacements: frameContext.state[TilePlacementState.self].placeTilesContext.tilePlacements,
            relief: frameContext.services.groundRelief,
            device: extrudedTilePipeline.pipelineState.device)

        items.removeAll(keepingCapacity: true)
        var state = BuildingFrameState()
        state.placements = planned
        state.wanted = wantedPieces
        var signature = Hasher()
        for (index, placement) in placements.enumerated() {
            // 0 for a tile lying flat.
            let scale = stands[index] ? rise.heightScale(of: placement.placeIn, time: time) : 0
            let riseStep = ShadowMapReuseController.riseStep(scale)
            items.append(BuildingExtrusionDrawer.Item(placement: placement,
                                                      heightScale: max(scale, BuildingExtrusionDrawer.flatHeightScale),
                                                      shadowHeightScale: riseStep,
                                                      isFlat: stands[index] == false,
                                                      liftBuffer: liftBuffers[index]))
            state.roofs.add(placement, rise: scale)
            signature.combine(ObjectIdentifier(placement.buildingTile))
            signature.combine(placement.cells)
            signature.combine(scale)
            if stands[index], let since = rise.startTime(of: placement.placeIn) {
                state.standingPlacements.append(placement)
                state.standingRiseSteps.append(riseStep)
                state.standing.append(BuildingFrameState.Standing(square: placement.placeIn, since: since))
            }
        }
        state.roofsSignature = signature.finalize()
        frameContext.state[BuildingFrameState.self] = state
        frameContext.state[ExtrusionRiseFrameState.self].isRising = frameContext.state[ExtrusionRiseFrameState.self].isRising || rise.isAnimating
    }

    /// What the camera sees of the ground and from where, for the tiles
    /// deeper than the map's.
    private func nearTiles(_ frameContext: FrameContext) -> PyramidCoverage.Near {
        let flat = frameContext.resolvedPresentation.flatRenderState
        let mapZoom = frameContext.visibleContent.tileZoomLevel
        let eye = frameContext.cameraEye
        func place(_ point: SIMD2<Float>) -> SIMD2<Double> { flat.normalizedMercator(ofWorldPoint: SIMD2<Double>(point)) }
        // A camera no closer than the map's tiles wants none of them.
        let footprint = Int(max(frameContext.planningZoom, 0)) > mapZoom
            ? CoveragePolygonBuilder.make(cameraMatrix: frameContext.cameraMatrices.projectionView)?.vertices.map(place) ?? []
            : []
        return PyramidCoverage.Near(count: frameContext.services.nearBuildingTileCount,
                                    footprint: footprint,
                                    eye: place(SIMD2<Float>(eye.x, eye.y)),
                                    eyeHeight: Double(eye.z) / flat.renderMapSize,
                                    shown: Set(wantedPieces.lazy.map(\.tile).filter { $0.z > mapZoom }))
    }

    /// The frame's building tiles: asks the store for the ones in view,
    /// nearest first, and places what is in.
    private func planPlacements(frameContext: FrameContext) -> [BuildingPlacement] {
        var tiles: [Tile] = []
        var pending: [Tile] = []
        defer {
            frameContext.services.diagnostics.setCounter(.buildingTiles, value: tiles.count)
            frameContext.services.diagnostics.setCounter(.pendingBuildingTiles, value: pending.count)
        }
        guard let store = storeProvider() else { return [] }
        let visibleContent = frameContext.visibleContent
        wantedPieces = frameContext.renderSurfaceMode == .flat
            ? PyramidCoverage.pieces(targets: visibleContent.visibleTiles,
                                     baseZoom: visibleContent.tileZoomLevel,
                                     cameraZoom: frameContext.planningZoom,
                                     zooms: BuildingTile.zooms,
                                     near: nearTiles(frameContext))
            : []
        // The tiles next to those in view as well, where the models draw: a
        // model reaches over its tile's edge, and its shadow further still.
        // They end with the last ring that has building tiles.
        var pieces = wantedPieces
        if frameContext.services.settings.modelArchive.hasSource {
            pieces += PyramidCoverage.neighbours(of: wantedPieces, visibleContent: visibleContent, zooms: BuildingTile.zooms)
        }
        let pieceBySquare = Dictionary(pieces.map { ($0.square, $0) }, uniquingKeysWith: { first, _ in first })
        let wanted = TileDemandPriorityMath.sortedByCameraProximity(
            pieces.map(\.square),
            centerWorldMercator: visibleContent.centerWorldMercator,
            renderSurfaceMode: frameContext.renderSurfaceMode).compactMap { pieceBySquare[$0] }
        var seen = Set<Tile>()
        tiles = wanted.map(\.tile.tile).filter { seen.insert($0).inserted }
        let contents = store.contents(for: tiles)
        pending = contents.pending
        let readyByTile = Dictionary(contents.ready.map { ($0.tile, $0) }, uniquingKeysWith: { first, _ in first })
        // Made for the first tile on its way, and not at all for a frame
        // with every tile in.
        var tilesOverHeld: Set<Tile>?
        let placements = BuildingCoveragePlanner.placements(
            wanted: wanted,
            shown: shownSquares,
            state: { tile in
                if let ready = readyByTile[tile] { return .ready(ready) }
                return store.isKnownEmpty(tile) ? .empty : .absent
            },
            held: { store.heldContents(of: $0) },
            holdsFiner: { tile in
                let over = tilesOverHeld ?? BuildingCoveragePlanner.tilesOver(store.heldTiles())
                tilesOverHeld = over
                return over.contains(tile)
            })
        shownSquares = Set(placements.map(\.placeIn))
        return placements
    }

    private static func lift(_ frameContext: FrameContext) -> BuildingExtrusionDrawer.ReliefLift {
        guard let relief = frameContext.services.groundRelief else { return .plane }
        // The frame's ground at the strength of a mountain: the most any
        // building's foot rises or sinks.
        let unitsPerMetre = relief.worldUnitsPerMetre * relief.strength
        let groundHeights = relief.heightRangeMetres.map { range in
            ((range.lowerBound - relief.datumMetres) * unitsPerMetre)...((range.upperBound - relief.datumMetres) * unitsPerMetre)
        }
        return BuildingExtrusionDrawer.ReliefLift(unitsPerMetre: relief.worldUnitsPerMetre,
                                                  datumMetres: relief.datumMetres,
                                                  strength: relief.strength,
                                                  groundHeights: groundHeights)
    }

    /// The frame's look of the buildings, nil for the plain ones
    /// (`BuildingLook`). The city's daylight is the plane's, off where the
    /// relief raises the ground.
    private func look(_ frameContext: FrameContext) -> BuildingLook.Frame? {
        let scene = frameContext.services.settings.scene
        let onPlane = frameContext.renderSurfaceMode == .flat
            && (frameContext.services.groundRelief?.isActive ?? false) == false
        if buildingLook == nil {
            // Nothing is made for a map that never asks for a look.
            guard scene.extrusion.buildingHeightColors.isEmpty == false
                    || BuildingLook.lighting(scene.cityLighting, zoom: frameContext.planningZoom, onPlane: onPlane) != nil else {
                return nil
            }
            buildingLook = BuildingLook(device: extrudedTilePipeline.pipelineState.device)
        }
        return buildingLook?.frame(scene: scene, zoom: frameContext.planningZoom, onPlane: onPlane)
    }

    func encode(layer: RenderLayer, encoder: MTLRenderCommandEncoder, frameContext: FrameContext) {
        guard items.isEmpty == false else { return }
        let flatRenderState = frameContext.resolvedPresentation.flatRenderState
        if let slot = ShadowCascadeSlot(casterLayer: layer) {
            guard let lightProjectionView = frameContext.shadowFrameState?.lightProjectionView(for: slot) else { return }
            // The casters are the building coverage, the same partition the
            // world pass draws, so a building casts exactly once a window.
            // A building a model stands in for casts for its model, which
            // casts nothing itself, by its far faces alone, and not at all
            // for a model the app has hidden.
            let models = frameContext.state[SceneModelFrameState.self]
            hiddenBuildingIndexBuffers.update(hidingModels: models.drawnModelIDs)
            casterIndexBuffers.update(hidingModels: models.hiddenDrawnModelIDs)
            BuildingExtrusionDrawer.drawShadowCasters(renderEncoder: encoder,
                                                      lightProjectionView: lightProjectionView,
                                                      hole: frameContext.shadowMapReuse.casterHole(for: slot),
                                                      items: items,
                                                      indexBuffers: hiddenBuildingIndexBuffers,
                                                      farFaceIndexBuffers: casterIndexBuffers,
                                                      flatRenderState: flatRenderState,
                                                      lift: Self.lift(frameContext),
                                                      extrudedTilePipeline: extrudedTilePipeline,
                                                      extrudedDepthState: extrudedDepthState)
            return
        }

        if layer == .groundShadeCasters {
            guard let shade = frameContext.shadowFrameState?.groundShade else { return }
            // From above a building stands whatever draws in its place: the
            // roofs of every one but those of a model the app has hidden.
            casterIndexBuffers.update(hidingModels: frameContext.state[SceneModelFrameState.self].hiddenDrawnModelIDs)
            BuildingExtrusionDrawer.drawGroundShadeCasters(renderEncoder: encoder,
                                                           projectionView: shade.projectionView,
                                                           items: items,
                                                           indexBuffers: casterIndexBuffers,
                                                           flatRenderState: flatRenderState,
                                                           lift: Self.lift(frameContext),
                                                           extrudedTilePipeline: extrudedTilePipeline,
                                                           extrudedDepthState: extrudedDepthState)
            return
        }

        guard layer == .buildingExtrusion else { return }
        let shadowBinding = ShadowReceiverBinding.resolve(frameContext: frameContext,
                                                          shadowMapTexture: shadowMapTextureProvider(),
                                                          fallbackTexture: shadowFallbackTexture)
        hiddenBuildingIndexBuffers.update(hidingModels: frameContext.state[SceneModelFrameState.self].drawnModelIDs)
        GroundFogUniform.bind(GroundFogUniform.resolveForBuildings(frameContext: frameContext), encoder: encoder)
        // The buildings' colours are the frame's palette's (`TilePaletteFrame`).
        frameContext.state[TilePaletteFrame.self].bind(encoder: encoder)
        BuildingExtrusionDrawer.drawBuildings(renderEncoder: encoder,
                                              cameraUniform: frameContext.cameraUniform,
                                              shadowBinding: shadowBinding,
                                              items: items,
                                              indexBuffers: hiddenBuildingIndexBuffers,
                                              projectionView: frameContext.cameraMatrices.projectionView,
                                              flatRenderState: flatRenderState,
                                              lift: Self.lift(frameContext),
                                              look: look(frameContext),
                                              extrudedTilePipeline: extrudedTilePipeline,
                                              extrudedStencilTestState: extrudedStencilTestState,
                                              depthDisabledState: depthDisabledState)
    }

    func handleMemoryWarning() {
        storeProvider()?.handleMemoryWarning()
    }
}
