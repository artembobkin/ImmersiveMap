// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import simd

/// Draws the roads of the road tiles (`ImmersiveMapSettings.roadArchive`):
/// each frame it names the road tiles in and around the view, takes the
/// ones the store has on the GPU, and draws each in the scene models'
/// layer, one draw a tile, under the depth, the light and the shadows the
/// buildings and the models draw under. The roads draw on the flat map
/// only.
///
/// Which tiles those are follows the map's rings as the model tiles do
/// (`PyramidCoverage`), and which draw while some are on their way is the
/// same planner's answer (`ModelTilePlanner`): a tile on its way is drawn
/// as the loaded tile of another zoom over its ground, or not at all.
///
/// The tiles a frame draws are named for the map's own flat roads
/// (`RoadTileFrameState.drawnTiles`), which are left out inside those
/// squares in the same frame (`RoadTileHiding`). A tile that is not drawn
/// (not loaded yet, missing, unreadable, let go of, or the roads turned
/// off) is not named, and the flat roads draw there.
///
/// An object of a drawn tile can stand in for buildings, a bridge's tower
/// for the box the map has there: its id joins the ids of the models the
/// frame draws and of the ones whose buildings cast nothing
/// (`SceneModelFrameState.drawnModelIDs`, `hiddenDrawnModelIDs`), so a
/// building that names it is left out of the frame and casts no shadow, the
/// tile's shadow mesh casting in its place. The building is back in the
/// frame the tile is not drawn.
///
/// A tile's shadow mesh casts into the shadow map, depth alone, in the
/// camera's view or not. A tile never moves, so the map is drawn again only
/// when the tiles that cast change (`SceneModelFrameState.staticShadowCasters`).
///
/// Runs after the model tiles' subsystem, whose drawn models the stand-ins
/// join, and before the flat ground's, which reads the drawn tiles.
final class RoadTileRenderSubsystem: RenderSubsystem, RenderPassAvailabilityProvider {
    let name: String = "RoadTiles"

    /// The source's store, asked for every frame: another source set on
    /// the open map is another store (`RenderPersistentContext`).
    private let storeProvider: () -> RoadTileStore?
    private var store: RoadTileStore? { storeProvider() }
    /// The app's darkness over the style's, read each frame: the night
    /// darkens the roads as it does the models' walls.
    private let darknessSource: ModelTileDarknessSource
    private let pipeline: RoadTilePipeline
    private let extrudedDepthState: MTLDepthStencilState
    private let surfaceMaskState: MTLDepthStencilState
    private let depthDisabledState: MTLDepthStencilState
    private let shadowMapTextureProvider: () -> MTLTexture?
    private let shadowFallbackTexture: MTLTexture
    /// The drawn tiles in the camera's view.
    private var drawItems: [RoadTileDrawItem] = []
    /// The drawn tiles with a shadow mesh, inside the light's windows.
    private var casterItems: [RoadTileDrawItem] = []
    /// The tiles the last frame drew, which stay on screen while the tiles
    /// in their place load (`ModelTilePlanner.plan`).
    private var shownTiles: Set<VisibleTile> = []
    /// The tiles the last frame wanted.
    private var lastWanted: [VisibleTile] = []
    /// The stand-in ids of the meshes last drawn (`standInIDs(of:)`).
    private var drawnStandIns: (meshes: Set<ObjectIdentifier>, ids: Set<String>) = ([], [])

    /// `store` is nil for a map without a source of road tiles, or with
    /// the roads off: the subsystem then does nothing.
    init(store: @escaping @autoclosure () -> RoadTileStore?,
         darknessSource: ModelTileDarknessSource,
         pipeline: RoadTilePipeline,
         extrudedDepthState: MTLDepthStencilState,
         surfaceMaskState: MTLDepthStencilState,
         depthDisabledState: MTLDepthStencilState,
         shadowMapTextureProvider: @escaping () -> MTLTexture?,
         shadowFallbackTexture: MTLTexture) {
        self.storeProvider = store
        self.darknessSource = darknessSource
        self.pipeline = pipeline
        self.extrudedDepthState = extrudedDepthState
        self.surfaceMaskState = surfaceMaskState
        self.depthDisabledState = depthDisabledState
        self.shadowMapTextureProvider = shadowMapTextureProvider
        self.shadowFallbackTexture = shadowFallbackTexture
    }

