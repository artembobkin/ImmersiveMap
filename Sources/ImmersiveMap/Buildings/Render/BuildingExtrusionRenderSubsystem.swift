// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import Metal
import simd

/// Draws the map's buildings from zoom 11 on: opaque geometry straight into
/// the world pass, before the ground, which then fails its depth test under
/// them. Always solid, there is no translucent path. The buildings of a tile
/// draw where the frame draws its ground (`BuildingCoveragePlanner`), and
/// the closer ones where the view falls come from a store of
/// their own (`BuildingTileStore`). A map without a source of buildings
/// draws none.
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
/// the labels, which read how far the roofs have risen. Its passes are encoded
/// after every update, so what they leave out is the frame's own.
final class BuildingExtrusionRenderSubsystem: RenderSubsystem {
    let name: String = "BuildingExtrusion"

    /// The closer buildings' store, asked for every frame: another source set
    /// on the open map is another store (`RenderPersistentContext`).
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
    /// The buildings of the ground as last placed
    /// (`TilePlacementState.placementVersion`).
    private var groundPlacements: (version: UInt64, placements: [BuildingPlacement])?
    /// The closer tiles, as last chosen.
    private var closerTiles = CloserBuildingTiles()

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
        // A tile with models alone is placed as any other, and has no
        // building to draw. The tiles beside the view are placed for their
        // models: the buildings draw, and cast, over the ground in view
        // alone, as the shadow windows are wider than the view and would
        // take every one of them.
        let coverage = planPlacements(frameContext: frameContext)
        let placements = coverage.inView.filter(\.buildingTile.hasBuildings)
        let beside = frameContext.renderSurfaceMode == .flat ? frameContext.state[TilePlacementState.self].besideBuildings : []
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
        // beside the view rise with the rest, undrawn, so their buildings
        // stand when the view reaches them.
        rise.advance(keys: (placements + beside.filter(\.buildingTile.hasBuildings)).lazy.filter(isStanding).map(\.placeIn),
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
        state.placements = coverage.inView
        state.besidePlacements = beside
        state.closerTiles = coverage.closerTiles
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
            state.rises[placement.placeIn] = scale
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

    /// The buildings over the ground in view: those of the map tiles the
    /// frame draws, and where the view falls near the eye the closer ones,
    /// each tile as it comes in (`CloserBuildingTiles`). Until then, and
    /// where the source has none, the map tile's own stand.
    private func planPlacements(frameContext: FrameContext) -> (inView: [BuildingPlacement], closerTiles: [Tile]) {
        let ground = frameContext.state[TilePlacementState.self]
        let isFlat = frameContext.renderSurfaceMode == .flat
        var placements: [BuildingPlacement] = []
        if isFlat {
            if groundPlacements?.version != ground.placementVersion {
                groundPlacements = (ground.placementVersion,
                                    BuildingCoveragePlanner.placements(onGround: ground.placeTilesContext.tilePlacements))
            }
            placements = groundPlacements?.placements ?? []
        }
        let store = storeProvider()
        if isFlat, store != nil {
            closerTiles.update(footprint: footprint(frameContext),
                               eye: frameContext.flatRenderState.normalizedMercator(
                                   ofWorldPoint: SIMD2(Double(frameContext.cameraEye.x), Double(frameContext.cameraEye.y))),
                               cameraZoom: frameContext.planningZoom,
                               baseZoom: frameContext.visibleContent.tileZoomLevel)
        } else {
            closerTiles = CloserBuildingTiles()
        }
        // Asked for every frame, for none as well: the store lets go of
        // what no frame wants, and answers a refresh, on this call.
        let closer = store?.contents(for: closerTiles.taken) ?? (ready: [], pending: [])
        if closerTiles.areShown, closer.ready.isEmpty == false {
            placements = BuildingCoveragePlanner.placements(placements, with: closer.ready)
        }
        frameContext.services.diagnostics.setCounter(.buildingTiles, value: placements.count)
        frameContext.services.diagnostics.setCounter(.pendingBuildingTiles, value: closer.pending.count)
        return (placements, closerTiles.taken)
    }

    /// The ground in view, a convex polygon in normalized Mercator.
    private func footprint(_ frameContext: FrameContext) -> [SIMD2<Double>] {
        let flat = frameContext.flatRenderState
        return CoveragePolygonBuilder.make(cameraMatrix: frameContext.cameraMatrices.projectionView)?.vertices
            .map { flat.normalizedMercator(ofWorldPoint: SIMD2<Double>($0)) } ?? []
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
