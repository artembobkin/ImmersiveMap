// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// The tiles the app gives the map itself: which addresses a new set
/// changes, and what a controller with no map answers.
final class LocalTilesTests: XCTestCase {
    private static let tileA = Tile(x: 9904, y: 5121, z: 14)
    private static let tileB = Tile(x: 9905, y: 5121, z: 14)

    private static func local(_ tile: Tile, _ text: String) -> ImmersiveMapLocalTile {
        ImmersiveMapLocalTile(z: tile.z, x: tile.x, y: tile.y, data: Data(text.utf8))
    }

    func testASetAnswersTheAddressesWhoseTileIsAnother() {
        let tiles = LocalTiles()
        XCTAssertEqual(tiles.set([Self.local(Self.tileA, "a")]), [Self.tileA])
        XCTAssertEqual(tiles.tile(Self.tileA)?.data, Data("a".utf8))
        XCTAssertTrue(LocalTile.isLocalTag(tiles.tile(Self.tileA)?.tag))
        XCTAssertFalse(LocalTile.isLocalTag("\"etag\""))

        XCTAssertEqual(Set(tiles.set([Self.local(Self.tileA, "a"), Self.local(Self.tileB, "b")])), [Self.tileB],
                       "a tile given again with the same bytes is the same tile")
        XCTAssertEqual(tiles.set([Self.local(Self.tileA, "a2")]).sorted { $0.x < $1.x }, [Self.tileA, Self.tileB],
                       "another tile at an address, and an address given no more")
        XCTAssertNil(tiles.tile(Self.tileB))
        XCTAssertEqual(tiles.set([]), [Self.tileA])
    }

    func testEveryTileGivenHasATagOfItsOwn() {
        let tiles = LocalTiles()
        _ = tiles.set([Self.local(Self.tileA, "a")])
        let first = tiles.tile(Self.tileA)?.tag
        _ = tiles.set([Self.local(Self.tileA, "b")])
        XCTAssertNotEqual(tiles.tile(Self.tileA)?.tag, first)
    }

    func testARelayReadsTheTilesOfTheControllerAttached() {
        let relay = LocalTilesRelay()
        XCTAssertNil(relay.tile(Self.tileA))
        let tiles = LocalTiles()
        _ = tiles.set([Self.local(Self.tileA, "a")])
        XCTAssertEqual(relay.setTarget(tiles), [Self.tileA], "its tiles take the place of the source's")
        XCTAssertEqual(relay.tile(Self.tileA)?.data, Data("a".utf8))
        XCTAssertEqual(relay.setTarget(tiles), [])
        XCTAssertEqual(relay.setTarget(nil), [Self.tileA], "and give it back")
        XCTAssertNil(relay.tile(Self.tileA))
    }

    func testAControllerWithNoMapKeepsTheTilesForTheMapToCome() async {
        let controller = ImmersiveMapModelTilesController()
        let outcome = await controller.setLocalTiles(models: [Self.local(Self.tileA, "a")])
        XCTAssertEqual(outcome, .incomplete)
        XCTAssertNotNil(controller.localModelTiles.tile(Self.tileA))
        let unchanged = await controller.setLocalTiles(models: [Self.local(Self.tileA, "a")])
        XCTAssertEqual(unchanged, .current, "nothing changed, so there is nothing to wait for")
        let refreshed = await controller.refresh()
        XCTAssertEqual(refreshed, .incomplete)
    }

    func testAControllerAsksItsMapForTheTilesThatChanged() async {
        let controller = ImmersiveMapModelTilesController()
        let asked = Locked<[[Tile]]>([])
        let owner = NSObject()
        controller.setChangeHandler({}, owner: owner)
        controller.setTileHandlers(refresh: { completion in completion(.current) },
                                   localTiles: { models, buildings, completion in
                                       asked.withLock { $0 = [models, buildings] }
                                       completion(.current)
                                   })
        let outcome = await controller.setLocalTiles(buildings: [Self.local(Self.tileB, "b")])
        XCTAssertEqual(outcome, .current)
        XCTAssertEqual(asked.withLock { $0 }, [[], [Self.tileB]])
        let refreshed = await controller.refresh()
        XCTAssertEqual(refreshed, .current)

        controller.clearChangeHandler(ownedBy: owner)
        let detached = await controller.refresh()
        XCTAssertEqual(detached, .incomplete)
    }
}
