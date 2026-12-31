// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import MetalKit
import os

/// Thread-safe (`@unchecked Sendable`): references are assigned during wiring
/// before loads start, `workingSet` is internally synchronized and mutated
/// only through main-actor hops.
final class TileRenderStore: @unchecked Sendable {
    struct TileRequestResult {
        let readyTilesCount: Int
        let requestedTilesCount: Int
    }

    private var mapNeedsTile: ImmersiveMapNeedsTile?
    private var workingSet: TileWorkingSetStore!
    private let metalTileFactory: MetalTileFactory
    private let tileTraceRecorder: TileTraceRecorder
    private let tileLoadingStatusReporter: TileLoadingStatusReporter?
    private let textLayout: TextLayout
    private let metalDevice: MTLDevice
    /// The building tiles the app gives the map itself.
    private let localBuildingTiles: any LocalTilesSource

    /// What the tiles are prepared by, and the revision of the working
    /// set they are prepared for (`TileWorkingSetStore.advanceRevision`).
    /// A loader carries the one it was made with, so a tile it lands
    /// after the settings changed is known for what it is.
    struct Preparation: @unchecked Sendable {
        let builder: TilePreparedDataBuilder
        /// What stands the tiles' buildings, nil for a map without any.
        let buildings: MapTileBuildings?
        let revision: UInt64
    }

    /// What the loader and the parser were last made of: a change of
    /// settings that leaves it as it was touches neither.
    private struct Applied: Equatable {
        /// The prepared tiles' identity (`PreparedTileCacheIdentity`):
        /// everything that decides what a prepared tile holds.
        let namespace: String
        /// The limits a tile's repeated parts are checked against when it
        /// is put on the GPU. The ones of a frame are read by the frame.
        let partLimits: ImmersiveMapSettings.ModelPartLimits
        let network: ImmersiveMapSettings.TileSettings.NetworkSettings
        let cache: ImmersiveMapSettings.TileSettings.CacheSettings
        let maximumConcurrentParses: Int
    }

    /// Who waits for the app's own building tiles to be drawn.
    private let localTileWaiters = OSAllocatedUnfairLock<[@Sendable (VersionedTileRefreshOutcome) -> Void]>(initialState: [])

    private let preparationLock = NSLock()
    private var preparation: Preparation
    private var applied: Applied

    weak var eventSink: RenderFrameEventSink? {
        didSet { textReadySignal.setSink(eventSink) }
    }
    /// Asks for a frame when a tile's text became ready behind the tile
    /// (`TileGlyphs`): the tile was on screen already, so nothing else
    /// would draw its labels in.
    private let textReadySignal = TextReadySignal()

    init(
        styleRuntime: MapStyleRuntime,
        metalDevice: MTLDevice,
        textLayout: TextLayout,
        glyphAtlas: (any GlyphAtlas)? = nil,
        config: ImmersiveMapSettings,
        tileTraceRecorder: TileTraceRecorder,
        tileLoadingStatusReporter: TileLoadingStatusReporter?,
        localBuildingTiles: any LocalTilesSource = EmptyLocalTilesSource()
    ) {
        self.tileTraceRecorder = tileTraceRecorder
        self.tileLoadingStatusReporter = tileLoadingStatusReporter
        self.textLayout = textLayout
        self.metalDevice = metalDevice
        self.localBuildingTiles = localBuildingTiles
        let made = Self.makePreparing(styleRuntime: styleRuntime, textLayout: textLayout, config: config)
        self.preparation = Preparation(builder: made.builder,
                                       buildings: MapTileBuildings(settings: config, styleRuntime: styleRuntime,
                                                                   localTiles: localBuildingTiles, device: metalDevice),
                                       revision: 0)
        self.applied = Self.applied(identity: made.identity, config: config)
        self.metalTileFactory = MetalTileFactory(metalDevice: metalDevice,
                                                 glyphAtlas: glyphAtlas,
                                                 onTextReady: { [textReadySignal] in textReadySignal.fire() })
        workingSet = TileWorkingSetStore(tileTraceRecorder: tileTraceRecorder)
        mapNeedsTile = makeLoader(config: config, identity: made.identity, preparation: preparation)
    }

