// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import Mvt
import XCTest

/// The reading of a building tile: its tags, the volumes it raises, which
/// of them a model stands in for, and what the map's own tiles keep of
/// their buildings beside it.
final class BuildingTileParserTests: XCTestCase {
    private static let coarsest = Tile(x: 1238, y: 642, z: 11)
    private static let layered = Tile(x: 2477, y: 1285, z: 12)
    private static let block = Tile(x: 4954, y: 2570, z: 13)
    private static let merged = Tile(x: 9908, y: 5140, z: 14)
    private static let apart = Tile(x: 19816, y: 10280, z: 15)

    private func parse(_ features: [VectorTileFixture.Feature], tile: Tile = apart) throws -> ParsedBuildingTile? {
        try BuildingTileParser.forTests(settings: .day).parse(tile: tile, mvtData: BuildingTileFixture.tileData(features))
    }

    /// The style's table says at which tile zooms the edges are rounded: a
    /// zoom left out draws the box a map with no rounding draws.
    func testTheEdgesAreRoundedAtTheZoomsTheStyleNames() throws {
        let data = BuildingTileFixture.tileData([BuildingTileFixture.building(id: 1, x: 400, y: 400, size: 800, height: 40)])
        func triangles(_ details: [Int: Int], tile: Tile) throws -> Int {
            var settings = ImmersiveMapSettings.day
            settings = settings.mapTheme { $0.features.buildingEdgeDetailByTileZoom = details }
            return try XCTUnwrap(BuildingTileParser.forTests(settings: settings).parse(tile: tile, mvtData: data)).mesh.indices.count / 3
        }
        let sharp = try triangles([:], tile: Self.apart)
        XCTAssertEqual(try triangles([16: 3], tile: Self.apart), sharp)
        XCTAssertEqual(try triangles([15: 0], tile: Self.apart), sharp)
        XCTAssertGreaterThan(try triangles([15: 1], tile: Self.apart), sharp)
        XCTAssertGreaterThan(try triangles([15: 3], tile: Self.apart), try triangles([15: 1], tile: Self.apart))
    }

    func testTheTagsOfABuilding() {
        let tower = BuildingTileParser.building(of: ["kind": .string("building"), "height": .sint(355),
                                                     "min_height": .double(3.5), "model": .string("jumeirah"),
                                                     "later": .string("unknown")])
        XCTAssertEqual(tower.facts.heightMetres, 355)
        XCTAssertEqual(tower.facts.baseHeightMetres, 3.5)
        XCTAssertFalse(tower.facts.isPart)
        XCTAssertEqual(tower.modelID, "jumeirah")

        let part = BuildingTileParser.building(of: ["kind": .string("building_part"), "height": .double(12.5)])
        XCTAssertTrue(part.facts.isPart)
        XCTAssertEqual(part.facts.heightMetres, 12.5)
        XCTAssertNil(part.modelID)

        XCTAssertNil(BuildingTileParser.building(of: [:]).facts.heightMetres)
        XCTAssertNil(BuildingTileParser.building(of: ["model": .string("")]).modelID, "An empty name is no model")
    }

