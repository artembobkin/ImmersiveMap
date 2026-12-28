// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import ModelTileFormat
import simd

/// Draws the models of the model tiles (`ImmersiveMapSettings.modelArchive`):
/// each frame it names the model tiles in and around the view, takes the
/// ones the store has on the GPU, and draws each in the scene models' layer.
/// The models cast no shadow of their own: the buildings they stand in for
/// cast it, as plain boxes. A tile's models are one mesh in the tile's
/// space, so a tile whole in the view is one draw, under the matrix the
/// map's own buildings of that tile take, and the models lie on the flat
/// map as the buildings do. A tile of version 7 of the format at the view's
/// edge draws only the cells of its grid the camera may see
/// (`ModelTileCells`), a draw for every run of them.
/// Like the buildings, they draw on the flat map only.
///
/// Which tiles those are is the map's own answer: the rings the map draws
/// its ground by give each piece of ground its zoom, and the models there
/// come from the model tile of that zoom, or of a coarser one far from the
/// eye (`PyramidCoverage`), as the buildings do, and past the distance that
/// wants models coarser than any there are none is drawn and the buildings
/// stand (`zoomsPastCoarsestDrawn`). So the models far from the camera are the light ones of the
/// coarse tiles, and the models need no second notion of visibility. The
/// tiles next to those are wanted too: a model reaches over its tile's edge,
/// and its shadow further still. Which tiles draw while some are on their way
/// is `ModelTilePlanner`'s answer.
///
/// The ids of the models of a drawn tile go into the frame
/// (`SceneModelFrameState.drawnModelIDs`), and the buildings' drawer leaves
/// out the buildings that name them, in the same frame. The models of a tile
/// not yet loaded are not there, and their buildings stand.
///
/// The models the app has hidden (`ImmersiveMapModelTilesController`,
/// `ModelTileCuts`) are left out of the picture: the tile draws what is left
/// of it, and its buildings stay left out for all of its models, the hidden
/// ones too, in the picture and in the shadows, since the app stands a model
/// of its own there.
///
/// Runs after the scene models' subsystem, which starts the frame's scene
/// model state over, and after the buildings', whose height the models
/// coming in over them take. The labels know nothing of the models.
final class ModelTileRenderSubsystem: RenderSubsystem, RenderPassAvailabilityProvider {
    let name: String = "ModelTiles"

    /// The archive's store, asked for every frame: another archive set on
    /// the open map is another store (`RenderPersistentContext`).
    private let storeProvider: () -> ModelTileStore?
    private var store: ModelTileStore? { storeProvider() }
    /// The app's darkness over the style's, read each frame.
    private let darknessSource: ModelTileDarknessSource
    /// The ids of the models the app has hidden, read each frame.
    private let hiddenModelsSource: HiddenModelTileModelsSource
    private var cuts = ModelTileCuts()
    private let pipeline: ModelTilePipeline
    private let extrudedDepthState: MTLDepthStencilState
    private let surfaceMaskState: MTLDepthStencilState
    private let depthDisabledState: MTLDepthStencilState
    private let shadowMapTextureProvider: () -> MTLTexture?
    private let shadowFallbackTexture: MTLTexture
    private var drawItems: [ModelTileDrawItem] = []
    /// The standing tiles whose models cast shadows of their own, inside
    /// the light's windows.
    private var casterItems: [ModelTileCasterItem] = []
    /// How many zooms past the coarsest model tiles the distance may want
    /// before the models give way to the buildings' boxes
    /// (`PyramidCoverage.isPastCoarsest`): the coarsest models still draw
    /// where they are up to twice too fine for the screen, and not past it.
    static let zoomsPastCoarsestDrawn: Double = 1
    /// The models draw from `ModelArchiveSettings.minimumZoom`, each tile
    /// coming up out of the ground (`ExtrusionRise`) over `riseSeconds`
    /// from the frame it is first drawn in: when the camera reaches the
    /// zoom, and when the tile loads later. A tile taking over the ground
    /// of standing models, another zoom's, or of standing buildings keeps
    /// their height.
    private var riseSeconds: TimeInterval
    private var rise = ExtrusionRise<VisibleTile>()
    /// The tiles the last frame drew, which stay on screen while the
    /// tiles in their place load (`ModelTilePlanner.plan`).
    private var shownTiles: Set<VisibleTile> = []
    /// The tiles the last frame wanted (`wantedTiles`).
    private var lastWanted: [VisibleTile] = []
    /// The models' ids of the meshes last drawn (`modelIDs(of:)`).
    private var drawnModelIDs: (meshes: Set<ObjectIdentifier>, ids: Set<String>) = ([], [])

