// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

final class CameraFlightSplineTests: XCTestCase {
    private let settings = ImmersiveMapSettings.day.camera

    private func state(_ position: ImmersiveMapCameraPosition) -> ImmersiveMapCameraState {
        ImmersiveMapCameraState(cameraPosition: position, cameraSettings: settings)
    }

    func testSingleFlightCarriesVelocityThroughARightAngleAtAnUnevenTime() throws {
        let start = state(.init(latitudeDegrees: 0, longitudeDegrees: 0, zoom: 9, bearing: -0.2, pitch: 0))
        let corner = ImmersiveMapCameraPosition(latitudeDegrees: 0, longitudeDegrees: 1, zoom: 10, pitch: 0.1)
        let end = state(.init(latitudeDegrees: 3, longitudeDegrees: 1, zoom: 13, bearing: 0.6, pitch: 0.4))
        let options = CameraFlightOptions(duration: 4, passingThrough: [.init(at: 1, position: corner)])
        let spline = try XCTUnwrap(CameraFlightSpline(from: start, to: end, options: options, settings: settings))
        let animator = CameraFlightAnimator()
        XCTAssertTrue(animator.start(from: start, to: end, duration: options.duration,
                                     routeStyle: .mercatorShortestPath, altitudeStyle: .direct,
                                     spline: spline, currentTime: 100))
        let dt = 0.001
        let before = try XCTUnwrap(animator.advance(currentTime: 101 - dt)).cameraState
        let at = try XCTUnwrap(animator.advance(currentTime: 101)).cameraState
        let after = try XCTUnwrap(animator.advance(currentTime: 101 + dt)).cameraState
        XCTAssertEqual(at, state(corner))
        let incoming = (at.centerWorldMercator - before.centerWorldMercator) / dt
        let outgoing = (after.centerWorldMercator - at.centerWorldMercator) / dt
        XCTAssertGreaterThan(incoming.x, 0.001)
        XCTAssertLessThan(incoming.y, -0.001)
        XCTAssertEqual(incoming.x, outgoing.x, accuracy: 1e-5)
        XCTAssertEqual(incoming.y, outgoing.y, accuracy: 1e-5)
        for sign in [-1.0, 1.0] {
            let sample = sign < 0 ? before : after
            XCTAssertEqual((sample.zoom - at.zoom) / (dt * sign), 1, accuracy: 0.002)
            XCTAssertEqual(Double(sample.bearing - at.bearing) / (dt * sign), 0.2, accuracy: 0.001)
            XCTAssertEqual(Double(sample.pitch - at.pitch) / (dt * sign), 0.1, accuracy: 0.001)
        }
        XCTAssertTrue(animator.isActive)
        let finish = try XCTUnwrap(animator.advance(currentTime: 104.2))
        XCTAssertTrue(finish.didFinish)
        XCTAssertEqual(finish.cameraState, end)
        XCTAssertFalse(animator.isActive)
    }

    func testCrossesTheDateLineAndNorthWithoutSpinningOrOvershootingZoom() throws {
        let start = state(.init(latitudeDegrees: 0, longitudeDegrees: 178, zoom: 10, bearing: -0.3))
        let middle = ImmersiveMapCameraPosition(latitudeDegrees: 0, longitudeDegrees: -180, zoom: 14)
        let end = state(.init(latitudeDegrees: 0, longitudeDegrees: -178, zoom: 8, bearing: 0.3))
        let options = CameraFlightOptions(duration: 4, passingThrough: [.init(at: 2, position: middle)])
        let spline = try XCTUnwrap(CameraFlightSpline(from: start, to: end, options: options, settings: settings))
        for frame in 0...240 {
            let p = spline.state(at: Double(frame) / 60).cameraPosition()
            XCTAssertGreaterThanOrEqual(abs(p.longitudeDegrees), 177.99999)
            XCTAssertLessThan(abs(p.bearing), 0.301)
            XCTAssertTrue((8...14).contains(p.zoom))
        }
    }

    func testRejectsInvalidTimesAndCoordinatesWithoutMovingValidKeys() {
        let point = CameraFlightOptions.Waypoint(at: 1, position: .default)
        let options = CameraFlightOptions(duration: 2, passingThrough: [
            .init(at: 0, position: .default), point, point, .init(at: 0.4, position: .default),
            .init(at: 1.5, position: .init(latitudeDegrees: .nan, longitudeDegrees: 2, zoom: 5)),
            .init(at: .nan, position: .default), .init(at: 2, position: .default)
        ])
        XCTAssertEqual(options.waypoints, [point])
    }
}
