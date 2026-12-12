// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import ModelTileFormat
import XCTest

/// Which level of detail a frame shows, and which model tiles it draws
/// while the tiles of that level are on their way.
final class ModelTilePlannerTests: XCTestCase {
    private typealias Wanted = ModelTileRenderSubsystem.WantedTile
    private typealias Archive = ImmersiveMapSettings.ModelArchiveSettings

    /// A zoom 14 tile, its four zoom 15 tiles and the zoom 16 tiles of the
    /// first of them.
    private static let coarse = Tile(x: 9904, y: 5120, z: 14)
    private static let middle = (0..<4).map { Tile(x: 19808 + $0 % 2, y: 10240 + $0 / 2, z: 15) }
    private static let fine = (0..<4).map { Tile(x: 39616 + $0 % 2, y: 20480 + $0 / 2, z: 16) }

    private func wanted(_ tiles: [Tile], wrap: Int8 = 0) -> [Wanted] {
        tiles.map { Wanted(tile: $0, worldWrap: wrap) }
    }

    private func plan(_ wantedTiles: [Tile],
                      ready: Set<Tile> = [],
                      pending: Set<Tile> = [],
                      loaded: Set<Tile> = []) -> ModelTilePlanner.Plan {
        ModelTilePlanner.plan(wanted: wanted(wantedTiles),
                              state: { ready.contains($0) ? .ready : pending.contains($0) ? .pending : .absent },
                              holdIfLoaded: { loaded.contains($0) })
    }

    // MARK: - The level

    func testTheLevelIsTheCameraZooms() {
        let settings = ImmersiveMapSettings.day.modelArchive

        XCTAssertEqual(ModelTilePlanner.detail(atZoom: 14.5, current: nil, settings: settings), .low)
        XCTAssertEqual(ModelTilePlanner.detail(atZoom: 15, current: nil, settings: settings), .medium)
        XCTAssertEqual(ModelTilePlanner.detail(atZoom: 15.9, current: nil, settings: settings), .medium)
        XCTAssertEqual(ModelTilePlanner.detail(atZoom: 16, current: nil, settings: settings), .high)
        XCTAssertEqual(ModelTilePlanner.detail(atZoom: 19, current: nil, settings: settings), .high)
    }

    /// Below the models' zoom the level is the one that zoom shows, so its
    /// tiles are the ones loaded when the camera arrives.
    func testBelowTheMinimumZoomTheLevelIsTheOneItShows() {
        let settings = changed(ImmersiveMapSettings.day.modelArchive) {
            $0.minimumZoom = 14.5
            $0.mediumDetailZoom = 14
            $0.highDetailZoom = 16
        }

        XCTAssertEqual(ModelTilePlanner.detail(atZoom: 12, current: nil, settings: settings), .medium)
    }

    /// A camera resting on a level's zoom keeps the level it has.
    func testALevelReturnsOnlyPastTheMargin() {
        let settings = changed(ImmersiveMapSettings.day.modelArchive) {
            $0.minimumZoom = 12
            $0.mediumDetailZoom = 14
            $0.highDetailZoom = 15.5
            $0.detailSwitchMargin = 0.2
        }

        XCTAssertEqual(ModelTilePlanner.detail(atZoom: 14, current: .low, settings: settings), .medium, "Up at the zoom")
        XCTAssertEqual(ModelTilePlanner.detail(atZoom: 13.9, current: .medium, settings: settings), .medium)
        XCTAssertEqual(ModelTilePlanner.detail(atZoom: 13.79, current: .medium, settings: settings), .low)
        XCTAssertEqual(ModelTilePlanner.detail(atZoom: 15.4, current: .high, settings: settings), .high)
        XCTAssertEqual(ModelTilePlanner.detail(atZoom: 13, current: .high, settings: settings), .low, "Two levels at once")
        XCTAssertEqual(ModelTilePlanner.detail(atZoom: 16, current: .low, settings: settings), .high)
    }

    /// An archive baked without a level shows the nearest it has.
    func testAMissingLevelIsTheNearestTheArchiveHolds() {
        XCTAssertEqual(ModelTilePlanner.tileZoom(of: .low, missingZooms: []), 14)
        XCTAssertEqual(ModelTilePlanner.tileZoom(of: .medium, missingZooms: []), 15)
        XCTAssertEqual(ModelTilePlanner.tileZoom(of: .high, missingZooms: []), 16)
        XCTAssertEqual(ModelTilePlanner.tileZoom(of: .low, missingZooms: [14, 15]), 16, "An archive of zoom 16 alone")
        XCTAssertEqual(ModelTilePlanner.tileZoom(of: .medium, missingZooms: [15]), 16, "A finer one before a coarser")
        XCTAssertEqual(ModelTilePlanner.tileZoom(of: .high, missingZooms: [16]), 15)
        XCTAssertEqual(ModelTilePlanner.tileZoom(of: .high, missingZooms: [15, 16]), 14)
        XCTAssertNil(ModelTilePlanner.tileZoom(of: .medium, missingZooms: [14, 15, 16]))
    }

