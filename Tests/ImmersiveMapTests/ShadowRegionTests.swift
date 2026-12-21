// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import simd
import XCTest

final class ShadowRegionTests: XCTestCase {
    private var model: StaticModelCasterKey {
        StaticModelCasterKey(tile: ObjectIdentifier(self), worldWrap: 0)
    }

    func testRemovalClearsThePreviousTexelsWithFlippedYAndMargin() throws {
        var before = ShadowFootprints()
        XCTAssertTrue(before.add(.models(model), matrix: matrix_identity_float4x4,
                                 minimum: SIMD3(-0.75, 0.25, -20), maximum: SIMD3(-0.5, 0.5, 30)))
        let after = ShadowFootprints()
        guard case .region(let region) = after.change(from: before, side: 256) else {
            return XCTFail("A removal clears its old depth")
        }
        let rect = region.scissor
        XCTAssertEqual(rect.x, 30)
        XCTAssertEqual(rect.y, 62)
        XCTAssertEqual(rect.width, 36)
        XCTAssertEqual(rect.height, 36)
        let clip = region.clip(matrix_identity_float4x4)
        XCTAssertTrue(clip.intersects(minimum: SIMD3(-0.7, 0.3, 0), maximum: SIMD3(-0.6, 0.4, 1)))
        XCTAssertFalse(clip.intersects(minimum: SIMD3(-0.7, -0.3, 0), maximum: SIMD3(-0.6, -0.2, 1)))
    }

    func testRiseIncludesOldAndNewDepthEvenWithANegativeAxis() {
        var before = ShadowFootprints()
        var after = ShadowFootprints()
        var higher = model
        higher.riseStep = 0.5
        var transform = matrix_identity_float4x4
        transform.columns.2.x = -0.5
        let box = SIMD3<Float>(0.1, 0.05, 1)
        XCTAssertTrue(before.add(.models(model), matrix: transform, minimum: .zero, maximum: box))
        transform.columns.3.x = 0.8
        XCTAssertTrue(after.add(.models(higher), matrix: transform, minimum: .zero, maximum: box))
        guard case .region(let region) = after.change(from: before, side: 512) else {
            return XCTFail("The two positions take one narrow band")
        }
        XCTAssertLessThan(region.minimum.x, -0.5)
        XCTAssertGreaterThan(region.maximum.x, 0.9)
        XCTAssertLessThan(region.scissor.height, 20)
    }

    func testHidingABuildingTouchesOnlyItsOwnFootprint() {
        var before = ShadowFootprints()
        let key = ShadowMapReuseController.CasterKey(tile: ObjectIdentifier(self),
                                                     placeIn: Tile(x: 10, y: 10, z: 14), worldWrap: 0)
        XCTAssertTrue(before.add(.buildings(key), matrix: matrix_identity_float4x4,
                                 minimum: SIMD3(repeating: -1), maximum: SIMD3(repeating: 1)))
        var after = before
        XCTAssertTrue(after.add(.hidden(key, "roof"), matrix: matrix_identity_float4x4,
                                minimum: .zero, maximum: SIMD3(repeating: 0.125)))
        for change in [after.change(from: before, side: 256), before.change(from: after, side: 256)] {
            guard case .region(let region) = change else { return XCTFail("Only one roof changed") }
            XCTAssertEqual(region.scissor.width, 20)
            XCTAssertEqual(region.scissor.height, 20)
        }
        guard case .full = before.change(from: ShadowFootprints(), side: 256) else {
            return XCTFail("A large change should clear the whole window")
        }
    }

    func testChangesOutsideThisWindowNeedNoRenderAndInvalidBoundsFailClosed() {
        var state = ShadowFootprints()
        XCTAssertTrue(state.add(.models(model), matrix: matrix_identity_float4x4,
                                minimum: SIMD3(-4, 0, 0), maximum: SIMD3(-2, 1, 1)))
        guard case .unchanged = state.change(from: ShadowFootprints(), side: 256) else {
            return XCTFail("The other window can still draw this caster")
        }
        XCTAssertFalse(state.add(.models(model), matrix: matrix_identity_float4x4,
                                 minimum: SIMD3(repeating: .nan), maximum: SIMD3(repeating: 1)))
        var perspective = matrix_identity_float4x4
        perspective.columns.2.w = -1
        XCTAssertFalse(state.add(.models(model), matrix: perspective,
                                 minimum: .zero, maximum: SIMD3(repeating: 1)))
    }
}
