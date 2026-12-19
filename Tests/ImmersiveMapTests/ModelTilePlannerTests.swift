// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// Which model tiles a frame draws while the ones it wants are on their way.
final class ModelTilePlannerTests: XCTestCase {
    private typealias Wanted = VisibleTile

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

    func testTheLoadedTilesDrawAndThePendingOnesWait() {
        let result = plan(Self.fine, ready: [Self.fine[0], Self.fine[1]], pending: [Self.fine[2]])

        XCTAssertEqual(result.drawn, wanted([Self.fine[0], Self.fine[1]]))
    }

    /// Zooming in: the coarser tile on screen stays over all the wanted
    /// tiles under it, the loaded ones too, so no model draws twice.
    func testACoarserTileStandsInUntilEveryTileUnderItIsIn() {
        let waiting = plan(Self.fine, ready: [Self.fine[0]], pending: [Self.fine[1]], loaded: [Self.coarse])
        XCTAssertEqual(waiting.drawn, wanted([Self.coarse]))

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

    /// The near ring and the far one at once: each tile draws itself, and a
    /// coarser one stands in for the tiles of both zooms under it.
    func testTilesOfTwoZoomsDrawTogether() {
        let mixed = Self.fine + [Self.middle[1], Self.middle[2], Self.middle[3]]
        XCTAssertEqual(Set(plan(mixed, ready: Set(mixed)).drawn), Set(wanted(mixed)))
        XCTAssertEqual(plan(mixed, ready: Set(mixed.dropLast()), pending: [Self.middle[3]], loaded: [Self.coarse]).drawn,
                       wanted([Self.coarse]))
    }

    /// Ground whose own tile has no models shows no other zoom's.
    func testNothingStandsInForATileTheArchiveDoesNotHave() {
        XCTAssertTrue(plan([Self.middle[0]], loaded: [Self.coarse, Self.fine[0]]).drawn.isEmpty)
    }
}