    // MARK: - The draws

    func testTheLoadedTilesDrawAndThePendingOnesWait() {
        let result = plan(Self.fine, ready: [Self.fine[0], Self.fine[1]], pending: [Self.fine[2]])

        XCTAssertEqual(result.drawn, wanted([Self.fine[0], Self.fine[1]]))
        XCTAssertEqual(result.waiting, [Self.fine[2]], "An empty tile holds nothing back")
    }

    /// Zooming in: the coarser tile on screen stays over all the wanted
    /// tiles under it, the loaded ones too, so no model draws twice, and
    /// no building waits, since its model is drawn.
    func testACoarserTileStandsInUntilEveryTileUnderItIsIn() {
        let waiting = plan(Self.fine, ready: [Self.fine[0]], pending: [Self.fine[1]], loaded: [Self.coarse])
        XCTAssertEqual(waiting.drawn, wanted([Self.coarse]))
        XCTAssertTrue(waiting.waiting.isEmpty)

        let arrived = plan(Self.fine, ready: [Self.fine[0], Self.fine[1]], loaded: [Self.coarse])
        XCTAssertEqual(arrived.drawn, wanted([Self.fine[0], Self.fine[1]]), "All in: the swap is one frame")
    }

    /// The nearest loaded level stands in, and only over its own ground.
    func testTheNearestCoarserTileStandsInOverItsOwnGround() {
        let other = Tile(x: 39618, y: 20480, z: 16)
        let result = plan(Self.fine + [other],
                          ready: [Self.fine[0], other],
                          pending: [Self.fine[1]],
                          loaded: [Self.middle[0]])

        XCTAssertEqual(result.drawn, wanted([Self.middle[0], other]),
                       "The loaded tile under another zoom 15 tile draws as itself")
    }

    /// Zooming in from the middle level: its tiles on screen stand in for
    /// the full ones, not the lightest tile over them, loaded as it is.
    func testTheLevelOnScreenStandsInBeforeACoarserOne() {
        let result = ModelTilePlanner.plan(wanted: wanted(Self.fine),
                                           state: { _ in .pending },
                                           holdIfLoaded: { $0 == Self.coarse || $0 == Self.middle[0] },
                                           shown: Set(wanted([Self.middle[0]])))

        XCTAssertEqual(result.drawn, wanted([Self.middle[0]]))
        XCTAssertTrue(result.waiting.isEmpty)
    }

    /// Zooming out from the full level: its tiles on screen stand in for
    /// the middle one, not the lightest tile over them.
    func testTheFinerTilesOnScreenStandInBeforeACoarserOne() {
        let result = ModelTilePlanner.plan(wanted: wanted([Self.middle[0]]),
                                           state: { _ in .pending },
                                           holdIfLoaded: { $0 == Self.coarse || Self.fine.contains($0) },
                                           shown: Set(wanted(Self.fine)))

        XCTAssertEqual(Set(result.drawn), Set(wanted(Self.fine)))
    }

    /// The coarser tile on screen stays while the tiles under it load.
    func testACoarserTileOnScreenStays() {
        let result = ModelTilePlanner.plan(wanted: wanted(Self.fine),
                                           state: { _ in .pending },
                                           holdIfLoaded: { $0 == Self.coarse || $0 == Self.middle[0] },
                                           shown: Set(wanted([Self.coarse])))

        XCTAssertEqual(result.drawn, wanted([Self.coarse]))
    }

    /// Zooming out: the finer tiles on screen stay inside a wanted tile
    /// still on its way.
    func testTheFinerTilesStandInForATileOnItsWay() {
        let result = plan([Self.coarse], pending: [Self.coarse], loaded: [Self.middle[1], Self.fine[0], Self.fine[3]])

        XCTAssertEqual(Set(result.drawn), Set(wanted([Self.middle[1], Self.fine[0], Self.fine[3]])))
        XCTAssertTrue(result.waiting.isEmpty)

        let arrived = plan([Self.coarse], ready: [Self.coarse], loaded: [Self.middle[1], Self.fine[0]])
        XCTAssertEqual(arrived.drawn, wanted([Self.coarse]))
    }

    /// A finer tile is not drawn under a loaded one over the same ground.
    func testAFinerTileIsNotDrawnUnderALoadedOne() {
        let result = plan([Self.coarse], pending: [Self.coarse], loaded: [Self.middle[0], Self.fine[0]])

        XCTAssertEqual(result.drawn, wanted([Self.middle[0]]))
    }

    /// A stand-in draws in the copy of the world its wanted tile is in.
    func testAStandInKeepsTheCopyOfTheWorld() {
        let result = ModelTilePlanner.plan(wanted: wanted([Self.fine[0]], wrap: 1),
                                           state: { _ in .pending },
                                           holdIfLoaded: { $0 == Self.coarse })

        XCTAssertEqual(result.drawn, wanted([Self.coarse], wrap: 1))
    }
}
