// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import ModelTileFormat
import simd

/// Draws the models the building tiles carry (`BuildingTile.models`): each
/// frame it takes the building tiles the frame draws and draws the models
/// of each in the scene models' layer, over the ground and in the quarters
/// its buildings draw in. The models have no store, no request and no
/// planner of their own: which tiles a frame wants, what stands in for one
/// on its way and when a coarse tile gives way to finer ones is the
/// buildings' answer (`BuildingCoveragePlanner`), and a tile's models come,
/// stand and go with its buildings.
///
/// Ordinary models share a mesh in tile space. Generated ones draw in
/// groups of instances of the same form. Both take the matrix of the
/// buildings and lie on the same flat ground. A tile at the view's
/// edge draws only the cells of its grid the camera may see
/// (`ModelTileCells`), and one standing in for finer tiles the cells of the
/// quarters still its own, a draw for every run of them. Past the distance
/// that wants models coarser than any there are none is drawn and the
/// buildings stand (`zoomsPastCoarsestDrawn`). A map with the models off
/// (`ModelArchiveSettings.hasSource`) draws none: every building stands as
/// its box.
///
/// The ids of the models of a drawn tile go into the frame
/// (`SceneModelFrameState.drawnModelIDs`), and the buildings' drawer leaves
/// out the buildings that name them, in the same frame, in its own tile and
/// in the one beside it. A building whose model is not drawn stands.
///
/// The models the app has hidden (`ImmersiveMapModelTilesController`,
/// `ModelTileCuts`) are left out of the picture: the tile draws what is left
/// of it, and its buildings stay left out for all of its models, the hidden
/// ones too, in the picture and in the shadows, since the app stands a model
/// of its own there.
///
/// Runs after the scene models' subsystem, which starts the frame's scene
/// model state over, and after the buildings', whose placements it draws by
/// and whose height the models coming in over them take. The labels know
/// nothing of the models.
final class ModelTileRenderSubsystem: RenderSubsystem, RenderPassAvailabilityProvider {
    let name: String = "ModelTiles"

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
    /// The tiles the last frame drew: one of them is not given up at the
    /// edge of the distance the models draw to
    /// (`PyramidCoverage.isPastCoarsest`).
    private var shownTiles: Set<VisibleTile> = []
    /// The models' ids of the meshes last drawn (`modelIDs(of:)`).
    private var drawnModelIDs: (meshes: Set<ObjectIdentifier>, deferred: Set<ObjectIdentifier>, ids: Set<String>) = ([], [], [])