    /// An outline and its parts name one model, and leave the tile together.
    /// At every zoom of the buildings, and their neighbour stays.
    func testAModelTakesItsOutlineAndItsPartsAtEveryZoom() throws {
        let features = [
            BuildingTileFixture.building(id: 1, x: 400, y: 400, size: 800, height: 20, model: "tower"),
            BuildingTileFixture.building(id: 2, x: 600, y: 600, size: 200, kind: "building_part", height: 300, minHeight: 10, model: "tower"),
            BuildingTileFixture.building(id: 3, x: 1400, y: 400, size: 200, height: 30)
        ]
        for tile in [Self.coarsest, Self.layered, Self.block, Self.merged, Self.apart] {
            let parsed = try XCTUnwrap(parse(features, tile: tile))
            XCTAssertEqual(Set(parsed.mesh.modelRanges.keys), ["tower"], "zoom \(tile.z)")
            let hidden = parsed.mesh.modelRanges["tower"]!.reduce(0) { $0 + $1.count }
            XCTAssertEqual(parsed.mesh.modelRanges["tower"]!.count, 2, "The outline's volume and the part's")
            let runs = try XCTUnwrap(BuildingTile.indexRuns(of: parsed.mesh.modelRanges,
                                                            indexCount: parsed.mesh.indices.count,
                                                            hidingModels: ["tower"]))
            XCTAssertEqual(runs.reduce(0) { $0 + $1.count }, parsed.mesh.indices.count - hidden)
            // The triangles left, less the degenerate one a quarter may
            // start behind.
            let left = Set(runs.flatMap { stride(from: $0.lowerBound, to: $0.upperBound, by: 3) }
                .map { parsed.mesh.indices[$0..<$0 + 3] }
                .filter { Set($0).count == 3 }
                .flatMap { $0 }
                .map { parsed.mesh.vertices[Int($0)].buildingOrdinal })
            let anchors = left.map { parsed.mesh.buildingAnchors[Int($0)].x.rounded() }
            XCTAssertTrue(anchors.contains(1500), "The neighbour stays at zoom \(tile.z): \(anchors)")
            XCTAssertFalse(anchors.contains(800), "Nothing of the tower does")
        }
    }

    func testTheRoofsKeepEveryBuildingAModelStandsInForOrNot() throws {
        let parsed = try XCTUnwrap(parse([BuildingTileFixture.building(id: 7, height: 100, model: "tower")]))
        let roof = parsed.roofs.roof(ofLabelNaming: 7, atTilePoint: SIMD2(1200, 1200))
        XCTAssertEqual(roof, 100 * 8 * 0.5, accuracy: 0.01, "8 units a metre at zoom 16, half at 15")
    }

    func testATileWithNothingToDrawIsNone() throws {
        XCTAssertNil(try parse([]))
        let other = VectorTileFixture.layerTile(layerName: "roads", features: [BuildingTileFixture.building(id: 1)])
        XCTAssertNil(try BuildingTileParser.forTests(settings: .day).parse(tile: Self.apart, mvtData: other),
                     "Another layer is not read")
        XCTAssertThrowsError(try BuildingTileParser.forTests(settings: .day)
            .parse(tile: Self.apart, mvtData: Data([0xFF, 0xFF, 0xFF, 0xFF, 0xFF])))
    }

    /// The map's own tiles: no building of theirs from the building tiles'
    /// coarsest zoom on, raised or flat, and the house numbers of the same
    /// layer as before. Under it the footprints stay a fill.
    func testTheMapsOwnTilesKeepTheNumbersAndDropTheBuildings() throws {
        let parser = TileMvtParser.forTests(settings: .dayWithoutRelief)
        let number = VectorTileFixture.Feature(id: 2, geometry: .point(1200, 1200),
                                               properties: ["kind": "address", "addr_housenumber": "7/2"])
        func ground(_ tile: Tile, _ features: [VectorTileFixture.Feature]) throws -> (indices: Int, labels: [String]) {
            let parsed = try parser.parse(tile: tile, mvtData: BuildingTileFixture.tileData(features))
            return (parsed.drawingPolygon.indices.count, parsed.textLabels.map(\.text))
        }
        let building = BuildingTileFixture.building(id: 1)
        for tile in [Self.coarsest, Self.layered, Self.block, Self.merged, Self.apart] {
            XCTAssertEqual(try ground(tile, [building, number]).indices, try ground(tile, [number]).indices,
                           "No footprint at zoom \(tile.z)")
        }
        XCTAssertEqual(try ground(Self.apart, [building, number]).labels, ["7/2"])
        let coarse = Tile(x: 619, y: 321, z: BuildingTile.coarsestZoom - 1)
        XCTAssertGreaterThan(try ground(coarse, [building]).indices, try ground(coarse, []).indices)
    }
}
