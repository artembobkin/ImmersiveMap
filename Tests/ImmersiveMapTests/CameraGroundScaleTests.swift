// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import CoreGraphics
@testable import ImmersiveMap
import XCTest

/// The scale of the ground at the camera's centre and the positions that
/// fit a distance or a region into the view, which an app would otherwise
/// work out from the camera's internals.
final class CameraGroundScaleTests: XCTestCase {
    private let radiusScale = ImmersiveMapSettings.day.presentation.globeRadiusScale

    func testScaleAtAWholeZoomIsTheViewOfTheEyeOverTheGround() {
        // What an app computed by hand: the eye's distance at zoom 0 seen
        // through the field of view, halved by each zoom.
        let latitude = 55.75 * Double.pi / 180
        let eyeMetresAtZoomZero = 40_075_016.686 * cos(latitude) / (2 * .pi * 0.14)
        let viewHeightMetresAtZoomZero = 2 * tan(.pi / 8) * eyeMetresAtZoomZero

        let scale = ImmersiveMapCameraPosition.metersPerPoint(zoom: 10, latitudeDegrees: 55.75, viewHeight: 800)

        // The render camera's field of view is a Float, so the two agree
        // to its precision.
        XCTAssertEqual(scale, viewHeightMetresAtZoomZero / 1024 / 800, accuracy: 1e-5)
    }

    func testScaleFallsWithTheZoomWithoutAStep() {
        var previous = ImmersiveMapCameraPosition.metersPerPoint(zoom: 0, latitudeDegrees: 30, viewHeight: 600)
        for step in 1...400 {
            let zoom = Double(step) * 0.05
            let scale = ImmersiveMapCameraPosition.metersPerPoint(zoom: zoom, latitudeDegrees: 30, viewHeight: 600)
            XCTAssertLessThan(scale, previous, "zoom \(zoom)")
            XCTAssertGreaterThan(scale, previous * 0.95, "zoom \(zoom)")
            previous = scale
        }
    }

    func testConstantZoomSpeedGivesConstantMagnificationAcrossLevelBoundaries() {
        func scale(_ zoom: Double) -> Double {
            ImmersiveMapCameraPosition.metersPerPoint(zoom: zoom, latitudeDegrees: 37, viewHeight: 844)
        }
        let step = 1.93 / 60
        for level in 1...19 {
            let z = Double(level)
            XCTAssertEqual(scale(z - step) / scale(z), exp2(step), accuracy: 1e-12)
            XCTAssertEqual(scale(z) / scale(z + step), exp2(step), accuracy: 1e-12)
        }
    }

    func testZoomOfAScaleIsTheInverseOfTheScaleOfAZoom() throws {
        for zoom in [0.0, 0.3, 1.0, 4.999, 7.5, 12.25, 17.0, 19.9] {
            for latitude in [-70.0, 0.0, 46.5] {
                let scale = ImmersiveMapCameraPosition.metersPerPoint(zoom: zoom, latitudeDegrees: latitude, viewHeight: 844)
                let back = try XCTUnwrap(ImmersiveMapCameraPosition.zoom(metersPerPoint: scale,
                                                                         latitudeDegrees: latitude,
                                                                         viewHeight: 844))
                XCTAssertEqual(back, zoom, accuracy: 1e-9)
            }
        }
    }

    func testScaleFollowsTheGlobeRadiusScale() {
        let base = ImmersiveMapCameraPosition.metersPerPoint(zoom: 9, latitudeDegrees: 10, viewHeight: 500)
        let doubled = ImmersiveMapCameraPosition.metersPerPoint(zoom: 9,
                                                                latitudeDegrees: 10,
                                                                viewHeight: 500,
                                                                globeRadiusScale: radiusScale * 2)
        XCTAssertEqual(doubled, base / 2, accuracy: base * 1e-12)
    }

    func testTheGlobeHasThePlanesScaleOnceItsCameraHasMovedIn() {
        let latitude = 60 * Double.pi / 180
        func scale(zoom: Double, transition: Float) -> Double {
            CameraGroundScale.metresPerPoint(zoom: zoom,
                                             latitude: latitude,
                                             viewHeight: 700,
                                             globeRadiusScale: radiusScale,
                                             transition: transition)
        }
        XCTAssertEqual(scale(zoom: 5, transition: 0), scale(zoom: 5, transition: 1), accuracy: 1e-6)
        XCTAssertGreaterThan(scale(zoom: 2, transition: 0), scale(zoom: 2, transition: 1) * 1.5,
                             "Below the move-in the globe shows more ground away from the equator")
    }

