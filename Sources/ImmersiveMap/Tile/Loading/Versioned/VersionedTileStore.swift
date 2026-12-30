// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// Waits for several refreshes and tells their outcome joined, once.
final class VersionedTileRefreshJoin: @unchecked Sendable {
    private let lock = NSLock()
    private var remaining: Int
    private var outcome = VersionedTileRefreshOutcome.current
    private let completion: @Sendable (VersionedTileRefreshOutcome) -> Void

    init(count: Int, completion: @escaping @Sendable (VersionedTileRefreshOutcome) -> Void) {
        self.remaining = count
        self.completion = completion
    }

    func finish(_ next: VersionedTileRefreshOutcome) {
        lock.lock()
        outcome = outcome.joined(with: next)
        remaining -= 1
        let done = remaining == 0 ? outcome : nil
        lock.unlock()
        if let done {
            completion(done)
        }
    }
}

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
/// again, and so is a tile of a zoom the source does not have. A tile that could not be fetched is asked again after
/// a pause that grows with each failure, or as long as the host asks, for
/// as long as a frame wants it.
///
/// A store made anew on an open map for another style may be given the one
/// it follows (`predecessor`): it takes over what that one held, and those
/// tiles stay on screen until its own arrive (`standIns`).
///
/// A source may change under an open map (`refresh`): the tiles the store
/// holds draw on while they are asked for again, and each gives way to its
/// new contents once they are on the GPU.
///
/// Thread-safe (`@unchecked Sendable`): the loads run in tasks off the main
/// thread and all mutable state is serialized by `lock`.
/// How a refresh of a store ended: every tile the last frame wanted is as
/// the source has it (`current`), some of them could not be asked for and
/// stay as they were (`incomplete`), or the store was let go of first
/// (`released`).
enum VersionedTileRefreshOutcome: Sendable {
    case current
    case incomplete
    case released

