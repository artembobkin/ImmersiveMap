// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
#if canImport(MvtTestSupport)
import MvtTestSupport
#endif
import XCTest

/// A label standing on a roof: the metres its source wrote on it, from the
/// feature to the point the frame projects, and how far the roofs of a
/// frame have risen.
final class BuildingRoofLabelTests: XCTestCase {
    private let tile = Tile(x: 19816, y: 10280, z: 15)

    /// The roof sits after the tile slot, in the layout the prepared tile
    /// format writes.
    func testTheRoofKeepsThePointInputLayout() {
        XCTAssertEqual(MemoryLayout<TilePointInput>.stride, 48)
        XCTAssertEqual(MemoryLayout<TilePointInput>.offset(of: \.roofMetres), 36)
    }

    /// A house number with a roof on it stands that high, and one without
    /// stands on the ground.
    func testAHouseNumberTakesTheRoofItsSourceWrote() throws {
        func number(_ id: UInt64, _ text: String, roof: String?) -> VectorTileFixture.Feature {
            var properties = ["kind": "address", "addr_housenumber": text]
            properties["roof_height"] = roof
            return VectorTileFixture.Feature(id: id, geometry: .point(Int32(id) * 800, 1200), properties: properties)
        }
        let parsed = try TileMvtParser.forTests(settings: .dayWithoutRelief)
            .parse(tile: tile, mvtData: BuildingTileFixture.tileData([number(1, "7/2", roof: "24"), number(2, "9/1", roof: nil)]))
        let roofs = Dictionary(uniqueKeysWithValues: parsed.textLabels.map { ($0.text, $0.roofMetres) })
        XCTAssertEqual(roofs, ["7/2": 24, "9/1": 0])
    }

    /// The roofs over a tile are the ones of the tile drawn there, a coarser
    /// or a finer one standing in as well, and none where nothing stands.
    func testTheRiseOverATileIsThatOfTheBuildingsDrawnThere() {
        let place = VisibleTile(tile: tile)
        var state = BuildingFrameState()
        XCTAssertEqual(state.rise(over: place.tile), 0)
        state.rises[place] = 0.5
        XCTAssertEqual(state.rise(over: place.tile), 0.5)
        XCTAssertEqual(state.rise(over: TileQuarters.child(of: tile, quarter: 2)), 0.5)
    }
}
