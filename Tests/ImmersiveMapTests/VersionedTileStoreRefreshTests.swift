// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// A store whose source may have changed under the open map: the tiles it
/// holds draw on while they are asked for again, each gives way to its new
/// contents, and the refresh ends on the frame that draws them. The loads
/// are scripted, and a frame is a call of `contents(for:)`.
final class VersionedTileStoreRefreshTests: XCTestCase {
    private final class Contents: Sendable {
        let name: String
        init(_ name: String) { self.name = name }
    }

    private typealias Store = VersionedTileStore<Contents>

    private struct Unavailable: Error {}

    /// What the next load of a tile brings, and what each load was asked
    /// with.
    private final class Script: @unchecked Sendable {
        enum Answer {
            case contents(String, isConfirmed: Bool = true)
            case unchanged
            case empty
            case unreadable
            case failure
        }

        let answers = Locked<[Tile: Answer]>([:])
        let held = Locked<[(tile: Tile, held: String?)]>([])

        func load(_ tile: Tile, held: Contents?) throws -> Store.Loaded {
            self.held.withLock { $0.append((tile, held?.name)) }
            switch answers.withLock({ $0[tile] }) ?? .empty {
            case .contents(let name, let isConfirmed):
                return .contents(Contents(name), costInBytes: 1, isConfirmed: isConfirmed)
            case .unchanged:
                return .unchanged
            case .empty:
                return .empty
            case .unreadable:
                return .unreadable
            case .failure:
                throw Unavailable()
            }
        }
    }

    private final class Sink: RenderFrameEventSink, @unchecked Sendable {
        func invalidate(_ reason: RenderInvalidationReason) {}
        func applyActivityState(_ state: RenderActivityState) {}
        func completeSceneModelPathAnimations(_: [SceneModelPathAnimationResult]) {}
        func updateSelectionPickData(_ pickData: [any SelectionPickData]) {}
        func updateDebugOverlayHUDSnapshot(_ snapshot: DebugOverlayHUDSnapshot?) {}
        func updateAnnotationProjectionSnapshot(_ snapshot: AnnotationProjectionSnapshot) {}
    }

    private static let tileA = Tile(x: 9904, y: 5121, z: 14)
    private static let tileB = Tile(x: 9905, y: 5121, z: 14)

    private func makeStore(_ script: Script) -> Store {
        Store(costLimitBytes: 1 << 20,
              invalidationReason: .sceneModelAssetLoaded,
              now: { 1_000 },
              networkAvailability: NetworkAvailability(monitorsSystemPath: false)) { tile, held in
            try script.load(tile, held: held)
        }
    }