    /// The outcome of two refreshes waited for together.
    func joined(with other: VersionedTileRefreshOutcome) -> VersionedTileRefreshOutcome {
        if self == .released || other == .released { return .released }
        return self == .incomplete || other == .incomplete ? .incomplete : .current
    }
}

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
        /// The tile, and what it holds on the GPU. `isConfirmed` is false
        /// for contents the source could not be asked about (a copy on
        /// disk, with no network).
        case contents(Contents, costInBytes: Int, isConfirmed: Bool = true)
        /// The tile the store holds (`held`) is still the source's.
        case unchanged
        /// Bytes that are no tile. A tile held stays, not asked for again
        /// until the next refresh, and one not held is empty.
        case unreadable
        /// Nothing in the tile, or bytes that are no tile: asking again
        /// would bring the same.
        case empty
        /// The source holds no tiles of this zoom at all.
        case zoomMissing
    }

    private enum LoadState {
        /// On its way. `failedAttempts` is how many loads of the tile have
        /// failed before this one, for the pause after the next failure.
        /// `generation` counts the refreshes before the load began: what it
        /// brings may be older than a later one.
        case loading(failedAttempts: Int, generation: Int)
        case failed(attempts: Int, retryAt: TimeInterval)
    }

    weak var eventSink: RenderFrameEventSink?

    /// One tile's load. The second argument is what the store has of the
    /// tile when it asks again for it after a refresh.
    private let load: @Sendable (Tile, Contents?) async throws -> Loaded
    private let invalidationReason: RenderInvalidationReason
    private let costLimitBytes: Int
    private let concurrentLoadLimit: Int
    private let now: @Sendable () -> TimeInterval

    private let lock = NSLock()
    private var cache: LRUMemoryCache<Tile, Contents>
    private var statesByTile: [Tile: LoadState] = [:]
    private var emptyTiles: Set<Tile> = []
    private var wantedTiles: Set<Tile> = []
    /// How many times the source was said to have changed (`refresh`).
    private var generation = 0
    /// The tiles held, and the ones known empty, that were not asked for
    /// since the last refresh.
    private var staleTiles: Set<Tile> = []
    private var refreshWaiters: [@Sendable (VersionedTileRefreshOutcome) -> Void] = []
    /// The tiles known empty that a refresh filled since the last frame,
    /// and the ones it had filled for that frame (`isNewlyFilled`).
    private var filledTiles: Set<Tile> = []
    private var newlyFilledTiles: Set<Tile> = []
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
         load: @escaping @Sendable (Tile, Contents?) async throws -> Loaded) {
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
        let changed = lock.withLock { forgetFailures() }
        if changed {
            eventSink?.invalidate(invalidationReason)
        }
    }

    deinit {
        for waiter in refreshWaiters {
            waiter(.released)
        }
    }

    /// Whether any tile was waiting out a pause. Called under `lock`.
    private func forgetFailures() -> Bool {
        let countBefore = statesByTile.count
        statesByTile = statesByTile.filter { _, state in
            if case .failed = state { return false }
            return true
        }
        return statesByTile.count != countBefore
    }

    /// The source may have changed: every tile held is asked for again
    /// when a frame wants it, the known empty ones too, and draws as it is
    /// until its new contents are on the GPU. A tile the source has no more
    /// goes, and one that could not be asked for stays and is asked for
    /// again after a pause. The tiles out of the frame are let go of, so
    /// none comes back as it was.
    ///
    /// `completion` is called on the first frame whose every wanted tile
    /// has its answer, from the thread that draws it: that frame draws the
    /// new contents already. A refresh during another one ends with it,
    /// once the tiles were asked for after the later of the two.
    func refresh(completion: (@Sendable (VersionedTileRefreshOutcome) -> Void)? = nil) {
        lock.lock()
        let tiles = cache.keys + Array(emptyTiles)
        lock.unlock()
        askAgain(tiles, completion: completion)
    }

    /// The same for these tiles alone, the others staying as they are: the
    /// app gave the map their contents, or took them back (`LocalTiles`).
    func refreshTiles(_ tiles: [Tile], completion: (@Sendable (VersionedTileRefreshOutcome) -> Void)? = nil) {
        lock.lock()
        let known = tiles.filter { cache.peekValue(forKey: $0) != nil || emptyTiles.contains($0) }
        lock.unlock()
        askAgain(known, completion: completion)
    }

    private func askAgain(_ tiles: [Tile], completion: (@Sendable (VersionedTileRefreshOutcome) -> Void)?) {
        lock.lock()
        generation += 1
        staleTiles.formUnion(tiles)
        _ = forgetFailures()
        if let completion {
            refreshWaiters.append(completion)
        }
        lock.unlock()
        eventSink?.invalidate(invalidationReason)
    }

    /// Whether this is the first frame with the contents a refresh found
    /// for a tile known empty: the ground was in view already, and only the
    /// source changed.
    func isNewlyFilled(_ tile: Tile) -> Bool {
        lock.withLock { newlyFilledTiles.contains(tile) }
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
        let lastWantedTiles = wantedTiles
        wantedTiles = Set(wanted)
        if staleTiles.isEmpty == false {
            forgetStaleTiles(lastWantedTiles: lastWantedTiles)
        }
        if newlyFilledTiles.isEmpty == false || filledTiles.isEmpty == false {
            newlyFilledTiles = filledTiles
            filledTiles = []
        }
        var runningCount = statesByTile.values.reduce(0) { count, state in
            if case .loading = state { return count + 1 }
            return count
        }
        let time = now()
        var isWaiting = false
        for tile in wanted {
            let contents = cache.value(forKey: tile)
            if let contents {
                ready.append(contents)
            }
            // A tile asked for again after a refresh is not on its way:
            // what it had, or its emptiness, stands meanwhile.
            let isKnown = contents != nil || emptyTiles.contains(tile)
            if isKnown, staleTiles.contains(tile) == false {
                continue
            }
            if isKnown == false {
                isWaiting = true
                // The store before this one had the tile: it stays until
                // its own arrives.
                if let kept = standIns[tile] {
                    ready.append(kept)
                }
            }
            switch statesByTile[tile] {
            case .loading:
                if isKnown == false {
                    pending.append(tile)
                }
            case .failed(_, let retryAt) where time < retryAt:
                break
            case .failed, nil:
                // Past the limit the tile waits for a later frame: a load
                // that ends invalidates one.
                if isKnown == false {
                    pending.append(tile)
                }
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
            statesByTile[tile] = .loading(failedAttempts: failedAttempts, generation: generation)
        }
        let held = tilesToLoad.map { staleTiles.contains($0) ? cache.peekValue(forKey: $0) : nil }
        let settled = refreshWaiters.isEmpty ? nil : settledRefresh()
        var waiters: [@Sendable (VersionedTileRefreshOutcome) -> Void] = []
        if settled != nil {
            waiters = refreshWaiters
            refreshWaiters = []
        }
        lock.unlock()

        for (tile, held) in zip(tilesToLoad, held) {
            startLoad(tile, held: held)
        }
        if let settled {
            for waiter in waiters {
                waiter(settled)
            }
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

    /// Every tile `heldContents(of:)` would answer with, read at once: for
    /// a search among the held tiles that would otherwise ask tile by tile.
    /// It holds nothing for the frame, which `heldContents(of:)` does for
    /// the tiles the frame takes.
    func heldTiles() -> [Tile] {
        lock.lock()
        defer { lock.unlock() }
        return cache.keys + standIns.keys.filter { emptyTiles.contains($0) == false && cache.peekValue(forKey: $0) == nil }
    }

    /// Every tile on the GPU, for the debug panel to look at: it holds
    /// nothing for the frame and moves nothing in the cache's order.
    func heldContentsForInspection() -> [Tile: Contents] {
        lock.lock()
        defer { lock.unlock() }
        var held = standIns.filter { emptyTiles.contains($0.key) == false }
        for tile in cache.keys {
            held[tile] = cache.peekValue(forKey: tile)
        }
        return held
    }

    /// Whether the source is known to have nothing in a tile.
    func isKnownEmpty(_ tile: Tile) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return emptyTiles.contains(tile)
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

    /// The stale tiles neither this frame nor the last one wants are let
    /// go of. One the last frame held may be held again. Called under
    /// `lock`.
    private func forgetStaleTiles(lastWantedTiles: Set<Tile>) {
        for tile in staleTiles where wantedTiles.contains(tile) == false && lastWantedTiles.contains(tile) == false {
            staleTiles.remove(tile)
            emptyTiles.remove(tile)
            if case .failed = statesByTile[tile] {
                statesByTile.removeValue(forKey: tile)
            }
            _ = cache.removeValue(forKey: tile)
        }
    }

    /// How the refresh ends on this frame, nil while a wanted tile has no
    /// answer yet. Called under `lock`.
    private func settledRefresh() -> VersionedTileRefreshOutcome? {
        var isIncomplete = false
        for tile in wantedTiles {
            if staleTiles.contains(tile) == false,
               cache.peekValue(forKey: tile) != nil || emptyTiles.contains(tile) {
                continue
            }
            guard case .failed = statesByTile[tile] else {
                return nil
            }
            isIncomplete = true
        }
        return isIncomplete ? .incomplete : .current
    }

    private func startLoad(_ tile: Tile, held: Contents?) {
        Task.detached(priority: .utility) { [weak self, load] in
            do {
                let loaded = try await load(tile, held)
                self?.finishLoad(tile, loaded: loaded, wasHeld: held != nil)
            } catch {
                self?.failLoad(tile, error: error)
            }
        }
    }

    /// Whether the load of a tile began after the last refresh: an earlier
    /// one may bring what the source had before it. Called under `lock`.
    private func isCurrentLoad(_ tile: Tile) -> Bool {
        if case .loading(_, let loadGeneration) = statesByTile[tile] {
            return loadGeneration == generation
        }
        return true
    }

    private func finishLoad(_ tile: Tile, loaded: Loaded, wasHeld: Bool) {
        lock.lock()
        let isCurrent = isCurrentLoad(tile)
        var contents: (Contents, cost: Int)?
        var isConfirmed = true
        switch loaded {
        case .unchanged:
            // The tile held is still the source's.
            if isCurrent {
                staleTiles.remove(tile)
            }
            statesByTile.removeValue(forKey: tile)
            lock.unlock()
            eventSink?.invalidate(invalidationReason)
            return
        case .unreadable where wasHeld:
            // A tile held is not given up for bytes that cannot be read.
            lock.unlock()
            failLoad(tile, error: nil, pause: .infinity)
            return
        case .contents(let loadedContents, let cost, let confirmed):
            contents = (loadedContents, cost)
            isConfirmed = confirmed
        case .empty, .zoomMissing, .unreadable:
            break
        }
        // Drawn, but not known to be the source's since the refresh: the
        // refresh counts it as failed.
        let isUnconfirmed = isCurrent && isConfirmed == false && generation > 0
        if isUnconfirmed == false {
            statesByTile.removeValue(forKey: tile)
        }
        if isCurrent, isUnconfirmed == false {
            staleTiles.remove(tile)
        } else {
            staleTiles.insert(tile)
        }
        // What the tile had until now gives way between two frames.
        _ = cache.removeValue(forKey: tile)
        if let contents {
            if emptyTiles.remove(tile) != nil {
                filledTiles.insert(tile)
            }
            _ = cache.setValue(contents.0, forKey: tile, cost: contents.cost, protectedKeys: wantedTiles)
        } else {
            rememberEmpty(tile)
        }
        lock.unlock()
        if isUnconfirmed {
            failLoad(tile, error: nil)
            return
        }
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

    /// `pause` is how long the tile is left alone, in place of the pause
    /// its failures have grown to.
    private func failLoad(_ tile: Tile, error: (any Error)?, pause: TimeInterval? = nil) {
        lock.lock()
        guard isCurrentLoad(tile) else {
            // The failure is of a time before the refresh: the tile is
            // asked for anew.
            statesByTile.removeValue(forKey: tile)
            lock.unlock()
            eventSink?.invalidate(invalidationReason)
            return
        }
        var attempts = 1
        if case .loading(let failedAttempts, _) = statesByTile[tile] {
            attempts = failedAttempts + 1
        }
        var delay = pause ?? RetryBackoff.delay(afterAttempts: attempts,
                                                base: Self.retryBaseDelay,
                                                maximum: Self.retryMaximumDelay)
        // A host that says when to come back (HTTP 429) is not asked
        // sooner.
        if let error, let retryAfter = VersionedTileSource.retryAfter(of: error) {
            delay = max(delay, retryAfter)
        }
        statesByTile[tile] = .failed(attempts: attempts, retryAt: now() + delay)
        lock.unlock()

        // The slot is free now, and the pause's end must draw a frame:
        // on-demand rendering would otherwise wait for a gesture.
        eventSink?.invalidate(invalidationReason)
        guard delay.isFinite else { return }
        let invalidationReason = invalidationReason
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.eventSink?.invalidate(invalidationReason)
        }
    }
}
