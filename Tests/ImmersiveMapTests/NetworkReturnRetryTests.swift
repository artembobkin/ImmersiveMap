// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import Foundation
import XCTest

/// The network coming back: what counts as a return, who hears of it, and
/// what each loader does with the loads that failed without it.
final class NetworkReturnRetryTests: XCTestCase {
    // MARK: - The return

    func testOnlyASatisfiedPathAfterOneThatWasNotIsAReturn() {
        var change = NetworkReturn()
        XCTAssertFalse(change.update(isSatisfied: true), "The first path is where things stand")
        XCTAssertFalse(change.update(isSatisfied: true), "Wi-Fi handing over to cellular")
        XCTAssertFalse(change.update(isSatisfied: false))
        XCTAssertFalse(change.update(isSatisfied: false))
        XCTAssertTrue(change.update(isSatisfied: true))
        XCTAssertFalse(change.update(isSatisfied: true), "A return is told once")

        var startedOffline = NetworkReturn()
        XCTAssertFalse(startedOffline.update(isSatisfied: false))
        XCTAssertTrue(startedOffline.update(isSatisfied: true), "A process started offline hears of the network too")
    }

    func testObserversHearOfAReturnForAsLongAsTheyAreHeld() {
        let availability = NetworkAvailability(monitorsSystemPath: false)
        let first = Locked(0)
        let second = Locked(0)
        let firstObservation = availability.observeReturn { first.withLock { $0 += 1 } }
        var secondObservation: NetworkAvailability.Observation? = availability.observeReturn { second.withLock { $0 += 1 } }

        availability.pathChanged(isSatisfied: true)
        availability.pathChanged(isSatisfied: false)
        XCTAssertEqual(first.withLock { $0 }, 0, "Nothing has returned yet")
        availability.pathChanged(isSatisfied: true)
        XCTAssertEqual(first.withLock { $0 }, 1)
        XCTAssertEqual(second.withLock { $0 }, 1)

        secondObservation = nil
        availability.pathChanged(isSatisfied: false)
        availability.pathChanged(isSatisfied: true)
        XCTAssertEqual(first.withLock { $0 }, 2)
        XCTAssertEqual(second.withLock { $0 }, 1, "An observation let go hears nothing more")
        withExtendedLifetime((firstObservation, secondObservation)) {}
    }

    // MARK: - The map's tiles

    func testAReturnFreesTheTilesWhoseRequestNeverReachedAServer() {
        var now = Date(timeIntervalSince1970: 1_000)
        let controller = TileRetryController(policy: .default, now: { now })
        let offline = Tile(x: 1, y: 1, z: 4)
        let refused = Tile(x: 2, y: 1, z: 4)
        let unreadable = Tile(x: 3, y: 1, z: 4)
        // Offline the pause doubles with every failure.
        for _ in 0 ..< 5 {
            controller.registerFailure(for: offline, reason: .download(.network))
            now += TileRetryController.Policy.default.maxBackoff
        }
        controller.registerFailure(for: offline, reason: .download(.network))
        controller.registerFailure(for: refused, reason: .download(.server(statusCode: 503)))
        controller.registerFailure(for: unreadable, reason: .parseFailed)
        XCTAssertTrue(controller.shouldBlock(tile: offline))

        XCTAssertTrue(controller.retryNetworkFailuresNow())
        XCTAssertFalse(controller.shouldBlock(tile: offline), "Asked for at once")
        XCTAssertTrue(controller.shouldBlock(tile: refused), "A server's answer says nothing of the network")
        XCTAssertTrue(controller.shouldBlock(tile: unreadable))
        XCTAssertFalse(controller.retryNetworkFailuresNow(), "Nothing waits on the network twice")

        // A new failure starts from the base pause, not from where the old ones had grown to.
        controller.registerFailure(for: offline, reason: .download(.network))
        now += TileRetryController.Policy.default.baseBackoff
        XCTAssertFalse(controller.shouldBlock(tile: offline))
    }

    func testAReturnLeavesThePauseOfTheWholeStream() {
        let now = Date(timeIntervalSince1970: 1_000)
        let controller = TileRetryController(policy: .default, now: { now })
        controller.registerFailure(for: Tile(x: 1, y: 1, z: 4), reason: .download(.unauthorized))
        XCTAssertFalse(controller.retryNetworkFailuresNow())
        XCTAssertTrue(controller.shouldBlock(tile: Tile(x: 2, y: 1, z: 4)), "A 401 pauses every tile, network or not")
    }