    init(darknessSource: ModelTileDarknessSource,
         hiddenModelsSource: HiddenModelTileModelsSource = EmptyHiddenModelTileModelsSource(),
         pipeline: ModelTilePipeline,
         extrudedDepthState: MTLDepthStencilState,
         surfaceMaskState: MTLDepthStencilState,
         depthDisabledState: MTLDepthStencilState,
         shadowMapTextureProvider: @escaping () -> MTLTexture?,
         shadowFallbackTexture: MTLTexture,
         riseSeconds: TimeInterval = 0) {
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
        let settings = frameContext.services.settings.modelArchive
        // The tiles are in the flat map's space and draw there alone, as
        // the map's buildings do. Below their zoom, and on a map with the
        // models off, they draw nothing and stand in for no building: the
        // buildings stay whole.
        let isRaised = settings.hasSource
            && frameContext.renderSurfaceMode == .flat
            && frameContext.planningZoom >= settings.minimumZoom
        let time = frameContext.time

        let distance = PyramidCoverage.Distance(eye: frameContext.cameraEye,
                                                flatRenderState: frameContext.resolvedPresentation.flatRenderState,
                                                zoomDrop: settings.distanceZoomDrop,
                                                coarsest: ModelTileContents.zooms.lowerBound)
        // The models draw over the ground their tile's buildings draw on,
        // in the quarters of it that do: the buildings' coverage is theirs
        // (`BuildingCoveragePlanner`). Past the distance that wants models
        // coarser than any there are, none is drawn, and the buildings
        // stand there as plain boxes.
        let buildingState = frameContext.state[BuildingFrameState.self]
        var drawn: [(placement: BuildingPlacement, mesh: ModelTileMesh)] = []
        var drawnTiles: [VisibleTile] = []
        if isRaised {
            for placement in buildingState.placements {
                let tile = placement.buildingTile
                guard tile.models != nil || tile.generated != nil,
                      !PyramidCoverage.isPastCoarsest(placement.placeIn,
                                                     by: Self.zoomsPastCoarsestDrawn,
                                                     cameraZoom: frameContext.planningZoom,
                                                     distance: distance,
                                                     wasShown: shownTiles.contains(placement.placeIn)) else { continue }
                drawnTiles.append(placement.placeIn)
                if let mesh = tile.models { drawn.append((placement, mesh)) }
                if let mesh = tile.generated { drawn.append((placement, mesh)) }
            }
        }
        let hidden = hiddenModelsSource.hiddenModelIDs
        let deferred = Self.deferredParts(drawn, frame: frameContext, hidden: hidden)
        if !deferred.isEmpty {
            // A tile containing only part owners costs no further work.
            // Mixed tiles keep the independent landmarks and their shadows.
            drawn.removeAll { item in
                deferred.contains(ObjectIdentifier(item.mesh)) && item.mesh.partLoad?.owners == item.mesh.modelIDs
            }
            let kept = Set(drawn.map { $0.placement.placeIn })
            drawnTiles.removeAll { !kept.contains($0) }
        }
        // A local street and the source models at the same address share
        // their rise and visibility. Count their tile only once.
        frameContext.services.diagnostics.setCounter(.modelTiles, value: drawnTiles.count)
        frameContext.services.diagnostics.setCounter(.pendingModelTiles, value: 0)
        shownTiles = Set(drawnTiles)
        let buildings = buildingState.standing
        rise.advance(keys: drawnTiles, time: time, seconds: riseSeconds, overlaps: Self.overlap, standingSince: { tile in
            buildings.lazy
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
        let drawnMeshes = drawn.map(\.mesh)
        state.drawnModelIDs = modelIDs(of: drawnMeshes, deferred: deferred)
        state.hiddenDrawnModelIDs = hidden.isEmpty ? [] : hidden.intersection(state.drawnModelIDs)
        cuts.update(hidden: hidden, drawn: drawnMeshes, deferred: deferred)
        for (buildingPlacement, mesh) in drawn {
            let drawnTile = buildingPlacement.placeIn
            // Without the models the app has hidden, and not at all when
            // those are all it holds.
            let cut = cuts.cut(of: mesh)
            if let cut, cut.runs.isEmpty { continue }
            // Of a tile standing in for finer ones, the quarters the
            // buildings draw in.
            let quarters = ModelTileCells.runs(of: mesh.cells, quarters: buildingPlacement.quarters)
            if quarters?.isEmpty == true { continue }

            let worldWrap = drawnTile.worldWrap
            let placement = Self.placement(of: mesh.tile, worldWrap: worldWrap, flatRenderState: flatRenderState)
            // Coming up out of the ground whole (`drawItem`).
            let heightScale = rise.heightScale(of: drawnTile, time: time)
            var item = Self.drawItem(mesh: mesh, placement: placement, heightScale: heightScale, runs: cut?.runs)
            if let quarters {
                item.runs = item.runs.map { ModelTileCells.intersection(of: $0, and: quarters) } ?? quarters
                if item.runs?.isEmpty == true { continue }
            }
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
                let runs: [ModelTileRun]
                let hidden = cuts.excludedIDs(in: mesh)
                if let quarters {
                    // While the finer tiles arrive, only the owners still
                    // colour-drawn by this tile cast by its shadow data.
                    let active = shadow.models.filter { model in
                        guard let first = model.bounds?.firstIndex else { return true }
                        return quarters.contains { $0.indices.contains(first) }
                    }
                    runs = ModelTileCut.runs(of: active, without: hidden)
                } else {
                    runs = cut == nil ? shadow.runs : ModelTileCut.runs(of: shadow.models, without: hidden)
                }
                if runs.isEmpty == false {
                    casterItems.append(ModelTileCasterItem(shadow: shadow,
                                                           modelMatrix: item.modelMatrix,
                                                           tileMatrix: item.tileMatrix,
                                                           runs: runs,
                                                           origin: SIMD2<Float>(placement.origin.x, placement.origin.y),
                                                           scale: placement.scale))
                    state.staticShadowCasters.insert(StaticModelCasterKey(tile: ObjectIdentifier(mesh),
                                                                          worldWrap: worldWrap,
                                                                          cut: cut?.revision ?? 0,
                                                                          quarters: buildingPlacement.quarters))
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

    /// Reserve whole groups before they can hide any building. Clipping
    /// and the app's cuts can only lower the admitted cost. Work is per
    /// tile here, with no walk over windows or houses during a camera move.
    private static func deferredParts(_ drawn: [(placement: BuildingPlacement, mesh: ModelTileMesh)],
                                      frame: FrameContext, hidden: Set<String>) -> Set<ObjectIdentifier> {
        // The frame's settings: a change applies to the open map.
        let limits = frame.services.settings.buildingTiles.partLimits
        var triangles = limits.frameTriangles
        var placements = limits.framePlacements
        var calls = limits.frameDrawCalls
        var deferred = Set<ObjectIdentifier>()
        var candidates: [(index: Int, visible: Bool, range: Float)] = []
        let zoom = frame.planningZoom
        for (index, item) in drawn.enumerated() {
            guard item.mesh.partLoad != nil else { continue }
            let tile = item.mesh.tile
            // A finer child may cover a pending parent when pulling back.
            // Its instances must not survive at the coarser camera zoom.
            guard tile.z > BuildingTile.deepestLayeredZoom, zoom >= Double(tile.z) else {
                deferred.insert(ObjectIdentifier(item.mesh))
                continue
            }
            let p = placement(of: tile, worldWrap: item.placement.placeIn.worldWrap,
                              flatRenderState: frame.flatRenderState)
            // Neighbouring tiles are also loaded for overhangs. Rank
            // them behind the visible tiles even at a grazing pitch.
            let minimum = p.origin + item.mesh.boundsMinimum * p.scale
            let maximum = p.origin + item.mesh.boundsMaximum * p.scale
            let visible = TileQuarters.boxMayShow(projectionView: frame.cameraMatrices.projectionView,
                                                  minimum: minimum, maximum: maximum)
            let center = (minimum + maximum) * 0.5
            candidates.append((index, visible, simd_length_squared(center - frame.cameraEye)))
        }
        candidates.sort { a, b in
            if a.visible != b.visible { return a.visible }
            if a.range != b.range { return a.range < b.range }
            let lhs = drawn[a.index].placement.placeIn, rhs = drawn[b.index].placement.placeIn
            return (lhs.z, lhs.x, lhs.y, lhs.worldWrap) < (rhs.z, rhs.x, rhs.y, rhs.worldWrap)
        }
        for candidate in candidates {
            let mesh = drawn[candidate.index].mesh
            guard let cost = mesh.partLoad else { continue }
            let needed = cost.drawCalls(hiding: hidden)
            guard cost.triangles <= triangles, cost.placements <= placements, needed <= calls else {
                deferred.insert(ObjectIdentifier(mesh))
                continue
            }
            triangles -= cost.triangles
            placements -= cost.placements
            calls -= needed
        }
        return deferred
    }

    /// Only owners admitted this frame suppress their ordinary extrusion.
    private func modelIDs(of meshes: [ModelTileMesh], deferred: Set<ObjectIdentifier>) -> Set<String> {
        let identities = Set(meshes.map(ObjectIdentifier.init))
        if identities != drawnModelIDs.meshes || deferred != drawnModelIDs.deferred {
            var ids = Set<String>()
            for mesh in meshes {
                if deferred.contains(ObjectIdentifier(mesh)), let parts = mesh.partLoad {
                    ids.formUnion(mesh.modelIDs.subtracting(parts.owners))
                } else {
                    ids.formUnion(mesh.modelIDs)
                }
            }
            drawnModelIDs = (identities, deferred, ids)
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
        let tileMatrix = Matrix.translationMatrix(x: 0, y: 0, z: -depth) * placement.modelMatrix
        return ModelTileDrawItem(mesh: mesh,
                                 modelMatrix: tileMatrix * mesh.positionMatrix,
                                 tileMatrix: tileMatrix,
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
}
