// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// The country view arrives as one change: the land cover and the biomes
/// fade out over zoom 6.7 to 7.1, and inside that fade the roads switch from
/// the globe's highway yellow under its veil to their own look, at once.
final class CountryViewHandoverTests: XCTestCase {
    private let style = ProtomapsBasemapDefaultMapStyle(theme: .day)

    func testTheRoadsSwitchWhileTheLandCoverFades() throws {
        let fade = ProtomapsBasemapDefaultMapStyle.landcoverZoomFade
        let switchZoom = ProtomapsBasemapDefaultMapStyle.roadLookSwitchZoom
        XCTAssertEqual(fade.alpha(atZoom: 6.7), 1, accuracy: 1e-6)
        XCTAssertEqual(fade.alpha(atZoom: 7.1), 0, accuracy: 1e-6)
        let atSwitch = fade.alpha(atZoom: Double(switchZoom))
        XCTAssertTrue(atSwitch > 0 && atSwitch < 1, "the roads switch inside the cover's fade")

        let road = style.overviewRoadStyle(.init(fillKey: 60, priority: 1),
                                           roadClass: .motorway,
                                           name: "",
                                           tileZoom: 7,
                                           tunnel: false)
        let pass = try XCTUnwrap(road.lineStyle?.pass ?? road.roadStyle?.fill)
        let color = style.palette[pass.color]
        XCTAssertEqual(color.globeLookUntilZoom, switchZoom)
        XCTAssertNotNil(color.globeColor, "the road wears the globe's highway yellow up to the switch")
        XCTAssertLessThan(color.globeAlpha, 1, "and its veil, which stays translucent until it switches")
    }

    /// A colour that switches its look at a zoom wears the globe's look
    /// below it and its own from it, on either surface and with no blend.
    func testThePaletteSwitchesTheLookAtTheZoom() {
        let color = ImmersiveMapPaletteColor(SIMD4<Float>(0.5, 0.5, 0.5, 1),
                                             globeColor: SIMD3<Float>(1, 0.8, 0.3),
                                             globeAlpha: 0.6,
                                             globeLookUntilZoom: 7)
        for handover: Float in [0, 0.5, 1] {
            let below = color.resolved(handover: handover, cameraZoom: 6.9)
            XCTAssertEqual(below, SIMD4<Float>(1, 0.8, 0.3, 0.6))
            let above = color.resolved(handover: handover, cameraZoom: 7)
            XCTAssertEqual(above, SIMD4<Float>(0.5, 0.5, 0.5, 1))
        }

        let plain = ImmersiveMapPaletteColor(SIMD4<Float>(0.5, 0.5, 0.5, 1),
                                             globeColor: SIMD3<Float>(1, 0.8, 0.3),
                                             globeAlpha: 0.6)
        XCTAssertEqual(plain.resolved(handover: 0, cameraZoom: 12), SIMD4<Float>(1, 0.8, 0.3, 0.6))
        XCTAssertEqual(plain.resolved(handover: 1, cameraZoom: 2), SIMD4<Float>(0.5, 0.5, 0.5, 1))
    }
}
