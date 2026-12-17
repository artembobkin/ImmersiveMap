// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// The corner control zones drive the camera with one thumb, and they are off
/// by default: an app turns them on. These tests guard the settings that gate
/// them: the runtime creates the zones straight from here.
@MainActor
final class CameraControlZoneSettingsTests: XCTestCase {
    func testControlZonesAreOffByDefault() {
        let controlZones = ImmersiveMapSettings.day.camera.controlZones

        XCTAssertFalse(controlZones.isPitchZoneEnabled)
        XCTAssertFalse(controlZones.isZoomZoneEnabled)
    }

    func testModifierTurnsBothZonesOn() {
        let controlZones = ImmersiveMapView().cameraControlZones().settings!.camera.controlZones

        XCTAssertTrue(controlZones.isPitchZoneEnabled)
        XCTAssertTrue(controlZones.isZoomZoneEnabled)
    }

    func testModifierTurnsBothZonesOff() {
        let controlZones = ImmersiveMapView()
            .cameraControlZones(pitch: false, zoom: false)
            .settings!
            .camera
            .controlZones

        XCTAssertFalse(controlZones.isPitchZoneEnabled)
        XCTAssertFalse(controlZones.isZoomZoneEnabled)
    }

    func testModifierCanKeepASingleZone() {
        let controlZones = ImmersiveMapView().cameraControlZones(pitch: false).settings!.camera.controlZones

        XCTAssertFalse(controlZones.isPitchZoneEnabled)
        XCTAssertTrue(controlZones.isZoomZoneEnabled)
    }

    func testZoomRangeModifierLeavesTheOmittedBoundAlone() {
        let camera = ImmersiveMapView()
            .zoomRange(minimum: 3)
            .settings!
            .camera

        XCTAssertEqual(camera.minimumZoom, 3)
        XCTAssertEqual(camera.maximumZoom, ImmersiveMapSettings.day.camera.maximumZoom)
    }

    func testPitchRangeModifierLeavesTheOmittedBoundAlone() {
        let camera = ImmersiveMapView()
            .pitchRange(minimum: 0.2)
            .settings!
            .camera

        XCTAssertEqual(camera.minimumPitch, 0.2)
        XCTAssertEqual(camera.maximumPitch, ImmersiveMapSettings.day.camera.maximumPitch)
    }

    func testBearingLimitModifierSetsAndClearsTheCap() {
        let capped = ImmersiveMapView().bearingLimit(.pi / 2).settings!.camera
        XCTAssertEqual(capped.maximumAbsoluteBearing, .pi / 2)

        let cleared = ImmersiveMapView().bearingLimit(.pi / 2).bearingLimit(nil).settings!.camera
        XCTAssertNil(cleared.maximumAbsoluteBearing)
    }

    func testTiltGestureSensitivityModifierWritesTheSetting() {
        let camera = ImmersiveMapView()
            .tiltGestureSensitivity(-3)
            .settings!
            .camera

        XCTAssertEqual(camera.tiltGestureSensitivity, -3)
    }

    func testRotationGestureSensitivityModifierWritesTheSetting() {
        let camera = ImmersiveMapView()
            .rotationGestureSensitivity(-0.6)
            .settings!
            .camera

        XCTAssertEqual(camera.rotationGestureSensitivity, -0.6)
    }

    func testDefaultRotationGestureTurnsTheMapWithTheFingers() {
        // The gesture adds its rotation (UIKit: clockwise positive) times the
        // sensitivity to the bearing, and a growing bearing turns the map
        // clockwise on the screen, so a positive default follows the fingers.
        XCTAssertGreaterThan(ImmersiveMapSettings.day.camera.rotationGestureSensitivity, 0)
    }

    func testCameraModifiersDoNotOverwriteEachOther() {
        // All of these rewrite CameraSettings, so a later one must not silently
        // undo an earlier one.
        let camera = ImmersiveMapView()
            .cameraControlZones(pitch: false)
            .zoomRange(minimum: 4, maximum: 17)
            .pitchRange(minimum: 0.1, maximum: 1.2)
            .bearingLimit(.pi / 3)
            .tiltGestureSensitivity(2.5)
            .rotationGestureSensitivity(0.8)
            .settings!
            .camera

        XCTAssertEqual(camera.minimumZoom, 4)
        XCTAssertEqual(camera.maximumZoom, 17)
        XCTAssertEqual(camera.minimumPitch, 0.1)
        XCTAssertEqual(camera.maximumPitch, 1.2)
        XCTAssertEqual(camera.maximumAbsoluteBearing, .pi / 3)
        XCTAssertEqual(camera.tiltGestureSensitivity, 2.5)
        XCTAssertEqual(camera.rotationGestureSensitivity, 0.8)
        XCTAssertTrue(camera.controlZones.isZoomZoneEnabled)
        XCTAssertFalse(camera.controlZones.isPitchZoneEnabled)
    }
}
