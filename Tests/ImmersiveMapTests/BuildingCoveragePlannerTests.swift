// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// The building coverage: what draws while some of the tiles a frame wants
/// are on their way. No ground draws twice, and
/// what stood on it stays until its own tile is in.
final class BuildingCoveragePlannerTests: XCTestCase {
    private let cell = Tile(x: 9908, y: 5140, z: 14)
    private var children: [Tile] { (0..<4).map { TileQuarters.child(of: cell, quarter: $0) } }

    private func visible(_ tiles: [Tile], worldWrap: Int8 = 0) -> [VisibleTile] {
        tiles.map { VisibleTile(tile: $0, worldWrap: worldWrap) }
    }

    /// The draws with `ready` on the GPU, `empty` known to hold nothing and
    /// the rest of `wanted` on its way, as squares and their quarters.
    private func placements(wanted: [VisibleTile],
                            shown: [Tile] = [],
                            ready: [Tile] = [],
                            empty: Set<Tile> = []) throws -> [VisibleTile: UInt8] {
        try placements(pieces: wanted.map { PyramidCoverage.Piece(square: $0, tile: $0) }, shown: shown, ready: ready, empty: empty)
    }

    private func placements(pieces: [PyramidCoverage.Piece],
                            shown: [Tile] = [],
                            ready: [Tile] = [],
                            empty: Set<Tile> = []) throws -> [VisibleTile: UInt8] {
        let tiles = try Dictionary(uniqueKeysWithValues: ready.map { ($0, try BuildingTileFixture.tile($0)) })
        let placements = BuildingCoveragePlanner.placements(
            wanted: pieces,
            shown: Set(visible(shown)),
            state: { tile in tiles[tile].map { .ready($0) } ?? (empty.contains(tile) ? .empty : .absent) },
            held: { tiles[$0] },
            holdsFiner: BuildingCoveragePlanner.tilesOver(ready).contains)
        return Dictionary(uniqueKeysWithValues: placements.map { ($0.placeIn, $0.quarters) })
    }

    /// Zooming in: the coarser tile keeps the quarters whose own tile is
    /// not in, and gives up the ones that are, or that hold nothing.
    func testTheCoarserTileStandsInByQuarters() throws {
        let draws = try placements(wanted: visible(children), ready: [cell, children[0]], empty: [children[1]])
        XCTAssertEqual(draws, [VisibleTile(tile: children[0], worldWrap: 0): TileQuarters.all,
                               VisibleTile(tile: cell, worldWrap: 0): 0b1100])
        XCTAssertEqual(try placements(wanted: visible(children), ready: [cell] + children).count, 4, "All in: no stand-in")
    }

    /// Zooming out: the finer tiles stay under a tile on its way.
    func testTheFinerTilesStandIn() throws {
        let draws = try placements(wanted: visible([cell]), ready: [children[1], children[2]])
        XCTAssertEqual(Set(draws.keys), Set(visible([children[1], children[2]])))
        XCTAssertEqual(try placements(wanted: visible([cell]), ready: [cell, children[1]]),
                       [VisibleTile(tile: cell, worldWrap: 0): TileQuarters.all])
        XCTAssertTrue(try placements(wanted: visible([cell]), ready: [children[1]], empty: [cell]).isEmpty,
                      "Nothing stands in for a tile with no buildings")
    }

    /// Zooming out to zoom 14 with the zoom 13 tile over it still on the
    /// GPU: the buildings on screen stay, and the coarser ones do not come
    /// in for a moment between them and the tile's own.
    func testWhatWasShownStaysUnderATileOnItsWay() throws {
        let parent = try XCTUnwrap(cell.findParentTile(atZoom: 13))
        let quarter = UInt8(1 << ((cell.y & 1) * 2 + (cell.x & 1)))

        let out = try placements(wanted: visible([cell]), shown: children, ready: [parent] + children)
        XCTAssertEqual(Set(out.keys), Set(visible(children)))
        let outUncached = try placements(wanted: visible([cell]), shown: children, ready: children)
        XCTAssertEqual(Set(outUncached.keys), Set(visible(children)), "No coarser tile is needed for it")
        let back = try placements(wanted: visible([cell]), shown: [parent], ready: [parent] + children)
        XCTAssertEqual(back, [VisibleTile(tile: parent, worldWrap: 0): quarter], "Zooming in, the coarser tile stays")
    }