    /// The parser and the builders of a style and its settings, and the
    /// identity of the tiles they prepare.
    private static func makePreparing(styleRuntime: MapStyleRuntime,
                                      textLayout: TextLayout,
                                      config: ImmersiveMapSettings)
        -> (builder: TilePreparedDataBuilder, identity: PreparedTileCacheIdentity) {
        let parseOptions = TileParseOptions(settings: config)
        let preparedTileCacheIdentity = PreparedTileCacheIdentity(
            preparedFormatVersion: PreparedTileDiskCaching.preparedFormatVersion,
            styleRevision: styleRuntime.preparedTileStyleRevision,
            tileSourceRevision: PreparedTileCacheIdentity.tileSourceRevision(for: config.tiles.network),
            textRevision: textLayout.preparedTileTextRevision,
            labelLanguage: config.labels.language,
            labelFallbackPolicy: config.labels.fallbackPolicy,
            addTestBorders: config.tiles.parsing.addTestBorders,
            labelsEnabled: config.labels.isPrepared,
            groundFlatteningFromTileZoom: parseOptions.groundFlatteningFromTileZoom,
            groundFlatteningGrid: parseOptions.groundFlatteningGrid,
            groundFlatteningGridByTileZoomKey: parseOptions.groundFlatteningGridByTileZoomKey,
            groundReliefEnabled: parseOptions.groundReliefEnabled,
            deepestSourceZoom: parseOptions.deepestSourceZoom,
            overviewTilesEnabled: config.tiles.overview.isEnabled,
            overviewSourceRevision: config.tiles.overview.source.preparedTileRevision,
            treeMinimumSourceZoom: parseOptions.treeMinimumSourceZoom,
            treeMaximumPerTile: parseOptions.treeMaximumPerTile,
            buildingsEnabled: parseOptions.buildingsEnabled
        )
        let labelDecisions = TileLabelDecisions(style: styleRuntime.style,
                                                glyphCoverage: textLayout.source.glyphCoverage,
                                                language: config.labels.language,
                                                fallbackPolicy: config.labels.fallbackPolicy)
        let tileParser = TileMvtParser(mapStyle: styleRuntime,
                                       labelDecisions: labelDecisions,
                                       options: parseOptions)
        let textLabelsBuilder = TileTextLabelsBuilder(textLayout: textLayout)
        let roadLabelsBuilder = TileRoadLabelsBuilder(textLayout: textLayout)
        let builder = TilePreparedDataBuilder(tileParser: tileParser,
                                              textLabelsBuilder: textLabelsBuilder,
                                              roadLabelsBuilder: roadLabelsBuilder,
                                              surfaceLabelsBuilder: TileSurfaceLabelsBuilder(textLayout: textLayout))
        return (builder, preparedTileCacheIdentity)
    }

    private static func applied(identity: PreparedTileCacheIdentity, config: ImmersiveMapSettings) -> Applied {
        Applied(namespace: identity.namespaceComponent,
                partLimits: config.buildingTiles.partLimits.ofTile,
                network: config.tiles.network,
                cache: config.tiles.cache,
                maximumConcurrentParses: config.tiles.parsing.maximumConcurrentParses)
    }

    private func makeLoader(config: ImmersiveMapSettings,
                            identity: PreparedTileCacheIdentity,
                            preparation: Preparation) -> ImmersiveMapNeedsTile {
        // The factory owns the MTLIO capability decision: the transport that
        // writes file entries is selected only when the queue that loads them
        // actually exists, so a queue-creation failure degrades to inline
        // entries instead of a cache no hit can read.
        let geometryTransport: any PreparedTileGeometryTransporting =
            metalTileFactory.loadsFileBlobs
                ? MTLIOPreparedTileGeometryTransport(
                    compressionEnabled: config.tiles.cache.preparedDiskCompressionEnabled)
                : InlinePreparedTileGeometryTransport()
        let loader = ImmersiveMapNeedsTile(tileRenderStore: self,
                                           preparation: preparation,
                                           config: config,
                                           preparedTileCacheIdentity: identity,
                                           geometryTransport: geometryTransport,
                                           tileTraceRecorder: tileTraceRecorder,
                                           tileLoadingStatusReporter: tileLoadingStatusReporter)
        // Backoff-window expiry wakes the on-demand renderer: the frame reruns
        // requestTiles and retries the failed tiles. Without this, a hole left
        // by a load failure hangs until the next camera gesture.
        loader.onFrameNeeded = { [weak self] in
            self?.eventSink?.invalidate(.tileRetryDue)
        }
        return loader
    }

