// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// Loads the tiles of a layer a frame wants and releases the ones it has
/// left: the models' (`ModelTileStore`) and the buildings'
/// (`BuildingTileStore`), each read by its own `VersionedTileSource`.
///
/// A frame names the tiles in and around its view (`contents(for:)`). The
/// store answers with the ones already on the GPU and starts loading the
/// rest, a few at a time, nearest first. A frame that draws a tile it did
/// not ask for in place of one still on its way holds it
/// (`heldContents(of:)`). A tile that arrives invalidates a frame through
/// `eventSink`, as a map tile does, so the on-demand render loop draws it
/// without waiting for a gesture.
///
/// The tiles a frame wants are never released. The ones the camera has left
/// stay, so a return costs nothing, until the total passes the memory
/// budget, and then the longest unused go first. A memory warning releases
/// everything the last frame did not want.
///
/// A tile the source does not have is remembered as empty and never asked
/// again. A zoom the source does not have is remembered too
/// (`missingZooms`). A tile that could not be fetched is asked again after
/// a pause that grows with each failure, or as long as the host asks, for
/// as long as a frame wants it.
///
/// A store made anew on an open map for another style may be given the one
/// it follows (`predecessor`): it takes over what that one held, and those
/// tiles stay on screen until its own arrive (`standIns`).
///
/// Thread-safe (`@unchecked Sendable`): the loads run in tasks off the main
/// thread and all mutable state is serialized by `lock`.
final class VersionedTileStore<Contents: AnyObject & Sendable>: @unchecked Sendable {
    /// The loads a store runs at once unless it says otherwise.
    static var maximumConcurrentLoads: Int { 4 }
    static var retryBaseDelay: TimeInterval { 5 }
    static var retryMaximumDelay: TimeInterval { 60 }
    /// The empty tiles remembered before the list starts over: a session
    /// that has crossed this many tiles has long left the first ones.
    static var maximumRememberedEmptyTiles: Int { 16_384 }

    /// What a load brought. One that throws is asked again later.
    enum Loaded: Sendable {
        /// The tile, and what it holds on the GPU.
        case contents(Contents, costInBytes: Int)
        /// Nothing in the tile, or bytes that are no tile: asking again
        /// would bring the same.
        case empty
        /// The source holds no tiles of this zoom at all.
        case zoomMissing
    }

    private enum LoadState {
        /// On its way. `failedAttempts` is how many loads of the tile have
        /// failed before this one, for the pause after the next failure.
        case loading(failedAttempts: Int)
        case failed(attempts: Int, retryAt: TimeInterval)
    }

    weak var eventSink: RenderFrameEventSink?

    private let load: @Sendable (Tile) async throws -> Loaded
    private let invalidationReason: RenderInvalidationReason
    private let costLimitBytes: Int
    private let concurrentLoadLimit: Int
    private let now: @Sendable () -> TimeInterval

    private let lock = NSLock()
    private var cache: LRUMemoryCache<Tile, Contents>
    private var statesByTile: [Tile: LoadState] = [:]
    private var emptyTiles: Set<Tile> = []
    private var wantedTiles: Set<Tile> = []
    private var zoomsTheSourceLacks: Set<Int> = []
    /// The tiles taken over from the store before this one, let go once every
    /// wanted tile is this store's own. One dictionary however many stores
    /// follow each other, as they do under a slider that changes the style
    /// faster than the tiles load.
    private var standIns: [Tile: Contents]
    private var networkObservation: NetworkAvailability.Observation?

    init(costLimitBytes: Int,
         invalidationReason: RenderInvalidationReason,
         maximumConcurrentLoads: Int = VersionedTileStore.maximumConcurrentLoads,
         predecessor: VersionedTileStore<Contents>? = nil,
         now: @escaping @Sendable () -> TimeInterval = { Date().timeIntervalSinceReferenceDate },
         networkAvailability: NetworkAvailability = .shared,
         load: @escaping @Sendable (Tile) async throws -> Loaded) {
        self.costLimitBytes = max(0, costLimitBytes)
        self.cache = LRUMemoryCache(costLimit: max(0, costLimitBytes))
        self.invalidationReason = invalidationReason
        self.concurrentLoadLimit = maximumConcurrentLoads
        self.standIns = predecessor?.handOver() ?? [:]
        self.load = load
        self.now = now
        self.networkObservation = networkAvailability.observeReturn { [weak self] in
            self?.networkDidReturn()
        }
    }

    /// The network is back after being away: the tiles waiting out a pause
    /// after a failure are asked again on the frame this requests, and
    /// their failures are forgotten, so one that fails again (the path is
    /// often up a moment before a request gets through) waits the base
    /// pause and not the minute it had grown to offline.
    func networkDidReturn() {
        lock.lock()
        let countBefore = statesByTile.count
        statesByTile = statesByTile.filter { _, state in
            if case .failed = state { return false }
            return true
        }
        let changed = statesByTile.count != countBefore
        lock.unlock()
        if changed {
            eventSink?.invalidate(invalidationReason)
        }
    }