    func testNoZoomForAScaleOrAViewThatIsNotPositive() {
        XCTAssertNil(ImmersiveMapCameraPosition.zoom(metersPerPoint: 0, latitudeDegrees: 0, viewHeight: 500))
        XCTAssertNil(ImmersiveMapCameraPosition.zoom(metersPerPoint: 1, latitudeDegrees: 0, viewHeight: 0))
    }

    // MARK: - Fitting

    func testACircleFitsTheShorterSideOfTheView() throws {
        let center = GeoCoordinate(latitude: 46.5, longitude: 11.8)
        let position = try XCTUnwrap(ImmersiveMapCameraPosition.fitting(center: center,
                                                                        radiusMeters: 60,
                                                                        viewSize: CGSize(width: 390, height: 844)))

        XCTAssertEqual(position.latitudeDegrees, 46.5)
        XCTAssertEqual(position.longitudeDegrees, 11.8)
        let scale = ImmersiveMapCameraPosition.metersPerPoint(zoom: position.zoom, latitudeDegrees: 46.5, viewHeight: 844)
        XCTAssertEqual(scale * 390, 120, accuracy: 1e-6, "The circle's diameter spans the view's width")
    }

    func testAPaddingLeavesTheCircleLessOfTheView() throws {
        let center = GeoCoordinate(latitude: 0, longitude: 0)
        let size = CGSize(width: 400, height: 800)
        let whole = try XCTUnwrap(ImmersiveMapCameraPosition.fitting(center: center, radiusMeters: 500, viewSize: size))
        let padded = try XCTUnwrap(ImmersiveMapCameraPosition.fitting(
            center: center,
            radiusMeters: 500,
            viewSize: size,
            padding: ImmersiveMapCameraPadding(left: 100, right: 100)))

        let scale = ImmersiveMapCameraPosition.metersPerPoint(zoom: padded.zoom, latitudeDegrees: 0, viewHeight: 800)
        XCTAssertEqual(scale * 200, 1000, accuracy: 1e-6)
        XCTAssertLessThan(padded.zoom, whole.zoom)
        XCTAssertNil(ImmersiveMapCameraPosition.fitting(center: center,
                                                        radiusMeters: 500,
                                                        viewSize: size,
                                                        padding: ImmersiveMapCameraPadding(left: 300, right: 300)))
    }

    func testARegionFitsTheSideItIsTightOn() throws {
        // Two degrees wide and a fifth of a degree tall at the equator: the
        // width decides in a square view.
        let position = try XCTUnwrap(ImmersiveMapCameraPosition.fitting(
            southWest: GeoCoordinate(latitude: -0.1, longitude: 10),
            northEast: GeoCoordinate(latitude: 0.1, longitude: 12),
            viewSize: CGSize(width: 600, height: 600)))

        XCTAssertEqual(position.latitudeDegrees, 0, accuracy: 1e-9)
        XCTAssertEqual(position.longitudeDegrees, 11, accuracy: 1e-9)
        let scale = ImmersiveMapCameraPosition.metersPerPoint(zoom: position.zoom, latitudeDegrees: 0, viewHeight: 600)
        XCTAssertEqual(scale * 600, 40_075_016.686 * 2 / 360, accuracy: 1e-3)
    }

    func testATurnedCameraFitsTheTurnedRegion() throws {
        let southWest = GeoCoordinate(latitude: -0.1, longitude: 10)
        let northEast = GeoCoordinate(latitude: 0.1, longitude: 12)
        let wide = CGSize(width: 1000, height: 100)
        let northUp = try XCTUnwrap(ImmersiveMapCameraPosition.fitting(southWest: southWest, northEast: northEast, viewSize: wide))
        let turned = try XCTUnwrap(ImmersiveMapCameraPosition.fitting(southWest: southWest,
                                                                      northEast: northEast,
                                                                      viewSize: wide,
                                                                      bearing: .pi / 2))

        XCTAssertLessThan(turned.zoom, northUp.zoom - 2, "The region's long side now runs down the short side of the view")
    }

    func testARegionAcrossTheAntimeridianIsCentredOnIt() throws {
        let position = try XCTUnwrap(ImmersiveMapCameraPosition.fitting(
            southWest: GeoCoordinate(latitude: -5, longitude: 170),
            northEast: GeoCoordinate(latitude: 5, longitude: -170),
            viewSize: CGSize(width: 500, height: 500)))

        XCTAssertEqual(abs(position.longitudeDegrees), 180, accuracy: 1e-9)
        let scale = ImmersiveMapCameraPosition.metersPerPoint(zoom: position.zoom, latitudeDegrees: 0, viewHeight: 500)
        XCTAssertEqual(scale * 500, 40_075_016.686 * 20 / 360, accuracy: 1)
    }
}