    /// Takes changed settings on the open map, without the renderer made
    /// anew. Where what a prepared tile holds has changed (the style's
    /// rules, the source, the labels' language, anything of the tiles'
    /// identity), the tiles are prepared again behind the ones on screen:
    /// every resident tile becomes one of an earlier revision, which the
    /// planner keeps drawing and the store asks for again, and each is
    /// replaced as its successor lands. Where only how the tiles are
    /// loaded has changed (a request header's value, a budget), the
    /// loader is replaced and the tiles stay as they are. On the main
    /// thread.
    func reconfigure(styleRuntime: MapStyleRuntime, config: ImmersiveMapSettings) {
        let made = Self.makePreparing(styleRuntime: styleRuntime, textLayout: textLayout, config: config)
        let nowApplied = Self.applied(identity: made.identity, config: config)
        guard nowApplied != applied else {
            return
        }
        let contentChanged = nowApplied.namespace != applied.namespace || nowApplied.partLimits != applied.partLimits
        applied = nowApplied
        // The loads in flight were asked of the loader that goes: what
        // they land is told apart by its revision.
        mapNeedsTile?.cancelAll()
        preparationLock.lock()
        if contentChanged {
            preparation = Preparation(builder: made.builder,
                                      buildings: MapTileBuildings(settings: config, styleRuntime: styleRuntime,
                                                                  localTiles: localBuildingTiles, device: metalDevice),
                                      revision: workingSet.advanceRevision())
        } else {
            workingSet.touch()
        }
        let preparation = self.preparation
        preparationLock.unlock()
        mapNeedsTile = makeLoader(config: config, identity: made.identity, preparation: preparation)
        eventSink?.invalidate(.tileAvailable)
    }

    func getMetalTile(tile: Tile) -> MetalTile? {
        return workingSet.tile(forKey: tile)
    }

    // Working-set content version: changes on insert and release.
    // Together with coverageVersion it forms the demand pipeline's dirty-gate key.
    var cacheContentVersion: UInt64 {
        workingSet.contentVersion
    }

    /// Whether the tile is resident in the working set, GPU buffers and all.
    func isResident(_ tile: Tile) -> Bool {
        workingSet.contains(tile)
    }

    /// Every resident tile, the stand-ins included.
    func residentTiles() -> [Tile: MetalTile] {
        workingSet.residentTiles()
    }

    /// `shown` is what the last frame's placements drew: kept resident
    /// while the planner keeps showing it (`TileWorkingSetStore`).
    func requestTiles(_ tiles: [Tile], shown: Set<Tile> = [], frameIndex: UInt64? = nil) -> TileRequestResult {
        workingSet.updateDemandedTiles(tiles, shown: shown)
        var request: [Tile] = []
        var readyTilesCount = 0
        let standsBuildings = currentPreparation.buildings != nil
        for tile in tiles {
            let residency = workingSet.residency(of: tile)
            // No ready tile to display; request it, load from disk or network
            // Also parse it and then store it in the working set
            if residency.isResident == false {
                request.append(tile)
            } else {
                readyTilesCount += 1
                // Prepared under settings that have changed since, or with
                // another tile of the app's own: it draws until the one
                // prepared anew replaces it.
                if residency.isCurrent == false
                    || standsBuildings && residency.localBuildingsTag != localBuildingsTag(of: tile) {
                    request.append(tile)
                }
            }
        }
        
        
        // Send all missing tiles for loading
        mapNeedsTile!.request(tiles: request)
        settleLocalTiles(stale: request)
        tileTraceRecorder.record(.tileStoreRequest(frameIndex: frameIndex,
                                                   demanded: tiles.count,
                                                   ready: readyTilesCount,
                                                   requested: request.count))

        return TileRequestResult(readyTilesCount: readyTilesCount,
                                 requestedTilesCount: request.count)
    }