    func update(frameContext: FrameContext) {
        drawItems.removeAll(keepingCapacity: true)
        casterItems.removeAll(keepingCapacity: true)
        guard let store else {
            shownTiles = []
            lastWanted = []
            return
        }
        // The frame's settings: a change applies to the open map.
        let settings = frameContext.services.settings.roadArchive
        let draws = settings.isEnabled
            && frameContext.renderSurfaceMode == .flat
            && frameContext.planningZoom >= settings.minimumZoom
        let zooms = RoadTile.zooms
        let flatRenderState = frameContext.resolvedPresentation.flatRenderState
        let distance = PyramidCoverage.Distance(eye: frameContext.cameraEye,
                                                flatRenderState: flatRenderState,
                                                zoomDrop: settings.distanceZoomDrop,
                                                coarsest: zooms.lowerBound)
        // Below the roads' zoom nothing is loaded ahead.
        let wanted = draws ? ModelTileRenderSubsystem.wantedTiles(visibleContent: frameContext.visibleContent,
                                                                  cameraZoom: frameContext.planningZoom,
                                                                  distance: distance,
                                                                  last: lastWanted,
                                                                  zooms: zooms) : []
        lastWanted = wanted
        var tiles: [Tile] = []
        var seenTiles = Set<Tile>()
        for wantedTile in wanted where seenTiles.insert(wantedTile.tile).inserted {
            tiles.append(wantedTile.tile)
        }
        let (ready, pending) = store.contents(for: tiles)
        frameContext.services.diagnostics.setCounter(.pendingRoadTiles, value: pending.count)

        var meshesByTile: [Tile: RoadTileMesh] = [:]
        for mesh in ready {
            meshesByTile[mesh.tile] = mesh
        }
        let readyTiles = Set(meshesByTile.keys)
        let pendingTiles = Set(pending)
        let plan = ModelTilePlanner.plan(wanted: wanted,
                                         state: { tile in
                                             if readyTiles.contains(tile) { return .ready }
                                             return pendingTiles.contains(tile) ? .pending : .absent
                                         },
                                         holdIfLoaded: { tile in
                                             guard let mesh = store.heldContents(of: tile) else { return false }
                                             meshesByTile[tile] = mesh
                                             return true
                                         },
                                         shown: shownTiles,
                                         zooms: zooms)
        // A tile is named once in each copy of the world.
        var drawnTiles: [VisibleTile] = []
        var seenDrawn = Set<VisibleTile>()
        for tile in plan.drawn where draws && meshesByTile[tile.tile] != nil && seenDrawn.insert(tile).inserted {
            drawnTiles.append(tile)
        }
        shownTiles = seenDrawn
        guard drawnTiles.isEmpty == false else { return }
        // What the flat roads are left out in: a drawn tile, or the cells its pieces cover.
        frameContext.state[RoadTileFrameState.self].drawnTiles = drawnTiles.flatMap { drawn in
            (meshesByTile[drawn.tile].map { RoadTileHiding.coveredSquares(of: $0.tile, cells: $0.cells) } ?? [])
                .map { VisibleTile(tile: $0, worldWrap: drawn.worldWrap) }
        }

        let frustum = Frustum(pv: frameContext.cameraMatrices.projectionView)
        // The casters are culled by the light's camera, as the models' are.
        let shadowFrustum = frameContext.shadowFrameState.map { Frustum(pv: $0.casterCullingProjectionView) }
        var state = frameContext.state[SceneModelFrameState.self]
        var drawnMeshes: [RoadTileMesh] = []
        for drawnTile in drawnTiles {
            guard let mesh = meshesByTile[drawnTile.tile] else { continue }
            drawnMeshes.append(mesh)
            for piece in mesh.pieces {
                let placement = Self.placement(of: mesh.tile,
                                               worldWrap: drawnTile.worldWrap,
                                               flatRenderState: flatRenderState,
                                               baseHeight: piece.baseHeight)
                let item = RoadTileDrawItem(piece: piece, modelMatrix: placement.modelMatrix)
                // The tile's square and the sixth of it the grid runs past
                // every edge, from its lowest height to its highest.
                let reach = placement.size / 6
                let low = min(piece.baseHeight, 0) * placement.unitsPerMetre
                let high = max(piece.topHeight, 0) * placement.unitsPerMetre
                let boxMinimum = SIMD4<Float>(placement.origin.x - reach, placement.origin.y - reach, low, 1)
                let boxMaximum = SIMD4<Float>(placement.origin.x + placement.size + reach,
                                              placement.origin.y + placement.size + reach,
                                              high,
                                              1)
                if piece.shadow != nil, shadowFrustum?.isBoxVisible(min: boxMinimum, max: boxMaximum) == true {
                    casterItems.append(item)
                    state.staticShadowCasters.insert(StaticModelCasterKey(tile: ObjectIdentifier(mesh),
                                                                          worldWrap: drawnTile.worldWrap))
                }
                if frustum.isBoxVisible(min: boxMinimum, max: boxMaximum) {
                    drawItems.append(item)
                }
            }
        }
        // Drawn, in view or not: the buildings they stand in for go, and
        // cast nothing, the tile's shadow mesh casting in their place.
        let standIns = standInIDs(of: drawnMeshes)
        if standIns.isEmpty == false {
            state.drawnModelIDs.formUnion(standIns)
            state.hiddenDrawnModelIDs.formUnion(standIns)
        }
        state.hasDrawnModels = state.hasDrawnModels || drawItems.isEmpty == false
        state.hasShadowCasters = state.hasShadowCasters || casterItems.isEmpty == false
        frameContext.state[SceneModelFrameState.self] = state
    }

