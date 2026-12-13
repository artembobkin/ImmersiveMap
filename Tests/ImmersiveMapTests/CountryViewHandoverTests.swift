// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// The country view arrives as one change: the land cover and the biomes
/// fade out over zoom 6.7 to 7.1, and inside that fade the roads of the
/// day's file switch from the highway yellow under its veil to their own
/// asphalt, at once.
final class CountryViewHandoverTests: XCTestCase {
    func testTheRoadsSwitchWhileTheLandCoverFades() {
        let fade = ProtomapsBasemapDefaultMapStyle.landcoverZoomFade
        XCTAssertEqual(fade.alpha(atZoom: 6.7), 1, accuracy: 1e-6)
        XCTAssertEqual(fade.alpha(atZoom: 7.1), 0, accuracy: 1e-6)
        let roads = ProtomapsBasemapTheme.day.layers.roads
        for road in [roads.motorway, roads.trunk, roads.primary, roads.secondary, roads.tertiary] {
            XCTAssertEqual(road.interpolation, .step)
            XCTAssertEqual(road.stops.count, 2)
            let atSwitch = fade.alpha(atZoom: road.stops[1].zoom)
            XCTAssertTrue(atSwitch > 0 && atSwitch < 1, "the roads switch inside the cover's fade")
            XCTAssertLessThan(road.country.w, 1)
            XCTAssertEqual(road.streets.w, 1)
        }
    }

    /// A colour worked out of two runs each by its own stops, then moves
    /// the first toward the second.
    func testABlendedColourFollowsBothCurves() {
        let color = ImmersiveMapPaletteColor([0: [0, 0, 0, 1]],
                                             blend: .init(toward: .init([0: [1, 1, 1, 1], 7: [0, 1, 0, 1]], interpolation: .step),
                                                          amount: 0.5))
        XCTAssertEqual(color.resolved(atZoom: 3), SIMD4<Float>(0.5, 0.5, 0.5, 1))
        XCTAssertEqual(color.resolved(atZoom: 7), SIMD4<Float>(0, 0.5, 0, 1))
        XCTAssertTrue(color.isOpaque)
    }
}