    /// One call per frame. `wanted` is the tiles the frame wants, nearest
    /// first: that is the order the missing ones start loading in. Returns
    /// the wanted tiles that are on the GPU now, in the same order, and the
    /// ones still on their way, some of them with a stand-in among the
    /// ready. A tile waiting out its retry after a failure is not on its
    /// way: what waits for it does not wait forever.
    func contents(for wanted: [Tile]) -> (ready: [Contents], pending: [Tile]) {
        var ready: [Contents] = []
        var tilesToLoad: [Tile] = []
        var pending: [Tile] = []

        lock.lock()
        wantedTiles = Set(wanted)
        var runningCount = statesByTile.values.reduce(0) { count, state in
            if case .loading = state { return count + 1 }
            return count
        }
        let time = now()
        var isWaiting = false
        for tile in wanted {
            if let contents = cache.value(forKey: tile) {
                ready.append(contents)
                continue
            }
            if emptyTiles.contains(tile) {
                continue
            }
            isWaiting = true
            // The store before this one had the tile: it stays until its
            // own arrives.
            if let kept = standIns[tile] {
                ready.append(kept)
            }
            switch statesByTile[tile] {
            case .loading:
                pending.append(tile)
            case .failed(_, let retryAt) where time < retryAt:
                break
            case .failed, nil:
                // Past the limit the tile waits for a later frame: a load
                // that ends invalidates one.
                pending.append(tile)
                if runningCount < concurrentLoadLimit {
                    runningCount += 1
                    tilesToLoad.append(tile)
                }
            }
        }
        if isWaiting == false, wanted.isEmpty == false {
            standIns.removeAll()
        }
        for tile in tilesToLoad {
            var failedAttempts = 0
            if case .failed(let attempts, _) = statesByTile[tile] {
                failedAttempts = attempts
            }
            statesByTile[tile] = .loading(failedAttempts: failedAttempts)
        }
        lock.unlock()

        for tile in tilesToLoad {
            startLoad(tile)
        }
        return (ready, pending)
    }

    /// A tile the frame did not ask for, if it is on the GPU: one drawn in
    /// place of a wanted tile still on its way. Nothing is loaded for it.
    /// The tile is held like a wanted one until the next frame's
    /// `contents(for:)`, so the frame that draws it does not lose it to the
    /// budget.
    func heldContents(of tile: Tile) -> Contents? {
        lock.lock()
        defer { lock.unlock() }
        guard let contents = cache.value(forKey: tile) else {
            return emptyTiles.contains(tile) ? nil : standIns[tile]
        }
        wantedTiles.insert(tile)
        return contents
    }

    /// Whether the source is known to have nothing in a tile.
    func isKnownEmpty(_ tile: Tile) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return emptyTiles.contains(tile)
    }

    /// The zooms the source holds no tiles of, as far as the loads so far
    /// have found.
    var missingZooms: Set<Int> {
        lock.lock()
        defer { lock.unlock() }
        return zoomsTheSourceLacks
    }

    func handleMemoryWarning() {
        lock.lock()
        _ = cache.trim(toCost: 0, protectedKeys: wantedTiles)
        standIns = standIns.filter { wantedTiles.contains($0.key) }
        lock.unlock()
    }

    func evict() {
        lock.lock()
        _ = cache.trim(toCost: costLimitBytes, protectedKeys: wantedTiles)
        lock.unlock()
    }

    /// What the loaded tiles hold on the GPU, for diagnostics and tests.
    var residentCostInBytes: Int {
        lock.lock()
        defer { lock.unlock() }
        return cache.totalCost
    }

    var residentTiles: Set<Tile> {
        lock.lock()
        defer { lock.unlock() }
        return Set(cache.keys)
    }

    /// Everything the store draws from, for the store that follows it: its
    /// own tiles, and under them the ones it was standing in with.
    private func handOver() -> [Tile: Contents] {
        lock.lock()
        defer { lock.unlock() }
        var tiles = standIns.filter { emptyTiles.contains($0.key) == false }
        for tile in cache.keys {
            tiles[tile] = cache.value(forKey: tile)
        }
        return tiles
    }

    // MARK: - Loading

    private func startLoad(_ tile: Tile) {
        Task.detached(priority: .utility) { [weak self, load] in
            do {
                let loaded = try await load(tile)
                self?.finishLoad(tile, loaded: loaded)
            } catch {
                self?.failLoad(tile, error: error)
            }
        }
    }

    private func finishLoad(_ tile: Tile, loaded: Loaded) {
        lock.lock()
        statesByTile.removeValue(forKey: tile)
        switch loaded {
        case .contents(let contents, let cost):
            _ = cache.setValue(contents, forKey: tile, cost: cost, protectedKeys: wantedTiles)
        case .empty:
            rememberEmpty(tile)
        case .zoomMissing:
            zoomsTheSourceLacks.insert(tile.z)
            rememberEmpty(tile)
        }
        lock.unlock()
        // An empty tile may change no picture, but a load that ended frees
        // a slot the next waiting tile takes on the frame this asks for.
        eventSink?.invalidate(invalidationReason)
    }

    /// Called under `lock`.
    private func rememberEmpty(_ tile: Tile) {
        if emptyTiles.count >= Self.maximumRememberedEmptyTiles {
            emptyTiles.removeAll(keepingCapacity: true)
        }
        emptyTiles.insert(tile)
    }

    private func failLoad(_ tile: Tile, error: any Error) {
        lock.lock()
        var attempts = 1
        if case .loading(let failedAttempts) = statesByTile[tile] {
            attempts = failedAttempts + 1
        }
        var delay = RetryBackoff.delay(afterAttempts: attempts,
                                       base: Self.retryBaseDelay,
                                       maximum: Self.retryMaximumDelay)
        // A host that says when to come back (HTTP 429) is not asked
        // sooner.
        if let retryAfter = VersionedTileSource.retryAfter(of: error) {
            delay = max(delay, retryAfter)
        }
        statesByTile[tile] = .failed(attempts: attempts, retryAt: now() + delay)
        lock.unlock()

        // The slot is free now, and the pause's end must draw a frame:
        // on-demand rendering would otherwise wait for a gesture.
        eventSink?.invalidate(invalidationReason)
        let invalidationReason = invalidationReason
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.eventSink?.invalidate(invalidationReason)
        }
    }
}