    /// The tag of the app's own building tile at an address the map stands
    /// buildings at.
    private func localBuildingsTag(of tile: Tile) -> String? {
        tile.z >= BuildingTile.coarsestZoom ? localBuildingTiles.tile(tile)?.tag : nil
    }

    /// The app gave other building tiles, or took its own back: the map
    /// tiles in view at their addresses are put together again, from the
    /// disk where they are on it, each drawn as it is until then.
    /// `completion` is called on the first frame that draws them all, with
    /// `incomplete` when one of them could not be loaded.
    func localBuildingTilesDidChange(completion: @escaping @Sendable (VersionedTileRefreshOutcome) -> Void) {
        localTileWaiters.withLock { $0.append(completion) }
        workingSet.touch()
        eventSink?.invalidate(.tileAvailable)
    }

    /// Answers the ones who wait for the app's own tiles to be drawn, once
    /// none of the `stale` tiles in view, missing or not current, is on its
    /// way with one.
    private func settleLocalTiles(stale: [Tile]) {
        guard localTileWaiters.withLock({ $0.isEmpty }) == false else { return }
        var outcome = VersionedTileRefreshOutcome.current
        for tile in stale where localBuildingsTag(of: tile) != nil || workingSet.residency(of: tile).localBuildingsTag != nil {
            guard mapNeedsTile?.hasFailed(tile: tile) == true else { return }
            outcome = .incomplete
        }
        let waiters = localTileWaiters.withLock { waiters in
            defer { waiters = [] }
            return waiters
        }
        waiters.forEach { $0(outcome) }
    }

    deinit {
        localTileWaiters.withLock { $0 }.forEach { $0(.released) }
    }

    private var currentPreparation: Preparation {
        preparationLock.lock()
        defer { preparationLock.unlock() }
        return preparation
    }

    /// `preparation` is the loader's own, the store's current one when
    /// nil (a test or a harness that parses a tile by hand).
    func prepareTile(tile: Tile, data: Data, preparation: Preparation? = nil) async -> PreparedTileLoadResult? {
        tileTraceRecorder.record(.tilePrepareStart(tile))
        do {
            let result = try (preparation ?? currentPreparation).builder.build(tile: tile, data: data)
            tileTraceRecorder.record(.tilePrepareSuccess(tile, layerTimings: result.parseLayerTimings))
            return result
        } catch {
            #if DEBUG
            print("[WARN] Failed to parse tile \(tile): \(error)")
            #endif
            tileTraceRecorder.record(.tilePrepareFailed(tile, error: error))
            return nil
        }
    }

    /// `plan` is the tile's arena plan when the caller already built one
    /// (the loader shares it with the disk save so the layout work runs once).
    func materializePreparedTile(_ preparedTile: PreparedTileCPU,
                                 plan: TileArenaImagePlan? = nil,
                                 preparation: Preparation? = nil) async -> Bool {
        tileTraceRecorder.record(.tileMaterializeStart(preparedTile.tile))
        let preparation = preparation ?? currentPreparation
        guard let buildings = makeBuildings(preparedTile.buildingTile, of: preparedTile.tile, preparation: preparation),
              let metalTile = metalTileFactory.makeTile(from: preparedTile, plan: plan, buildings: buildings) else {
            // Backing allocation failed (memory pressure): report a
            // materialize failure so the loader's retry path owns the tile
            // instead of the cache holding a permanently blank one.
            #if DEBUG
            print("[WARN] Failed to materialize tile \(preparedTile.tile): the arena allocation failed")
            #endif
            tileTraceRecorder.record(.tileMaterializeFailed(preparedTile.tile))
            return false
        }

        await publishMaterializedTile(metalTile, forKey: preparedTile.tile, revision: preparation.revision)
        tileTraceRecorder.record(.tileMaterializeSuccess(preparedTile.tile))
        return true
    }

