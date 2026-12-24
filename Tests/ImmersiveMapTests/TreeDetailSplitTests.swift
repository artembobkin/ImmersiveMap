// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import simd
import XCTest

/// Which trees of a tile draw as their models and which as sprites
/// (`TreeDetailSplit`), and the shadow a kind lays (`TreeShadowShape`).
final class TreeDetailSplitTests: XCTestCase {
    private func tree(_ x: Float, _ y: Float, height: Float = 100) -> TreeInstance {
        TreeInstance(position: SIMD2<Float>(x, y), height: height, rotation: 0, tint: 0)
    }

    func testATreeIsNearWhileItIsTallEnoughForItsDistance() {
        let eye = SIMD3<Float>(0, 0, 50)
        // The middle of a tree 100 tall is 50 up: level with the eye.
        XCTAssertTrue(TreeDetailSplit.isNear(tree(1000, 0), eye: eye, ratio: 0.1))
        XCTAssertFalse(TreeDetailSplit.isNear(tree(1001, 0), eye: eye, ratio: 0.1))
        XCTAssertTrue(TreeDetailSplit.isNear(tree(1001, 0, height: 101), eye: eye, ratio: 0.1), "A taller tree from further")
    }

    func testTheNearTreesComeFirstAndBothKeepTheirOrder() {
        let trees = [tree(5000, 0), tree(10, 0), tree(6000, 0), tree(20, 0), tree(30, 0), tree(7000, 0)]
        var target = [TreeInstance](repeating: tree(0, 0), count: 5)
        let near = trees.withUnsafeBufferPointer { source in
            target.withUnsafeMutableBufferPointer { target in
                TreeDetailSplit.split(source, ranges: [0..<2, 3..<6], eye: SIMD3<Float>(0, 0, 50), ratio: 0.1, into: target)
            }
        }
        XCTAssertEqual(near, 3)
        XCTAssertEqual(target.map(\.position.x), [10, 20, 30, 5000, 7000], "The tree outside the ranges is left out")
    }

    func testATileWhollyOnOneSideIsNotSplit() {
        let extent = TileCoordinateSpace.tileExtent
        let heights: ClosedRange<Float> = 80...120
        let inside = SIMD3<Float>(extent / 2, extent / 2, 50)
        XCTAssertEqual(TreeDetailSplit.side(ofTileWith: heights, eye: inside, ratio: 0.001), .near)
        XCTAssertEqual(TreeDetailSplit.side(ofTileWith: heights, eye: inside, ratio: 0.1), .both)
        let away = SIMD3<Float>(-10 * extent, extent / 2, 50)
        XCTAssertEqual(TreeDetailSplit.side(ofTileWith: heights, eye: away, ratio: 0.1), .far)
        XCTAssertEqual(TreeDetailSplit.side(ofTileWith: heights, eye: away, ratio: 0.001), .near)
    }

    func testTheSidesAgreeWithEveryTreeOfTheTile() {
        let extent = TileCoordinateSpace.tileExtent
        let heights: ClosedRange<Float> = 80...120
        let corners = [tree(0, 0, height: 80), tree(extent, extent, height: 120), tree(extent, 0, height: 80), tree(0, extent, height: 120)]
        for eye in [SIMD3<Float>(-500, 300, 200), SIMD3<Float>(extent / 2, extent / 2, 900), SIMD3<Float>(3 * extent, -extent, 100)] {
            for ratio: Float in [0.005, 0.02, 0.05, 0.3] {
                let near = corners.map { TreeDetailSplit.isNear($0, eye: eye, ratio: ratio) }
                switch TreeDetailSplit.side(ofTileWith: heights, eye: eye, ratio: ratio) {
                case .near: XCTAssertEqual(near, [true, true, true, true], "\(eye) \(ratio)")
                case .far: XCTAssertEqual(near, [false, false, false, false], "\(eye) \(ratio)")
                case .both: break
                }
            }
        }
    }

    func testAShadowFallsAwayFromTheSunAsFarAsTheTreeIsTall() {
        let overhead = TreeShadowShape(lightDirection: SIMD3<Float>(0, 0, 1), radiusMetres: 3, heightMetres: 8)
        XCTAssertEqual(overhead.extent.y, 0, "Under the tree")
        let low = TreeShadowShape(lightDirection: SIMD3<Float>(1, 0, 1), radiusMetres: 3, heightMetres: 8)
        XCTAssertEqual(low.axis.x, -1, accuracy: 1e-5)
        XCTAssertEqual(low.axis.y, 0, accuracy: 1e-5)
        XCTAssertEqual(low.extent.y, 8, accuracy: 1e-4, "A sun at 45 degrees throws the top its own height away")
        let setting = TreeShadowShape(lightDirection: SIMD3<Float>(1, 0, 0), radiusMetres: 3, heightMetres: 8)
        XCTAssertEqual(setting.extent.y, 40, accuracy: 1e-3, "Never longer than a sun a fifth up the sky throws")
    }
}