    /// The ids of the objects of `meshes` that stand in for buildings,
    /// joined once and kept while the same tiles draw.
    private func standInIDs(of meshes: [RoadTileMesh]) -> Set<String> {
        let identities = Set(meshes.lazy.filter { $0.standInIDs.isEmpty == false }.map(ObjectIdentifier.init))
        if identities != drawnStandIns.meshes {
            drawnStandIns = (identities, meshes.reduce(into: []) { $0.formUnion($1.standInIDs) })
        }
        return drawnStandIns.ids
    }

    /// Where a road tile stands in the frame's flat world: the matrix that
    /// takes a place in steps of the tile's grid, x east and y north, and a
    /// height in centimetres over `baseHeight` metres into it, with the
    /// tile's south-west corner, its side and the world units of a metre at
    /// the tile's middle latitude.
    static func placement(of tile: Tile,
                          worldWrap: Int8,
                          flatRenderState: FlatRenderState,
                          baseHeight: Float) -> (modelMatrix: matrix_float4x4, origin: SIMD2<Float>, size: Float, unitsPerMetre: Float) {
        let originAndSize = ImmersiveMapProjection.flatTileOriginAndSize(x: tile.x,
                                                                         y: tile.y,
                                                                         z: tile.z,
                                                                         worldWrap: worldWrap,
                                                                         flatRenderPan: flatRenderState.pan,
                                                                         renderMapSize: flatRenderState.renderMapSize)
        let latitude = ImmersiveMapProjection.latitude(
            fromNormalizedWorldY: (Double(tile.y) + 0.5) / Double(1 << tile.z))
        let unitsPerMetre = Float(ImmersiveMapProjection.worldUnitsPerMeter(latitudeRadians: latitude,
                                                                            renderMapSize: flatRenderState.renderMapSize))
        let size = originAndSize.z
        let step = size / RoadTile.gridTile
        let modelMatrix = matrix_float4x4(columns: (
            SIMD4(step, 0, 0, 0),
            SIMD4(0, step, 0, 0),
            SIMD4(0, 0, unitsPerMetre / 100, 0),
            SIMD4(originAndSize.x - RoadTile.gridOrigin * step,
                  originAndSize.y - RoadTile.gridOrigin * step,
                  baseHeight * unitsPerMetre,
                  1)
        ))
        return (modelMatrix, SIMD2(originAndSize.x, originAndSize.y), size, unitsPerMetre)
    }

    func contributePassAvailability(settings _: ImmersiveMapSettings,
                                    builder: inout RenderPassAvailabilityBuilder) {
        builder.sceneModelsEnabled = builder.sceneModelsEnabled || drawItems.isEmpty == false
    }

    func encode(layer: RenderLayer, encoder: MTLRenderCommandEncoder, frameContext: FrameContext) {
        switch layer {
        case .sceneModels:
            guard drawItems.isEmpty == false else { return }
            let shadowBinding = ShadowReceiverBinding.resolve(frameContext: frameContext,
                                                              shadowMapTexture: shadowMapTextureProvider(),
                                                              fallbackTexture: shadowFallbackTexture)
            GroundFogUniform.bind(GroundFogUniform.resolveForBuildings(frameContext: frameContext), encoder: encoder)
            // The colours are the frame's settings', and the hour the
            // models': the app's darkness, or the style's.
            let settings = frameContext.services.settings
            let modelLighting = settings.scene.modelLighting
            let lighting = ModelTileLightingUniform(settings: modelLighting,
                                                    darkness: darknessSource.appDarkness ?? modelLighting.darkness,
                                                    zoom: frameContext.planningZoom)
            let wall = lighting.vectors[0]
            RoadTileDrawer.draw(renderEncoder: encoder,
                                cameraUniform: frameContext.cameraUniform,
                                shadowBinding: shadowBinding,
                                items: drawItems,
                                style: RoadTileStyleUniform(roads: settings.roadArchive,
                                                            light: SIMD3(wall.x, wall.y, wall.z)),
                                pipeline: pipeline,
                                surfaceMaskState: surfaceMaskState,
                                depthDisabledState: depthDisabledState)
        case .shadowCasters, .farShadowCasters:
            guard let slot = ShadowCascadeSlot(casterLayer: layer),
                  let lightProjectionView = frameContext.shadowFrameState?.lightProjectionView(for: slot),
                  casterItems.isEmpty == false else { return }
            RoadTileDrawer.drawShadowCasters(renderEncoder: encoder,
                                             lightProjectionView: lightProjectionView,
                                             items: casterItems,
                                             pipeline: pipeline,
                                             extrudedDepthState: extrudedDepthState)
        default:
            return
        }
    }

    func handleMemoryWarning() {
        store?.handleMemoryWarning()
    }
}
