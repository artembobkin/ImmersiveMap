// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import MetalKit
import QuartzCore

/// Long-lived renderer lifecycle context: gathers Metal resources, caches and renderer services
/// reused by the subsystem graph and frame pipeline across frames.
/// Immutable GPU resources (library, pipelines, atlases, static geometry) come
/// from the process-wide ``SharedRenderResources`` and are only referenced
/// here; everything mutable is created per renderer.
final class RenderPersistentContext {
    // MARK: - Metal Core

    let metalContext: RenderMetalContext

    /// The immutable GPU resources of the process, each feature's set
    /// under its own type (`SharedRenderResources.get`). Everything else
    /// here is made per renderer.
    let shared: SharedRenderResources

    // MARK: - Scene Resources

    let globeCapRenderer: GlobeCapRenderer
    /// The caps' rim colour, baked per view from its own placements.
    let starfieldRenderer: StarfieldRenderer
    /// The horizon layer's drawer; its pipeline is shared.
    let horizonRenderer: HorizonRenderer
    let flatTileOriginCalculator: FlatTileOriginCalculator

    // MARK: - Tile and Label Resources

    let tileRenderStore: TileRenderStore
    let baseLabelCache: BaseLabelCache
    let roadLabelCache: RoadLabelCache

    // MARK: - Scene Model Resources

    let sceneModelSource: SceneModelRenderSource
    let sceneModelMeshStore: SceneModelMeshStore
    /// The models of the model tiles, nil for a map without a source of
    /// them.
    private(set) var modelTileStore: ModelTileStore?
    /// What the store reads its tiles from, told of a refresh.
    private var modelTileSource: VersionedTileSource?
    /// The roads of the road tiles, nil for a map without a source of them
    /// or with the roads off.
    private(set) var roadTileStore: RoadTileStore?
    /// What the store reads its tiles from, told of a refresh.
    private var roadTileSource: VersionedTileSource?
    /// The tiles the app gave the map, read by the stores' loads.
    private let localTiles: LocalTileSources
    /// Where the frame reads the darkness the app set for them from.
    let modelTileDarknessSource: ModelTileDarknessSource
    /// Where the frame reads the models the app has hidden from.
    let hiddenModelTileModelsSource: HiddenModelTileModelsSource
    /// The map's buildings from zoom 13 on, nil for a map without a source
    /// of them.
    private(set) var buildingTileStore: BuildingTileStore?
    /// The ground relief: the terrain the flattened ground rises by and
    /// the state the frames draw it by, nil while the relief is off
    /// (`TileSettings.GroundReliefSettings`).
    let groundRelief: GroundReliefFrameState?
    /// The trees of the woods and the parks: their model and their
    /// pipeline (`TreeRenderSubsystem`).
    let treeModelStore: TreeModelStore
    /// The layers of the app's data: where the frame reads them from, what
    /// they are on the GPU and their pipelines (`LayerRenderSubsystem`).
    let layerSource: LayerRenderSource
    let layerMeshStore: LayerMeshStore
    /// The tile grid: where the frame reads the app's side of it from, and
    /// its pipelines (`TileGridRenderSubsystem`).
    let tileGridSource: TileGridRenderSource

    // MARK: - Pin and Debug Resources

    let pinSource: PinRenderSource
    let annotationSource: AnnotationRenderSource
    let pinsRenderer: PinsRenderer
    let debugOverlayRenderer: DebugOverlayRenderer
    let tileTraceRecorder: TileTraceRecorder
    let baseLabelTraceRecorder: BaseLabelTraceRecorder
    let tileLoadingStatusReporter: TileLoadingStatusReporter?
    /// The settings the tile store was last made or reconfigured with.
    private var appliedSettings: ImmersiveMapSettings

    // MARK: - Initialization

    /// The model tiles asked for again, each drawn as it is until its new
    /// contents are on the GPU (`VersionedTileStore.refresh`). A map
    /// without a source of them has nothing to ask for.
    func refreshModelTiles(completion: @escaping @Sendable (VersionedTileRefreshOutcome) -> Void) {
        guard let modelTileStore else {
            completion(.current)
            return
        }
        modelTileSource?.refresh()
        modelTileStore.refresh(completion: completion)
    }

    /// The app gave other tiles, or took its own back, at these addresses:
    /// they are asked for again, alone. Answers as `refreshModelTiles`
    /// does, once those in view are drawn.
    func localTilesDidChange(models: [Tile],
                             buildings: [Tile],
                             completion: @escaping @Sendable (VersionedTileRefreshOutcome) -> Void) {
        let join = VersionedTileRefreshJoin(count: 2, completion: completion)
        if let modelTileStore, models.isEmpty == false {
            modelTileStore.refreshTiles(models, completion: join.finish)
        } else {
            join.finish(.current)
        }
        if let buildingTileStore, buildings.isEmpty == false {
            buildingTileStore.refreshTiles(buildings, completion: join.finish)
        } else {
            join.finish(.current)
        }
    }

