// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import simd
import XCTest

/// Which tiles the label working set takes by their distance.
final class LabelTileReachTests: XCTestCase {
    /// A depth that grows to the north (y) and falls with the height (z),
    /// as a tilted camera's does: w = 1 + 0.5y - 0.25z.
    private let reach = LabelTileReach(cameraMatrix: simd_float4x4(columns: (SIMD4<Float>(1, 0, 0, 0),
                                                                            SIMD4<Float>(0, 1, 0, 0.5),
                                                                            SIMD4<Float>(0, 0, 1, -0.25),
                                                                            SIMD4<Float>(0, 0, 0, 1))),
                                       maximumDepth: 2)
    private let wholeTile = SIMD4<Float>(0, 0, 1, 1)

    func testATileIsAsDeepAsItsNearestEdge() {
        let origin = FlatTileOriginData(panRelativeOrigin: SIMD2<Float>(-3, 4), size: 2)
        XCTAssertEqual(reach.nearestDepth(origin: origin, uvBounds: wholeTile, heights: 0 ... 0), 3, accuracy: 1e-5)
    }

    func testARoofBringsATileNearer() {
        let origin = FlatTileOriginData(panRelativeOrigin: SIMD2<Float>(-3, 4), size: 2)
        XCTAssertEqual(reach.nearestDepth(origin: origin, uvBounds: wholeTile, heights: 0 ... 4), 2, accuracy: 1e-5)
    }

    /// v grows from the north edge, so a road past v 1 runs south.
    func testARoadPastTheEdgeBringsATileNearer() {
        let origin = FlatTileOriginData(panRelativeOrigin: SIMD2<Float>(-3, 4), size: 2)
        XCTAssertEqual(reach.nearestDepth(origin: origin, uvBounds: SIMD4<Float>(0, 0, 1, 1.5), heights: 0 ... 0),
                       2.5, accuracy: 1e-5)
    }

    func testATileJoinsInReachAndLeavesPastItOnceDark() {
        XCTAssertTrue(reach.keeps(nearestDepth: 2, isInSet: false, hasLitLabels: false))
        XCTAssertFalse(reach.keeps(nearestDepth: 2.2, isInSet: false, hasLitLabels: false))
        XCTAssertTrue(reach.keeps(nearestDepth: 2.2, isInSet: true, hasLitLabels: false))
        XCTAssertFalse(reach.keeps(nearestDepth: 3, isInSet: true, hasLitLabels: false))
        XCTAssertTrue(reach.keeps(nearestDepth: 3, isInSet: true, hasLitLabels: true))
    }
}
