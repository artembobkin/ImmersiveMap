// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// What a building tile draws while models stand in for some of its
/// buildings: the runs of its indices between those models' buildings.
final class BuildingTileIndexRunsTests: XCTestCase {
    private func runs(_ ranges: [String: [Range<Int>]], count: Int, hiding models: Set<String>) -> [Range<Int>]? {
        BuildingTile.indexRuns(of: ranges, indexCount: count, hidingModels: models)
    }

    func testNothingHiddenDrawsTheTileWhole() {
        XCTAssertNil(runs(["a": [0..<30]], count: 90, hiding: []))
        XCTAssertNil(runs(["a": [0..<30]], count: 90, hiding: ["other"]), "A model of another tile changes nothing here")
        XCTAssertNil(runs([:], count: 90, hiding: ["a"]))
    }

    /// An outline and its parts name one model: they go together, apart in
    /// the indices as they are.
    func testEveryVolumeOfAModelIsCutOut() {
        let ranges = ["a": [0..<30, 60..<90], "b": [30..<60]]
        XCTAssertEqual(runs(ranges, count: 120, hiding: ["a"]), [30..<60, 90..<120])
        XCTAssertEqual(runs(ranges, count: 120, hiding: ["b"]), [0..<30, 60..<120])
        XCTAssertEqual(runs(ranges, count: 120, hiding: ["a", "b"]), [90..<120], "A building with no model always draws")
        XCTAssertEqual(runs(ranges, count: 90, hiding: ["a", "b"]), [])
    }
}