    @MainActor
    init(layer: CAMetalLayer,
         pinSource: PinRenderSource,
         annotationSource: AnnotationRenderSource,
         sceneModelSource: SceneModelRenderSource,
         layerSource: LayerRenderSource,
         tileGridSource: TileGridRenderSource = EmptyTileGridRenderSource(),
         modelTileDarknessSource: ModelTileDarknessSource = EmptyModelTileDarknessSource(),
         hiddenModelTileModelsSource: HiddenModelTileModelsSource = EmptyHiddenModelTileModelsSource(),
         localTiles: LocalTileSources = LocalTileSources(),
         styleRuntime: MapStyleRuntime,
         config: ImmersiveMapSettings,
         eventSink: RenderFrameEventSink,
         tileTraceRecorder: TileTraceRecorder,
         baseLabelTraceRecorder: BaseLabelTraceRecorder) throws {
        let shared = try SharedRenderResources.shared(sampleCount: config.postProcessing.multisampleCount)
        let metal = RendererSetup.buildMetal(layer: layer, sharedResources: shared)
        self.shared = shared
        self.metalContext = metal
        self.tileTraceRecorder = tileTraceRecorder
        self.baseLabelTraceRecorder = baseLabelTraceRecorder
        self.tileLoadingStatusReporter = config.debug.enableDebugPanel ? TileLoadingStatusReporter() : nil
        self.appliedSettings = config

        // The starfield renderer bakes the star-generation settings, so it
        // stays per renderer. Only its pipeline is shared.
        self.starfieldRenderer = StarfieldRenderer(metalDevice: metal.device,
                                                   pipeline: shared.get(StarfieldPipeline.self),
                                                   config: config.scene.starfield)

        self.horizonRenderer = HorizonRenderer(pipeline: shared.get(HorizonSharedResources.self).pipeline)

        self.flatTileOriginCalculator = FlatTileOriginCalculator(metalDevice: metal.device)
        // Grids and pipeline come from the shared set. The caps' colours
        // are the frame's.
        self.globeCapRenderer = GlobeCapRenderer(sharedResources: shared.get(GlobeCapRenderer.SharedResources.self),
                                                 maxLatitude: ImmersiveMapProjection.maxMercatorLatitude)
        let textAtlas = shared.get(TextAtlasLibrary.self).atlas(for: config.labels.glyphs)
        self.tileRenderStore = TileRenderStore(styleRuntime: styleRuntime,
                                               metalDevice: metal.device,
                                               textLayout: textAtlas.layout,
                                               glyphAtlas: textAtlas.glyphs,
                                               config: config,
                                               tileTraceRecorder: tileTraceRecorder,
                                               tileLoadingStatusReporter: tileLoadingStatusReporter)
        self.tileRenderStore.eventSink = eventSink
        self.baseLabelCache = BaseLabelCache(metalDevice: metal.device)
        // On the relief the labels' paths are cut where the roads' ribbons
        // were, so the names ride the relief with the roads.
        let parseOptions = TileParseOptions(settings: config)
        self.roadLabelCache = RoadLabelCache(metalDevice: metal.device,
                                             reliefSubdivisionStep: { parseOptions.reliefSubdivisionStep(tileZoom: $0) })

        self.sceneModelSource = sceneModelSource
        self.sceneModelMeshStore = SceneModelMeshStore(device: metal.device)
        self.sceneModelMeshStore.eventSink = eventSink
        self.modelTileDarknessSource = modelTileDarknessSource
        self.hiddenModelTileModelsSource = hiddenModelTileModelsSource
        self.localTiles = localTiles
        let models = ModelTileStore.make(settings: config, device: metal.device, localTiles: localTiles.models)
        self.modelTileStore = models?.store
        self.modelTileSource = models?.source
        self.modelTileStore?.eventSink = eventSink
        let roads = RoadTileStore.make(settings: config, device: metal.device)
        self.roadTileStore = roads?.store
        self.roadTileSource = roads?.source
        self.roadTileStore?.eventSink = eventSink
        self.buildingTileStore = BuildingTileStore.make(settings: config, device: metal.device, localTiles: localTiles.buildings)
        self.buildingTileStore?.eventSink = eventSink
        self.groundRelief = GroundReliefFrameState.make(settings: config,
                                                        hillshade: config.mapStyle.frameLook.hillshade,
                                                        occlusion: config.mapStyle.frameLook.terrainOcclusion,
                                                        device: metal.device)
        self.groundRelief?.store.eventSink = eventSink
        self.treeModelStore = TreeModelStore(device: metal.device)
        self.treeModelStore.eventSink = eventSink
        self.layerSource = layerSource
        self.tileGridSource = tileGridSource
        self.layerMeshStore = LayerMeshStore(device: metal.device)
        self.layerMeshStore.eventSink = eventSink

        self.pinSource = pinSource
        self.annotationSource = annotationSource
        self.pinsRenderer = PinsRenderer(metalDevice: metal.device,
                                               sharedResources: shared.get(PinsRenderer.SharedResources.self),
                                               config: config.pins,
                                               labels: config.labels.base)
        self.debugOverlayRenderer = DebugOverlayRenderer(metalDevice: metal.device,
                                                         textPipeline: shared.get(TextPipeline.self),
                                                         settings: config.debug)
    }

