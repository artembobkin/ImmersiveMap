// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// A label on a roof stands at the roof of the building it names, by the
/// building tile and the quarter that draw there, whichever tile the label
/// comes from, as far as that tile has risen.
final class BuildingRoofCoverageTests: XCTestCase {
    private let cell = Tile(x: 9908, y: 5140, z: 14)
    /// The cell's north-west child, and the one under it.
    private let northWest = Tile(x: 19816, y: 10280, z: 15)
    private let southWest = Tile(x: 19816, y: 10281, z: 15)

    private func placement(_ tile: Tile,
                           quarters: UInt8 = TileQuarters.all,
                           features: [VectorTileFixture.Feature]) throws -> BuildingPlacement {
        BuildingPlacement(buildingTile: try BuildingTileFixture.tile(tile, features: features),
                          placeIn: VisibleTile(tile: tile, worldWrap: 0),
                          cells: BuildingTileCells.mask(ofQuarters: quarters))
    }

    /// The cell draws its southern quarters, its north-west child its own:
    /// one building of 30 metres over the middle of each quarter, under the
    /// quarter's number, and the child's under number 10.
    private func coverage() throws -> BuildingRoofCoverage {
        var coverage = BuildingRoofCoverage()
        let buildings = (0..<4).map { quarter in
            BuildingTileFixture.building(id: UInt64(quarter + 1),
                                         x: Int32(quarter & 1) * 2048 + 512,
                                         y: Int32(quarter >> 1) * 2048 + 512,
                                         size: 1024)
        }
        coverage.add(try placement(cell, quarters: 0b1100, features: buildings), rise: 0.5)
        coverage.add(try placement(northWest, features: [BuildingTileFixture.building(id: 10, size: 2048)]), rise: 1)
        return coverage
    }

    /// 30 metres in the units of a tile of `zoom`, by the day's style: 8
    /// units a metre at zoom 16.
    private func units(_ metres: Float, zoom: Int) -> Float {
        metres * 8 * exp2f(Float(zoom - 16))
    }

    func testALabelTakesTheRoofOfTheTileThatDrawsThere() throws {
        let coverage = try coverage()
        XCTAssertEqual(coverage.roof(ofLabelNaming: 3, tile: cell, uv: SIMD2(0.25, 0.75)), units(30, zoom: 14) * 0.5,
                       accuracy: 0.01, "The cell's own quarter, half risen")
        XCTAssertEqual(coverage.roof(ofLabelNaming: 10, tile: cell, uv: SIMD2(0.25, 0.25)), units(30, zoom: 14),
                       accuracy: 0.01, "The child's roof, in the units of the label's tile")
        XCTAssertEqual(coverage.roof(ofLabelNaming: 3, tile: southWest, uv: SIMD2(0.5, 0.5)), units(30, zoom: 15) * 0.5,
                       accuracy: 0.01, "The cell's, under a label of the child it stands in for")
        XCTAssertEqual(coverage.roof(ofLabelNaming: 3, tile: Tile(x: southWest.x * 2 + 1, y: southWest.y * 2 + 1, z: 16),
                                     uv: SIMD2(0, 0)), units(30, zoom: 16) * 0.5,
                       accuracy: 0.01, "A label deeper than the buildings' tiles")
    }

    func testALabelWhereItsBuildingDoesNotDrawStaysOnTheGround() throws {
        let coverage = try coverage()
        XCTAssertEqual(coverage.roof(ofLabelNaming: 2, tile: cell, uv: SIMD2(0.75, 0.25)), 0, "A quarter nothing draws")
        XCTAssertEqual(coverage.roof(ofLabelNaming: 99, tile: cell, uv: SIMD2(0.25, 0.75)), 0, "No building")
        XCTAssertEqual(coverage.roof(ofLabelNaming: 3, tile: Tile(x: 0, y: 0, z: 15), uv: SIMD2(0.5, 0.5)), 0, "Elsewhere")
        XCTAssertEqual(BuildingRoofCoverage.none.roof(ofLabelNaming: 3, tile: cell, uv: SIMD2(0.25, 0.75)), 0)

        var flat = BuildingRoofCoverage()
        flat.add(try placement(cell, features: [BuildingTileFixture.building(id: 1)]), rise: 0)
        XCTAssertEqual(flat.roof(ofLabelNaming: 1, tile: cell, uv: SIMD2(0.3, 0.3)), 0, "A building lying flat")
        XCTAssertTrue(flat.cover(tile: cell, uv: SIMD2(0.3, 0.3)), "It stands on its ground all the same")
    }

    /// Two world copies of one tile: the higher rise, the quarters of both.
    func testTwoCopiesOfATileJoin() throws {
        var coverage = BuildingRoofCoverage()
        let features = [BuildingTileFixture.building(id: 1, x: 512, y: 512, size: 3072)]
        coverage.add(try placement(cell, quarters: 0b0001, features: features), rise: 0.25)
        coverage.add(try placement(cell, quarters: 0b1000, features: features), rise: 0.5)
        XCTAssertEqual(coverage.roof(ofLabelNaming: 1, tile: cell, uv: SIMD2(0.75, 0.75)), units(30, zoom: 14) * 0.5, accuracy: 0.01)
        XCTAssertFalse(coverage.cover(tile: cell, uv: SIMD2(0.75, 0.25)))
    }

    /// The building tiles over a map tile's ground, what its trees are
    /// cleared by.
    func testTheSourcesOverATile() throws {
        let coverage = try coverage()
        XCTAssertEqual(coverage.sources(over: cell).count, 2)
        XCTAssertEqual(coverage.sources(over: southWest).count, 1)
        XCTAssertTrue(coverage.sources(over: Tile(x: 0, y: 0, z: 15)).isEmpty)
    }
}