    /// Zooming out by two zooms: the tiles two zooms finer stay.
    func testTilesTwoZoomsFinerStandIn() throws {
        let parent = try XCTUnwrap(cell.findParentTile(atZoom: 13))
        let draws = try placements(wanted: visible([parent]), shown: children, ready: children)
        XCTAssertEqual(Set(draws.keys), Set(visible(children)))
    }

    /// Zooming in by two zooms: the tile two zooms coarser keeps its
    /// quarter until every wanted tile in it is in, and then gives way at
    /// once. No ground is drawn twice meanwhile.
    func testATileTwoZoomsCoarserStandsInForAllOrNone() throws {
        let parent = try XCTUnwrap(cell.findParentTile(atZoom: 13))
        let quarter = UInt8(1 << ((cell.y & 1) * 2 + (cell.x & 1)))
        let standIn = [VisibleTile(tile: parent, worldWrap: 0): quarter]

        XCTAssertEqual(try placements(wanted: visible(children), shown: [parent], ready: [parent]), standIn)
        XCTAssertEqual(try placements(wanted: visible(children), shown: [parent], ready: [parent, children[0]]), standIn)
        XCTAssertEqual(Set(try placements(wanted: visible(children), shown: [parent], ready: [parent] + children).keys),
                       Set(visible(children)))
        XCTAssertEqual(try placements(wanted: visible(children), shown: [children[0]], ready: [parent, children[0]]),
                       [VisibleTile(tile: children[0], worldWrap: 0): TileQuarters.all],
                       "A tile on screen is not taken back for a neighbour on its way")
    }

    /// The same where the rings meet: one of the four is in tiles finer
    /// still, and the stand-in is over them too.
    func testAStandInCoversWantedTilesOfTwoZooms() throws {
        let parent = try XCTUnwrap(cell.findParentTile(atZoom: 13))
        let quarter = UInt8(1 << ((cell.y & 1) * 2 + (cell.x & 1)))
        let finest = (0..<4).map { TileQuarters.child(of: children[0], quarter: $0) }
        let wanted = visible(finest + children[1...])

        XCTAssertEqual(try placements(wanted: wanted, shown: [parent], ready: [parent, finest[0], children[1]]),
                       [VisibleTile(tile: parent, worldWrap: 0): quarter])
        XCTAssertEqual(Set(try placements(wanted: wanted, shown: [parent], ready: [parent] + finest + children[1...]).keys),
                       Set(wanted))
    }

    /// A coarse tile with a finer one in it: each draws its own ground, and
    /// while the coarse one is on its way what is under its quarters stays.
    func testACoarseTileDrawsTheQuartersAFinerOneLeavesIt() throws {
        let near = VisibleTile(tile: children[0]), far = VisibleTile(tile: cell)
        let pieces = [PyramidCoverage.Piece(square: near, tile: near)]
            + children[1...].map { PyramidCoverage.Piece(square: VisibleTile(tile: $0), tile: far) }
        XCTAssertEqual(try placements(pieces: pieces, ready: [cell, children[0]]), [near: TileQuarters.all, far: 0b1110])
        XCTAssertEqual(try placements(pieces: pieces, ready: [cell]), [far: TileQuarters.all], "The near tile is on its way")
        XCTAssertEqual(try placements(pieces: pieces, shown: children, ready: children),
                       Dictionary(uniqueKeysWithValues: visible(children).map { ($0, TileQuarters.all) }))

        // The tile over both is not cut finer than its quarter: it stays
        // for both, or gives way to what was on screen.
        let parent = try XCTUnwrap(cell.findParentTile(atZoom: 13))
        let quarter = UInt8(1 << ((cell.y & 1) * 2 + (cell.x & 1)))
        XCTAssertEqual(try placements(pieces: pieces, shown: [parent], ready: [parent, children[0]]),
                       [VisibleTile(tile: parent): quarter])
        XCTAssertEqual(try placements(pieces: pieces, shown: [children[0]], ready: [parent, children[0]]),
                       [near: TileQuarters.all])
    }

