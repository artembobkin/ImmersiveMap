// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import simd
import XCTest

/// Which closer building tiles a view takes: the ones it falls on, a few
/// ahead of it, and no change where the camera only trembles.
final class CloserBuildingTilesTests: XCTestCase {
    private let side = Double(1 << BuildingTile.closerZoom)

    /// A square view of `size` tiles round a place in tiles, seen from over
    /// its middle.
    private func update(_ tiles: inout CloserBuildingTiles, at place: SIMD2<Double>, size: Double = 0.4, zoom: Double = 16.5, baseZoom: Int = 15) {
        let half = size / 2
        let view = [SIMD2(-half, -half), SIMD2(half, -half), SIMD2(half, half), SIMD2(-half, half)].map { (place + $0) / side }
        tiles.update(footprint: view, eye: place / side, cameraZoom: zoom, baseZoom: baseZoom)
    }

    private func tile(_ x: Int, _ y: Int) -> Tile { Tile(x: x, y: y, z: BuildingTile.closerZoom) }

    func testTheTileUnderTheViewComesFirstAndTheNextOneAheadOfIt() {
        var tiles = CloserBuildingTiles()
        update(&tiles, at: SIMD2(19300.5, 24630.5))
        XCTAssertEqual(tiles.taken.first, tile(19300, 24630))
        XCTAssertEqual(tiles.taken.count, 1 + CloserBuildingTiles.limitAhead)

        // Near the east edge and not over it: the next tile is asked for.
        var near = CloserBuildingTiles()
        update(&near, at: SIMD2(19300.75, 24630.5))
        XCTAssertEqual(Array(near.taken.prefix(2)), [tile(19300, 24630), tile(19301, 24630)])
        update(&near, at: SIMD2(19300.95, 24630.5))
        XCTAssertEqual(Set(near.taken.prefix(2)), [tile(19300, 24630), tile(19301, 24630)])
    }

    /// Crossing the edge of a map tile, 19300 being even, drops nothing of
    /// what is in view.
    func testWhatIsInViewStaysAcrossTheEdgeOfAMapTile() {
        var tiles = CloserBuildingTiles()
        for step in 0...20 {
            let x = 19299.5 + Double(step) * 0.05
            update(&tiles, at: SIMD2(x, 24630.5), size: 1.2)
            let shown = Set(tiles.taken)
            XCTAssertTrue(shown.isSuperset(of: [tile(19299, 24630), tile(19300, 24630)]), "At \(x)")
        }
    }

    func testAWideViewTakesTheNearestToTheEye() {
        var tiles = CloserBuildingTiles()
        update(&tiles, at: SIMD2(19300.5, 24630.5), size: 20)
        XCTAssertEqual(tiles.taken.count, CloserBuildingTiles.limitInView)
        let taken = tiles.taken
        update(&tiles, at: SIMD2(19300.55, 24630.45), size: 20)
        XCTAssertEqual(Set(tiles.taken), Set(taken), "A camera that trembles changes nothing")
    }

    /// Loaded a little before their zoom, drawn from it on, and kept drawn
    /// as far back out.
    func testTheyAreLoadedBeforeTheyAreShown() {
        var tiles = CloserBuildingTiles()
        let place = SIMD2(19300.5, 24630.5)
        update(&tiles, at: place, zoom: 15.7)
        XCTAssertTrue(tiles.taken.isEmpty)
        update(&tiles, at: place, zoom: 15.8)
        XCTAssertFalse(tiles.taken.isEmpty)
        XCTAssertFalse(tiles.areShown)
        update(&tiles, at: place, zoom: 16)
        XCTAssertTrue(tiles.areShown)
        update(&tiles, at: place, zoom: 15.8)
        XCTAssertTrue(tiles.areShown)
        update(&tiles, at: place, zoom: 15.7)
        XCTAssertFalse(tiles.areShown)
        update(&tiles, at: place, baseZoom: 14)
        XCTAssertTrue(tiles.taken.isEmpty, "The ground there is not in yet")
    }

    func testTheGapToTheView() {
        let view = [SIMD2(0.0, 0.0), SIMD2(2.0, 0.0), SIMD2(0.0, 2.0)]
        XCTAssertLessThanOrEqual(CloserBuildingTiles.gap(between: SIMD2(0.5, 0.5), and: view), 0)
        XCTAssertEqual(CloserBuildingTiles.gap(between: SIMD2(3, 0), and: view), 1, accuracy: 1e-9)
        XCTAssertEqual(CloserBuildingTiles.gap(between: SIMD2(2, 2), and: view), 2.squareRoot(), accuracy: 1e-9)
        XCTAssertEqual(CloserBuildingTiles.nearestPoint(of: view, to: SIMD2(0.5, 0.5)), SIMD2(0.5, 0.5))
        XCTAssertEqual(CloserBuildingTiles.nearestPoint(of: view, to: SIMD2(1, -3)), SIMD2(1, 0))
    }
}