    // MARK: - Settings

    func applySettings(_ settings: ImmersiveMapSettings) {
        debugOverlayRenderer.apply(settings: settings.debug)
        // The tile store works out by itself whether the tiles are
        // prepared again, the loader alone replaced, or nothing done. It
        // is asked only when something it is made of has changed: the
        // settings change with every move of a slider.
        // Another source of the models, or other budgets for it, is another
        // store: the map's own tiles do not depend on the models. Other
        // headers alone ask the same source again, the tiles drawn staying
        // meanwhile (`refreshModelTiles`).
        let archive = settings.modelArchive
        var applied = appliedSettings.modelArchive.withDrawing(of: archive)
        if applied != archive {
            applied.requestHeaders = archive.requestHeaders
            if applied == archive, let modelTileStore, let modelTileSource {
                modelTileSource.refresh(requestHeaders: archive.requestHeaders)
                modelTileStore.refresh()
            } else {
                let eventSink = modelTileStore?.eventSink ?? tileRenderStore.eventSink
                let models = ModelTileStore.make(settings: settings, device: metalContext.device, localTiles: localTiles.models)
                modelTileStore = models?.store
                modelTileSource = models?.source
                modelTileStore?.eventSink = eventSink
            }
        }
        // The roads' store the same way: another source, other budgets or
        // the roads turned on or off is another store, and other headers
        // alone ask the same source again.
        let roads = settings.roadArchive
        var appliedRoads = appliedSettings.roadArchive.withDrawing(of: roads)
        if appliedRoads != roads {
            appliedRoads.requestHeaders = roads.requestHeaders
            if appliedRoads == roads, let roadTileStore, let roadTileSource {
                roadTileSource.refresh(requestHeaders: roads.requestHeaders)
                roadTileStore.refresh()
            } else {
                let eventSink = tileRenderStore.eventSink
                let made = RoadTileStore.make(settings: settings, device: metalContext.device)
                roadTileStore = made?.store
                roadTileSource = made?.source
                roadTileStore?.eventSink = eventSink
            }
        }
        // So is another source of the buildings, and another style for
        // them. Of the same source, the buildings on screen stand until the
        // new ones are in.
        if BuildingTileStore.servesAlike(appliedSettings, settings) == false {
            let eventSink = tileRenderStore.eventSink
            let keepsSource = appliedSettings.buildingTiles.source == settings.buildingTiles.source
            buildingTileStore = BuildingTileStore.make(settings: settings,
                                                       device: metalContext.device,
                                                       predecessor: keepsSource ? buildingTileStore : nil,
                                                       localTiles: localTiles.buildings)
            buildingTileStore?.eventSink = eventSink
        }
        if Self.preparesTilesAlike(appliedSettings, settings) == false {
            tileRenderStore.reconfigure(styleRuntime: MapStyleRuntime(settings: settings), config: settings)
        }
        appliedSettings = settings
    }

    /// Whether two settings give the tile store the same parser and the
    /// same loader: the style's rules (never its colours), the tiles'
    /// settings, what of the labels the parser bakes, and the scene's
    /// settings the parser reads (the trees', and the zoom they start at).
    static func preparesTilesAlike(_ lhs: ImmersiveMapSettings, _ rhs: ImmersiveMapSettings) -> Bool {
        lhs.mapStyle.preparesTilesAlike(rhs.mapStyle)
            && lhs.tiles == rhs.tiles
            && lhs.labels.language == rhs.labels.language
            && lhs.labels.fallbackPolicy == rhs.labels.fallbackPolicy
            && lhs.labels.isPrepared == rhs.labels.isPrepared
            && TreeCoveragePlanner.minimumSourceZoom(settings: lhs) == TreeCoveragePlanner.minimumSourceZoom(settings: rhs)
            && lhs.scene.trees == rhs.scene.trees
    }

}