    /// The buildings of a tile, nil when the GPU has no memory for them:
    /// the tile then fails whole and is tried again.
    private func makeBuildings(_ source: Data, of tile: Tile, preparation: Preparation) -> MapTileBuildings.Made? {
        guard let buildings = preparation.buildings else { return MapTileBuildings.Made.none }
        return try? buildings.make(tile: tile, source: source)
    }

    /// The arena-image sibling of `materializePreparedTile`: a disk hit is
    /// blob bytes plus a span table, so the factory copies (or MTLIO-loads)
    /// instead of rebuilding buffers from decoded arrays.
    func materializeArenaImage(_ image: PreparedTileArenaImage,
                               preparation: Preparation? = nil) async -> PreparedTileMaterializeOutcome {
        tileTraceRecorder.record(.tileMaterializeStart(image.tile))
        let preparation = preparation ?? currentPreparation
        guard let buildings = makeBuildings(image.buildingTile, of: image.tile, preparation: preparation) else {
            tileTraceRecorder.record(.tileMaterializeFailed(image.tile))
            return .allocationOrStoreFailed
        }
        let result = await metalTileFactory.makeTile(fromImage: image, buildings: buildings)
        let metalTile: MetalTile
        switch result {
        case .tile(let tile):
            metalTile = tile
        case .allocationFailed:
            tileTraceRecorder.record(.tileMaterializeFailed(image.tile))
            return .allocationOrStoreFailed
        case .imageUnreadable:
            tileTraceRecorder.record(.tileMaterializeFailed(image.tile))
            return .imageUnreadable
        }

        await publishMaterializedTile(metalTile, forKey: image.tile, revision: preparation.revision)
        tileTraceRecorder.record(.tileMaterializeSuccess(image.tile))
        return .materialized
    }

    /// Shared tail of both materialize paths: stores the tile and invalidates
    /// a frame so the on-demand renderer draws it.
    private func publishMaterializedTile(_ metalTile: MetalTile,
                                         forKey key: Tile,
                                         revision: UInt64?) async {
        await MainActor.run {
            self.workingSet.insert(metalTile, forKey: key, revision: revision)
            eventSink?.invalidate(.tileAvailable)
        }
    }

    /// Stops the tile loader when the owning engine is being discarded
    /// (renderer recreation, view-reuse pool drop, export teardown). Without
    /// this the orphaned loader keeps draining its queue against a dead store,
    /// and dead-store materialize failures masquerade as corruption and delete
    /// valid prepared-disk entries.
    func cancelLoading() {
        mapNeedsTile?.cancelAll()
    }

    func parseTile(tile: Tile, data: Data) async -> Bool {
        guard let result = await prepareTile(tile: tile, data: data) else {
            return false
        }
        return await materializePreparedTile(result.preparedTile)
    }

    func handleMemoryWarning() {
        mapNeedsTile?.cancelAll()
        // The demanded tiles stay resident, so the map does not go blank and
        // does not reload the screen; only the off-screen residue (the world
        // cover included) is handed back, to warm up again from the prepared
        // disk cache.
        workingSet.releaseUndemandedTiles()
    }

}

/// The way from the glyph drawing's threads to the frame's event sink,
/// which the store learns of after the factory is made.
private final class TextReadySignal: @unchecked Sendable {
    private let lock = NSLock()
    private weak var sink: RenderFrameEventSink?

    func setSink(_ sink: RenderFrameEventSink?) {
        lock.lock()
        self.sink = sink
        lock.unlock()
    }

    func fire() {
        lock.lock()
        let sink = self.sink
        lock.unlock()
        guard let sink else {
            return
        }
        DispatchQueue.main.async {
            sink.invalidate(.tileAvailable)
        }
    }
}