    func testTheLoaderAsksForAFrameAndForTheTileWhenTheNetworkReturns() async {
        var settings = ImmersiveMapSettings.default
        settings.tiles.network.maxConcurrentFetches = 1
        let pipeline = ControlledTileLoadPipeline()
        let wakeScheduler = RecordingRetryWakeScheduler()
        let availability = NetworkAvailability(monitorsSystemPath: false)
        // A clock that stands still: the tile's pause never ends by itself.
        let fixedNow = Date(timeIntervalSince1970: 1_000)
        let loader = ImmersiveMapNeedsTile(config: settings,
                                           loadPipeline: pipeline,
                                           now: { fixedNow },
                                           retryWakeScheduler: wakeScheduler.schedule,
                                           networkAvailability: availability)
        let frames = Locked(0)
        loader.onFrameNeeded = { frames.withLock { $0 += 1 } }
        let tile = Tile(x: 1, y: 1, z: 4)

        availability.pathChanged(isSatisfied: false)
        loader.request(tiles: [tile])
        let didStart = await pipeline.waitUntilStarted(tile)
        XCTAssertTrue(didStart)
        pipeline.completeDownload(tile, result: .failure(.network))
        // The failure is in once its retry wake is armed, after the watchdog's.
        let didSchedule = await wakeScheduler.waitUntilScheduledCount(2)
        XCTAssertTrue(didSchedule)

        // Inside the pause a frame asks for nothing.
        loader.request(tiles: [tile])
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(pipeline.startCount(for: tile), 1)
        XCTAssertEqual(frames.withLock { $0 }, 0)

        availability.pathChanged(isSatisfied: true)
        XCTAssertEqual(frames.withLock { $0 }, 1, "The return asks for the frame that asks for the tile")
        loader.request(tiles: [tile])
        let didRestart = await pipeline.waitUntilStartCount(2, for: tile)
        XCTAssertTrue(didRestart)
    }

    func testAReturnWithNothingWaitingAsksForNoFrame() {
        let availability = NetworkAvailability(monitorsSystemPath: false)
        let loader = ImmersiveMapNeedsTile(config: .default,
                                           loadPipeline: ControlledTileLoadPipeline(),
                                           networkAvailability: availability)
        let frames = Locked(0)
        loader.onFrameNeeded = { frames.withLock { $0 += 1 } }
        availability.pathChanged(isSatisfied: false)
        availability.pathChanged(isSatisfied: true)
        XCTAssertEqual(frames.withLock { $0 }, 0)
    }

    // MARK: - The terrain

    func testAReturnEndsThePausesOfTheTerrainAndKeepsItsFailuresCounted() {
        var loads = GroundReliefLoadStates(maximumConcurrentLoads: 2)
        let tile = Tile(x: 5, y: 5, z: 10)
        XCTAssertFalse(loads.retryFailedNow(now: 0), "Nothing has failed")

        XCTAssertEqual(loads.start(wanted: [tile], isLoaded: { _ in false }, now: 0), [tile])
        XCTAssertFalse(loads.retryFailedNow(now: 0), "A tile on its way is not waiting")
        let first = loads.fail(tile, now: 0)
        XCTAssertEqual(first.delay, GroundReliefLoadStates.retryBaseDelay)
        XCTAssertEqual(loads.start(wanted: [tile], isLoaded: { _ in false }, now: 1), [], "Inside the pause")

        XCTAssertTrue(loads.retryFailedNow(now: 1))
        XCTAssertFalse(loads.retryFailedNow(now: 1), "Its pause is over already")
        XCTAssertEqual(loads.start(wanted: [tile], isLoaded: { _ in false }, now: 1), [tile], "Asked for at once")

        let second = loads.fail(tile, now: 1)
        XCTAssertEqual(second.delay, GroundReliefLoadStates.retryBaseDelay * 2, "The failures behind it stay counted")
        XCTAssertTrue(second.becameUnavailable)
        XCTAssertTrue(loads.retryFailedNow(now: 2))
        XCTAssertTrue(loads.isUnavailable(tile), "Unavailable until it lands, retried or not")
    }
}