    /// The tiles the buildings rise in, by the camera zoom they rise from:
    /// the far ground's coarser tiles lie flat.
    func testTheCoarsestZoomThatRises() {
        XCTAssertEqual(BuildingCoveragePlanner.coarsestRaisedZoom(minimumZoom: 12), 12)
        XCTAssertEqual(BuildingCoveragePlanner.coarsestRaisedZoom(minimumZoom: 14.9), 14)
        XCTAssertEqual(BuildingCoveragePlanner.coarsestRaisedZoom(minimumZoom: 15), 15)
        XCTAssertEqual(BuildingCoveragePlanner.coarsestRaisedZoom(minimumZoom: 17), 17)
        XCTAssertEqual(BuildingCoveragePlanner.coarsestRaisedZoom(minimumZoom: .infinity), 17)
    }

    /// The draws of `placed`, each tile whole unless `quarters` says less,
    /// that stand on the ground of `ground`.
    private func onGround(_ placed: [Tile],
                          quarters: [Tile: UInt8] = [:],
                          ground: [Tile]) throws -> [VisibleTile: UInt8] {
        let placements = try placed.map { tile in
            BuildingPlacement(buildingTile: try BuildingTileFixture.tile(tile),
                              placeIn: VisibleTile(tile: tile),
                              quarters: quarters[tile] ?? TileQuarters.all)
        }
        let kept = BuildingCoveragePlanner.placements(placements, onGroundOf: visible(ground))
        return Dictionary(uniqueKeysWithValues: kept.map { ($0.placeIn, $0.quarters) })
    }

    /// A tile next to the view is placed for its models: its buildings are
    /// not drawn, and cast nothing.
    func testATileBesideTheGroundInViewDrawsNoBuilding() throws {
        let beside = Tile(x: cell.x + 1, y: cell.y, z: cell.z)
        XCTAssertEqual(try onGround([cell, beside], ground: [cell]),
                       [VisibleTile(tile: cell): TileQuarters.all])
    }

    /// A coarser tile standing in for finer ones keeps the quarters with
    /// ground in view, and gives up the quarters of the tiles beside it.
    func testAStandInKeepsTheQuartersOfTheGroundInView() throws {
        XCTAssertEqual(try onGround([cell], ground: [children[0], children[3]]),
                       [VisibleTile(tile: cell): 0b1001])
        XCTAssertEqual(try onGround([cell], quarters: [cell: 0b0011], ground: [children[0], children[3]]),
                       [VisibleTile(tile: cell): 0b0001],
                       "A quarter the stand-in does not draw is not brought back")
    }

    /// Finer tiles standing in under a wanted square are on its ground whole.
    func testFinerTilesUnderTheGroundInViewDrawWhole() throws {
        XCTAssertEqual(try onGround([children[1]], ground: [cell]),
                       [VisibleTile(tile: children[1]): TileQuarters.all])
    }

    /// A stand-in two zooms over the ground keeps the quarter the ground is in.
    func testAStandInTwoZoomsCoarserKeepsTheQuarterOverTheGround() throws {
        let fine = TileQuarters.child(of: children[2], quarter: 0)
        XCTAssertEqual(try onGround([cell], ground: [fine]),
                       [VisibleTile(tile: cell): 0b0100])
    }
}