    /// `store` is nil for a map without a source of models: the subsystem then
    /// does nothing.
    init(store: @escaping @autoclosure () -> ModelTileStore?,
         darknessSource: ModelTileDarknessSource,
         hiddenModelsSource: HiddenModelTileModelsSource = EmptyHiddenModelTileModelsSource(),
         pipeline: ModelTilePipeline,
         extrudedDepthState: MTLDepthStencilState,
         surfaceMaskState: MTLDepthStencilState,
         depthDisabledState: MTLDepthStencilState,
         shadowMapTextureProvider: @escaping () -> MTLTexture?,
         shadowFallbackTexture: MTLTexture,
         riseSeconds: TimeInterval = 0) {
        self.storeProvider = store
        self.darknessSource = darknessSource
        self.hiddenModelsSource = hiddenModelsSource
        self.riseSeconds = riseSeconds
        self.pipeline = pipeline
        self.extrudedDepthState = extrudedDepthState
        self.surfaceMaskState = surfaceMaskState
        self.depthDisabledState = depthDisabledState
        self.shadowMapTextureProvider = shadowMapTextureProvider
        self.shadowFallbackTexture = shadowFallbackTexture
    }

    func update(frameContext: FrameContext) {
        // The frame's settings: a change applies to the open map.
        riseSeconds = frameContext.services.settings.scene.extrusion.riseSeconds
        drawItems.removeAll(keepingCapacity: true)
        casterItems.removeAll(keepingCapacity: true)
        guard let store else { return }
        let settings = frameContext.services.settings.modelArchive
        let isRaised = frameContext.renderSurfaceMode == .flat && frameContext.planningZoom >= settings.minimumZoom
        let time = frameContext.time

        // Below the models' zoom nothing is loaded ahead.
        let distance = PyramidCoverage.Distance(eye: frameContext.cameraEye,
                                                flatRenderState: frameContext.resolvedPresentation.flatRenderState,
                                                zoomDrop: settings.distanceZoomDrop,
                                                coarsest: ModelTileContents.zooms.lowerBound)
        // Past the distance that wants models coarser than any there are,
        // none is drawn, and the buildings stand there as plain boxes.
        let wasWanted = Set(lastWanted)
        let wanted = isRaised ? Self.wantedTiles(visibleContent: frameContext.visibleContent,
                                                 cameraZoom: frameContext.planningZoom,
                                                 distance: distance,
                                                 last: lastWanted).filter { tile in
            PyramidCoverage.isPastCoarsest(tile,
                                           by: Self.zoomsPastCoarsestDrawn,
                                           cameraZoom: frameContext.planningZoom,
                                           distance: distance,
                                           wasShown: wasWanted.contains(tile)) == false
        } : []
        lastWanted = wanted
        var tiles: [Tile] = []
        var seenTiles = Set<Tile>()
        for wantedTile in wanted where seenTiles.insert(wantedTile.tile).inserted {
            tiles.append(wantedTile.tile)
        }
        let (ready, pending) = store.contents(for: tiles)
        // Counted apart from the scene models' own meshes: a capture
        // waits for both, and an app tells the city's tiles from its own
        // models.
        frameContext.services.diagnostics.setCounter(.modelTiles, value: tiles.count)
        frameContext.services.diagnostics.setCounter(.pendingModelTiles, value: pending.count)

        var meshesByTile: [Tile: ModelTileMesh] = [:]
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
                                         shown: shownTiles)
        // The tiles are in the flat map's space and draw there alone, as
        // the map's buildings do. Below their zoom they draw nothing and
        // stand in for no building: the buildings, if they draw there,
        // stay whole.
        let drawnTiles = isRaised ? plan.drawn : []
        shownTiles = Set(drawnTiles)
        // A model coming in over standing buildings replaces them at their
        // height, at once.
        let buildings = frameContext.state[BuildingFrameState.self].standing
        rise.advance(keys: drawnTiles, time: time, seconds: riseSeconds, overlaps: Self.overlap, standingSince: { tile in
            // Not a tile coming into view: the source has had something
            // here since a refresh.
            if store.isNewlyFilled(tile.tile) { return -.infinity }
            return buildings.lazy
                .filter { $0.square.worldWrap == tile.worldWrap && $0.square.tile.sharesGround(with: tile.tile) }
                .map(\.since).min()
        })
        frameContext.state[ExtrusionRiseFrameState.self].isRising = frameContext.state[ExtrusionRiseFrameState.self].isRising || rise.isAnimating
        guard drawnTiles.isEmpty == false else { return }

