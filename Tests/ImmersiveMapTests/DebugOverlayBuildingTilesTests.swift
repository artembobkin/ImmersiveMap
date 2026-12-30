// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
@testable import ImmersiveMapDebug
import XCTest

/// The debug panel's building tiles: the summary and the cards.
final class DebugOverlayBuildingTilesTests: XCTestCase {
    private typealias Row = DebugOverlayBuildingTiles.Row

    private let near = Row(tile: Tile(x: 4823, y: 6159, z: 14), state: .drawn, quarters: 4,
                           buildingTriangles: 3_000, modelTriangles: 1_000, models: 2, bytes: 1_048_576)
    private let far = Row(tile: Tile(x: 2411, y: 3079, z: 13), state: .drawn, quarters: 3, buildingTriangles: 2_000)
    private let beside = Row(tile: Tile(x: 4822, y: 6159, z: 14), state: .beside, quarters: 4, modelTriangles: 500)
    private let loading = Row(tile: Tile(x: 1205, y: 1539, z: 12), state: .loading)

    private func tiles(_ rows: [Row]) -> DebugOverlayBuildingTiles {
        DebugOverlayBuildingTiles(rows: DebugOverlayBuildingTiles.ordered(rows),
                                  coverage: DebugOverlayTileCoverage(placements: [], footprint: [], center: .zero, eye: nil))
    }

    func testTheSummaryCountsTheTilesInView() {
        let lines = tiles([loading, beside, far, near]).lines
        XCTAssertEqual(lines.prefix(5), ["triangles:6.0k", "buildings:5.0k", "models:1.0k",
                                         "z14: 1 tiles, 4.0k tri", "z13: 1 tiles, 2.0k tri"])
        XCTAssertTrue(lines.contains("beside the view:1"))
    }

    func testTheCardsAreTheDrawnFirstAndSayTheQuarters() {
        let cards = DebugOverlayTileCard.buildingCards(for: tiles([loading, beside, far, near]))
        XCTAssertEqual(cards.map(\.statusText), ["drawn", "drawn 3/4", "loading", "beside the view"])
        XCTAssertEqual(cards[0].stagesText, "4.0k tri · bld 3.0k · mdl 1.0k")
        XCTAssertEqual(cards[1].progress, 0.5, accuracy: 1e-9, "Half of the heaviest tile")
    }
}