    /// Draws frames of `wanted` until one answers as `isReached` says.
    @discardableResult
    private func frames(_ store: Store,
                        wanted: [Tile],
                        until isReached: ([String]) -> Bool,
                        file: StaticString = #filePath,
                        line: UInt = #line) async throws -> [String] {
        let deadline = Date().addingTimeInterval(10)
        while true {
            let names = store.contents(for: wanted).ready.map(\.name)
            if isReached(names) {
                return names
            }
            guard Date() < deadline else {
                XCTFail("The store answered \(names)", file: file, line: line)
                return names
            }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
    }

    /// Draws frames until the refresh has told its outcome.
    private func outcome(of refresh: Locked<VersionedTileRefreshOutcome?>,
                         store: Store,
                         wanted: [Tile]) async throws -> VersionedTileRefreshOutcome? {
        let deadline = Date().addingTimeInterval(10)
        while refresh.withLock({ $0 }) == nil, Date() < deadline {
            _ = store.contents(for: wanted)
            try await Task.sleep(nanoseconds: 2_000_000)
        }
        return refresh.withLock { $0 }
    }

    private func refresh(_ store: Store, tiles: [Tile]? = nil) -> Locked<VersionedTileRefreshOutcome?> {
        let outcome = Locked<VersionedTileRefreshOutcome?>(nil)
        if let tiles {
            store.refreshTiles(tiles) { ended in outcome.withLock { $0 = ended } }
        } else {
            store.refresh { ended in outcome.withLock { $0 = ended } }
        }
        return outcome
    }

    func testTheOldContentsDrawUntilTheNewAreInAndTheRefreshEndsOnTheFrameThatDrawsThem() async throws {
        let script = Script()
        script.answers.withLock { $0[Self.tileA] = .contents("old") }
        let store = makeStore(script)
        try await frames(store, wanted: [Self.tileA]) { $0 == ["old"] }

        script.answers.withLock { $0[Self.tileA] = .contents("new") }
        let ended = refresh(store)
        let first = store.contents(for: [Self.tileA])
        XCTAssertEqual(first.ready.map(\.name), ["old"], "the tile draws as it is while it is asked for again")
        XCTAssertTrue(first.pending.isEmpty, "a tile asked for again is not on its way")
        XCTAssertNil(ended.withLock { $0 })

        try await frames(store, wanted: [Self.tileA]) { $0 == ["new"] }
        let outcome = try await outcome(of: ended, store: store, wanted: [Self.tileA])
        XCTAssertEqual(outcome, .current)
        XCTAssertEqual(script.held.withLock { $0.last?.held }, "old", "the load is told what the store holds")
    }

    func testATileThatHasNotChangedIsKept() async throws {
        let script = Script()
        script.answers.withLock { $0[Self.tileA] = .contents("old") }
        let store = makeStore(script)
        try await frames(store, wanted: [Self.tileA]) { $0 == ["old"] }
        let kept = store.contents(for: [Self.tileA]).ready.first

        script.answers.withLock { $0[Self.tileA] = .unchanged }
        let ended = refresh(store)
        let outcome = try await outcome(of: ended, store: store, wanted: [Self.tileA])
        XCTAssertEqual(outcome, .current)
        XCTAssertTrue(store.contents(for: [Self.tileA]).ready.first === kept)
    }

    func testATileTheSourceHasNoMoreGoes() async throws {
        let script = Script()
        script.answers.withLock { $0[Self.tileA] = .contents("old") }
        let store = makeStore(script)
        try await frames(store, wanted: [Self.tileA]) { $0 == ["old"] }

        script.answers.withLock { $0[Self.tileA] = .empty }
        let ended = refresh(store)
        try await frames(store, wanted: [Self.tileA]) { $0.isEmpty }
        let outcome = try await outcome(of: ended, store: store, wanted: [Self.tileA])
        XCTAssertEqual(outcome, .current)
        XCTAssertTrue(store.isKnownEmpty(Self.tileA))
    }

    func testATileThatCouldNotBeAskedForStaysAndTheRefreshIsIncomplete() async throws {
        let script = Script()
        script.answers.withLock { $0[Self.tileA] = .contents("old") }
        let store = makeStore(script)
        try await frames(store, wanted: [Self.tileA]) { $0 == ["old"] }

        script.answers.withLock { $0[Self.tileA] = .failure }
        let ended = refresh(store)
        let outcome = try await outcome(of: ended, store: store, wanted: [Self.tileA])
        XCTAssertEqual(outcome, .incomplete)
        XCTAssertEqual(store.contents(for: [Self.tileA]).ready.map(\.name), ["old"])
    }

    func testATileWhoseNewBytesCannotBeReadStays() async throws {
        let script = Script()
        script.answers.withLock { $0[Self.tileA] = .contents("old") }
        let store = makeStore(script)
        try await frames(store, wanted: [Self.tileA]) { $0 == ["old"] }

        script.answers.withLock { $0[Self.tileA] = .unreadable }
        let ended = refresh(store)
        let outcome = try await outcome(of: ended, store: store, wanted: [Self.tileA])
        XCTAssertEqual(outcome, .incomplete)
        XCTAssertEqual(store.contents(for: [Self.tileA]).ready.map(\.name), ["old"])
        XCTAssertFalse(store.isKnownEmpty(Self.tileA))
    }

    func testACopyTheSourceCouldNotBeAskedAboutDrawsAndIsNotCalledCurrent() async throws {
        let script = Script()
        script.answers.withLock { $0[Self.tileA] = .contents("old") }
        let store = makeStore(script)
        try await frames(store, wanted: [Self.tileA]) { $0 == ["old"] }

        script.answers.withLock { $0[Self.tileA] = .contents("copy", isConfirmed: false) }
        let ended = refresh(store)
        try await frames(store, wanted: [Self.tileA]) { $0 == ["copy"] }
        let outcome = try await outcome(of: ended, store: store, wanted: [Self.tileA])
        XCTAssertEqual(outcome, .incomplete)
    }

    func testAnEmptyTileFilledByARefreshIsNewlyFilledForOneFrame() async throws {
        let script = Script()
        let store = makeStore(script)
        let deadline = Date().addingTimeInterval(10)
        while store.isKnownEmpty(Self.tileA) == false, Date() < deadline {
            _ = store.contents(for: [Self.tileA])
            try await Task.sleep(nanoseconds: 2_000_000)
        }
        XCTAssertTrue(store.isKnownEmpty(Self.tileA))

        script.answers.withLock { $0[Self.tileA] = .contents("new") }
        _ = refresh(store)
        try await frames(store, wanted: [Self.tileA]) { $0 == ["new"] }
        XCTAssertTrue(store.isNewlyFilled(Self.tileA), "the frame that first draws it does not raise it out of the ground")
        _ = store.contents(for: [Self.tileA])
        XCTAssertFalse(store.isNewlyFilled(Self.tileA))
    }

    func testOnlyTheTilesNamedAreAskedForAgain() async throws {
        let script = Script()
        script.answers.withLock { $0 = [Self.tileA: .contents("a"), Self.tileB: .contents("b")] }
        let store = makeStore(script)
        let wanted = [Self.tileA, Self.tileB]
        try await frames(store, wanted: wanted) { $0 == ["a", "b"] }
        let loadsBefore = script.held.withLock { $0.count }

        script.answers.withLock { $0 = [Self.tileA: .contents("a2"), Self.tileB: .contents("b2")] }
        let ended = refresh(store, tiles: [Self.tileA])
        let outcome = try await outcome(of: ended, store: store, wanted: wanted)
        XCTAssertEqual(outcome, .current)
        XCTAssertEqual(store.contents(for: wanted).ready.map(\.name), ["a2", "b"])
        XCTAssertEqual(script.held.withLock { $0.count }, loadsBefore + 1)
    }

    func testTheTilesTheCameraHasLeftAreLetGoOf() async throws {
        let script = Script()
        script.answers.withLock { $0 = [Self.tileA: .contents("a"), Self.tileB: .contents("b")] }
        let store = makeStore(script)
        try await frames(store, wanted: [Self.tileA, Self.tileB]) { $0 == ["a", "b"] }
        _ = store.contents(for: [Self.tileA])
        _ = store.contents(for: [Self.tileA])

        script.answers.withLock { $0[Self.tileB] = .contents("b2") }
        let ended = refresh(store)
        _ = try await outcome(of: ended, store: store, wanted: [Self.tileA])
        XCTAssertEqual(store.residentTiles, [Self.tileA], "a tile out of the frames does not come back as it was")
        try await frames(store, wanted: [Self.tileB]) { $0 == ["b2"] }
    }

    func testARefreshWithNothingInViewEndsAtOnce() {
        let store = makeStore(Script())
        let ended = refresh(store)
        _ = store.contents(for: [])
        XCTAssertEqual(ended.withLock { $0 }, .current)
    }

    func testARefreshIsReleasedWithItsStore() {
        var store: Store? = makeStore(Script())
        let ended = refresh(store!)
        store = nil
        XCTAssertEqual(ended.withLock { $0 }, .released)
    }

    func testTwoRefreshesWaitedForTogetherAreAsBadAsTheWorse() {
        XCTAssertEqual(VersionedTileRefreshOutcome.current.joined(with: .incomplete), .incomplete)
        XCTAssertEqual(VersionedTileRefreshOutcome.incomplete.joined(with: .released), .released)
        XCTAssertEqual(VersionedTileRefreshOutcome.current.joined(with: .current), .current)
    }
}