        let flatRenderState = frameContext.resolvedPresentation.flatRenderState
        let frustum = Frustum(pv: frameContext.cameraMatrices.projectionView)
        // The casters are culled by the light's camera, as the scene
        // models' are.
        let shadowFrustum = frameContext.shadowFrameState.map { Frustum(pv: $0.casterCullingProjectionView) }
        var state = frameContext.state[SceneModelFrameState.self]
        // Drawn, in view or not: their buildings go.
        let drawnMeshes = drawnTiles.compactMap { meshesByTile[$0.tile] }
        state.drawnModelIDs = modelIDs(of: drawnMeshes)
        let hidden = hiddenModelsSource.hiddenModelIDs
        state.hiddenDrawnModelIDs = hidden.isEmpty ? [] : hidden.intersection(state.drawnModelIDs)
        cuts.update(hidden: hidden, drawn: drawnMeshes)
        for drawnTile in drawnTiles {
            guard let mesh = meshesByTile[drawnTile.tile] else { continue }
            // Without the models the app has hidden, and not at all when
            // those are all it holds.
            let cut = cuts.cut(of: mesh)
            if let cut, cut.runs.isEmpty { continue }

            let worldWrap = drawnTile.worldWrap
            let placement = Self.placement(of: mesh.tile, worldWrap: worldWrap, flatRenderState: flatRenderState)
            // Coming up out of the ground whole (`drawItem`).
            let heightScale = rise.heightScale(of: drawnTile, time: time)
            var item = Self.drawItem(mesh: mesh, placement: placement, heightScale: heightScale, runs: cut?.runs)
            let center = placement.origin + (mesh.boundsMinimum + mesh.boundsMaximum) * 0.5 * placement.scale
                - SIMD3<Float>(0, 0, Self.loweredDepth(mesh: mesh, placement: placement, heightScale: heightScale))
            let radius = simd_length(mesh.boundsMaximum - mesh.boundsMinimum) * 0.5 * placement.scale
            guard radius > 0 else { continue }

            // A model casts no shadow of its own: the buildings it stands
            // in for cast it, as plain boxes
            // (`BuildingExtrusionRenderSubsystem`). A model's every triangle
            // drawn again into each window of the shadow map cost more than
            // the frame it was drawn in, each time the map was drawn. A
            // model that stands in for no building has no box, and casts
            // by the shadow mesh its tile carries for it, once the tile
            // stands. The tile never moves, so the map is drawn again only
            // when the tiles that cast or what the app hides of them change.
            if heightScale >= 1, let shadow = mesh.shadow,
               shadowFrustum?.isSphereVisible(center: center, radius: radius) == true {
                let runs = cut == nil ? shadow.runs : ModelTileCut.runs(of: shadow.models, without: hidden)
                if runs.isEmpty == false {
                    casterItems.append(ModelTileCasterItem(shadow: shadow,
                                                           modelMatrix: item.modelMatrix,
                                                           runs: runs,
                                                           origin: SIMD2<Float>(placement.origin.x, placement.origin.y),
                                                           scale: placement.scale))
                    state.staticShadowCasters.insert(StaticModelCasterKey(tile: ObjectIdentifier(mesh),
                                                                          worldWrap: worldWrap,
                                                                          cut: cut?.revision ?? 0))
                }
            }
            guard frustum.isSphereVisible(center: center, radius: radius) else { continue }
            // Of a tile at the view's edge, the cells the camera may see.
            // The depth is not tested, as for the buildings' quarters: a
            // model is drawn nearer than it stands (`depthBias`). A tile
            // coming up out of the ground stands lowered, so its cells are
            // tested from there up to where they will stand.
            let lowered = SIMD3<Float>(0, 0, Self.loweredDepth(mesh: mesh, placement: placement, heightScale: heightScale))
            let projectionView = frameContext.cameraMatrices.projectionView
            if let visible = ModelTileCells.visibleRuns(of: mesh.cells, isVisible: { cell in
                TileQuarters.boxMayShow(projectionView: projectionView,
                                        minimum: placement.origin + cell.minimum * placement.scale - lowered,
                                        maximum: placement.origin + cell.maximum * placement.scale)
            }) {
                item.runs = item.runs.map { ModelTileCells.intersection(of: $0, and: visible) } ?? visible
                if item.runs?.isEmpty == true { continue }
            }
            drawItems.append(item)
        }
        state.hasDrawnModels = state.hasDrawnModels || drawItems.isEmpty == false
        state.hasShadowCasters = state.hasShadowCasters || casterItems.isEmpty == false
        frameContext.state[SceneModelFrameState.self] = state
    }

    /// The ids of every model in `meshes`, joined once and kept while the
    /// same tiles draw.
    private func modelIDs(of meshes: [ModelTileMesh]) -> Set<String> {
        let identities = Set(meshes.map(ObjectIdentifier.init))
        if identities != drawnModelIDs.meshes {
            drawnModelIDs = (identities, meshes.reduce(into: []) { $0.formUnion($1.modelIDs) })
        }
        return drawnModelIDs.ids
    }

    /// A tile placed for the frame, lowered while it comes up out of the
    /// ground whole: by what is left of its tallest model's height, so its
    /// models keep their shape and the tallest tops come out first.
    private static func drawItem(mesh: ModelTileMesh,
                                 placement: (origin: SIMD3<Float>, scale: Float, modelMatrix: matrix_float4x4),
                                 heightScale: Float,
                                 runs: [ModelTileRun]?) -> ModelTileDrawItem {
        let depth = loweredDepth(mesh: mesh, placement: placement, heightScale: heightScale)
        return ModelTileDrawItem(mesh: mesh,
                                 modelMatrix: Matrix.translationMatrix(x: 0, y: 0, z: -depth) * placement.modelMatrix
                                     * mesh.positionMatrix,
                                 isRising: heightScale < 1,
                                 runs: runs)
    }

    /// How far a tile risen to `heightScale` stands lowered into the ground.
    private static func loweredDepth(mesh: ModelTileMesh,
                                     placement: (origin: SIMD3<Float>, scale: Float, modelMatrix: matrix_float4x4),
                                     heightScale: Float) -> Float {
        (1 - heightScale) * max(Float(mesh.boundsMaximum.z), 0) * placement.scale
    }

    /// Whether two drawn tiles share ground: one of them holds the other,
    /// in the same copy of the world. A tile takes the height of the tiles
    /// of another zoom it comes in over.
    private static func overlap(_ lhs: VisibleTile, _ rhs: VisibleTile) -> Bool {
        lhs.worldWrap == rhs.worldWrap && lhs.tile.sharesGround(with: rhs.tile)
    }

    /// Where a model tile stands in the frame's flat world: the tile's
    /// south-west corner, the world units a unit of tile space takes, and
    /// the matrix of the two. The same placement the map's own buildings of
    /// the tile take (`BuildingExtrusionDrawer`).
    static func placement(of tile: Tile,
                          worldWrap: Int8,
                          flatRenderState: FlatRenderState) -> (origin: SIMD3<Float>, scale: Float, modelMatrix: matrix_float4x4) {
        let originAndSize = ImmersiveMapProjection.flatTileOriginAndSize(x: tile.x,
                                                                         y: tile.y,
                                                                         z: tile.z,
                                                                         worldWrap: worldWrap,
                                                                         flatRenderPan: flatRenderState.pan,
                                                                         renderMapSize: flatRenderState.renderMapSize)
        let scale = originAndSize.z / ModelTileContents.tileExtent
        let modelMatrix = Matrix.translationMatrix(x: originAndSize.x, y: originAndSize.y, z: 0)
            * Matrix.scaleMatrix(sx: scale, sy: scale, sz: scale)
        return (SIMD3<Float>(originAndSize.x, originAndSize.y, 0), scale, modelMatrix)
    }

    /// The model tiles a frame wants: the ones over the ground in view, in
    /// the coverage's own order (finest first, which is nearest first), and
    /// after them the ones next to those. The neighbours end with the last
    /// ring that has model tiles, as the buildings do. `last` are the tiles
    /// the last frame wanted, and `zooms` the zooms the pyramid has tiles
    /// at.
    static func wantedTiles(visibleContent: VisibleContentState,
                            cameraZoom: Double,
                            distance: PyramidCoverage.Distance,
                            last: [VisibleTile],
                            zooms: ClosedRange<Int> = ModelTileContents.zooms) -> [VisibleTile] {
        let baseZoom = visibleContent.tileZoomLevel
        let squares = PyramidCoverage.squares(targets: visibleContent.visibleTiles,
                                              baseZoom: baseZoom,
                                              cameraZoom: cameraZoom,
                                              zooms: zooms,
                                              distance: distance,
                                              last: last)
        let center = visibleContent.center
        return squares + PyramidCoverage.neighbours(of: squares,
                                                    baseZoom: baseZoom,
                                                    center: (Int(center.tileX), Int(center.tileY)),
                                                    reach: visibleContent.flatRingBands.last { $0.zoom >= zooms.lowerBound }?.distance)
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
            // The bias is the frame's settings' at the camera's zoom
            // (`ModelArchiveSettings.depthBias`), read here so the debug
            // panel's drag applies live.
            let depthBias = frameContext.services.settings.modelArchive.depthBias(atZoom: frameContext.planningZoom)
            // So is the models' hour: the app's darkness, or the style's.
            let modelLighting = frameContext.services.settings.scene.modelLighting
            let latitude = ImmersiveMapProjection.latitude(
                fromNormalizedWorldY: frameContext.mapCameraState.centerWorldMercator.y)
            let lighting = ModelTileFrameLighting(
                scene: frameContext.services.settings.scene,
                darkness: darknessSource.appDarkness ?? modelLighting.darkness,
                zoom: frameContext.planningZoom,
                worldUnitsPerMeter: ImmersiveMapProjection.worldUnitsPerMeter(
                    latitudeRadians: latitude,
                    renderMapSize: frameContext.flatRenderState.renderMapSize))
            ModelTileDrawer.draw(renderEncoder: encoder,
                                 cameraUniform: frameContext.cameraUniform,
                                 shadowBinding: shadowBinding,
                                 items: drawItems,
                                 depthBias: depthBias,
                                 lighting: lighting,
                                 pipeline: pipeline,
                                 surfaceMaskState: surfaceMaskState,
                                 depthDisabledState: depthDisabledState)
        case .shadowCasters, .farShadowCasters:
            guard let slot = ShadowCascadeSlot(casterLayer: layer),
                  let lightProjectionView = frameContext.shadowFrameState?.lightProjectionView(for: slot),
                  casterItems.isEmpty == false else { return }
            var items = casterItems
            if let hole = frameContext.shadowMapReuse.casterHole(for: slot) {
                let hidden = hiddenModelsSource.hiddenModelIDs
                items = casterItems.compactMap { $0.outside(hole, hidden: hidden) }
            }
            ModelTileDrawer.drawShadowCasters(renderEncoder: encoder,
                                              lightProjectionView: lightProjectionView,
                                              items: items,
                                              pipeline: pipeline,
                                              extrudedDepthState: extrudedDepthState)
        case .groundShadeCasters:
            // The models from straight above into the ground shade's
            // heights, by the shadow meshes their tiles carry.
            guard let shade = frameContext.shadowFrameState?.groundShade,
                  casterItems.isEmpty == false else { return }
            ModelTileDrawer.drawShadowCasters(renderEncoder: encoder,
                                              lightProjectionView: shade.projectionView,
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
