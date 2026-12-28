// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import CoreGraphics
@testable import ImmersiveMap
import simd
import XCTest

/// The camera's padding: the point the camera looks at is drawn in the
/// middle of the view inset by it, the zoom anchors on that point, and a
/// flight carries the padding with the position.
final class CameraPaddingTests: XCTestCase {
    private static func diagnostics() -> FrameDiagnostics {
        FrameDiagnostics(frameIndex: 1, frameDeltaTime: 1 / 60)
    }

    /// Where the frame draws the point the camera looks at (the render
    /// world's origin), in points from the top left of the view.
    private func drawnCenter(of resolver: FrameCameraStateResolver,
                             viewSize: CGSize,
                             pixelsPerPoint: CGFloat) throws -> SIMD2<Double> {
        let drawSize = CGSize(width: viewSize.width * pixelsPerPoint, height: viewSize.height * pixelsPerPoint)
        let state = try XCTUnwrap(resolver.makeFrameState(drawSize: drawSize,
                                                          pixelsPerPoint: pixelsPerPoint,
                                                          diagnostics: Self.diagnostics(),
                                                          transition: 1))
        let clip = state.cameraMatrices.projectionView * SIMD4<Float>(0, 0, 0, 1)
        let ndc = SIMD2<Double>(Double(clip.x / clip.w), Double(clip.y / clip.w))
        return SIMD2<Double>((ndc.x + 1) * 0.5 * Double(viewSize.width),
                             (1 - ndc.y) * 0.5 * Double(viewSize.height))
    }

    func testThePaddedCentreIsTheMiddleOfWhatThePaddingLeaves() {
        let padding = ImmersiveMapCameraPadding(top: 100, left: 40, bottom: 300, right: 0)
        XCTAssertEqual(padding.centerOffset, SIMD2<Double>(20, -100))
        XCTAssertEqual(padding.insetSize(of: CGSize(width: 400, height: 800)), CGSize(width: 360, height: 400))
        XCTAssertEqual(ImmersiveMapCameraPadding.zero.centerOffset, .zero)
    }

    func testWithoutAPaddingTheCameraLooksAtTheMiddleOfTheView() throws {
        let resolver = FrameCameraStateResolver(settings: .day)
        resolver.setCameraPosition(ImmersiveMapCameraPosition(latitudeDegrees: 46, longitudeDegrees: 7, zoom: 11))

        let center = try drawnCenter(of: resolver, viewSize: CGSize(width: 400, height: 800), pixelsPerPoint: 3)

        XCTAssertEqual(center.x, 200, accuracy: 1e-3)
        XCTAssertEqual(center.y, 400, accuracy: 1e-3)
    }

    func testThePointTheCameraLooksAtIsDrawnAtThePaddedCentre() throws {
        let resolver = FrameCameraStateResolver(settings: .day)
        // A tilted and turned camera: the padding moves the picture, not
        // the pose, so the point stays the one the camera looks at.
        resolver.setCameraPosition(ImmersiveMapCameraPosition(latitudeDegrees: 46,
                                                              longitudeDegrees: 7,
                                                              zoom: 15,
                                                              bearing: 0.7,
                                                              pitch: 0.6))
        resolver.setCameraPadding(ImmersiveMapCameraPadding(top: 0, left: 60, bottom: 300, right: 0))

        let center = try drawnCenter(of: resolver, viewSize: CGSize(width: 400, height: 800), pixelsPerPoint: 2)

        XCTAssertEqual(center.x, 230, accuracy: 1e-2)
        XCTAssertEqual(center.y, 250, accuracy: 1e-2)
    }

    func testAPaddingLargerThanTheViewPutsTheCentreOutsideIt() throws {
        let resolver = FrameCameraStateResolver(settings: .day)
        resolver.setCameraPosition(ImmersiveMapCameraPosition(latitudeDegrees: 8, longitudeDegrees: 18, zoom: 2))
        resolver.setCameraPadding(ImmersiveMapCameraPadding(top: 900))

        let state = try XCTUnwrap(resolver.makeFrameState(drawSize: CGSize(width: 400, height: 800),
                                                          pixelsPerPoint: 1,
                                                          diagnostics: Self.diagnostics(),
                                                          transition: 0))

        // 450 points under the middle of a view 800 high.
        XCTAssertEqual(state.cameraMatrices.centerOffsetNDC.x, 0)
        XCTAssertEqual(state.cameraMatrices.centerOffsetNDC.y, -1.125, accuracy: 1e-6)
    }

    func testAChangedPaddingReachesTheNextFrame() throws {
        let resolver = FrameCameraStateResolver(settings: .day)
        let viewSize = CGSize(width: 300, height: 600)
        _ = try drawnCenter(of: resolver, viewSize: viewSize, pixelsPerPoint: 1)

        resolver.setCameraPadding(ImmersiveMapCameraPadding(bottom: 200))
        let center = try drawnCenter(of: resolver, viewSize: viewSize, pixelsPerPoint: 1)

        XCTAssertEqual(center.y, 200, accuracy: 1e-2)
    }

    func testTheSettingsPaddingIsTheCamerasFirst() {
        let settings = ImmersiveMapSettings.day.cameraPadding(ImmersiveMapCameraPadding(bottom: 120))
        XCTAssertEqual(FrameCameraStateResolver(settings: settings).cameraPadding, ImmersiveMapCameraPadding(bottom: 120))
    }

    // MARK: - Zoom anchor

    private func compensatedCenter(anchor: CGPoint, centerOffset: SIMD2<Double>) -> SIMD2<Double> {
        let before = ImmersiveMapCameraState(centerWorldMercator: SIMD2<Double>(0.5, 0.4), zoom: 12, bearing: 0, pitch: 0)
        var after = before
        after.zoom = 13
        return ZoomAnchorMath.compensatedCenterWorldMercator(
            ZoomAnchorMath.Input(anchorPoint: anchor,
                                 viewportSize: CGSize(width: 400, height: 800),
                                 before: before,
                                 after: after,
                                 resolve: {
                                     PresentationStateResolver.resolve(cameraState: $0,
                                                                       settings: ImmersiveMapSettings.day.presentation)
                                 },
                                 anchorFactor: 1,
                                 centerOffset: centerOffset))
    }

    func testAZoomAtThePaddedCentreLeavesTheCameraWhereItIs() {
        let center = compensatedCenter(anchor: CGPoint(x: 200, y: 250), centerOffset: SIMD2<Double>(0, -150))
        XCTAssertEqual(center, SIMD2<Double>(0.5, 0.4))
    }

    func testAZoomAnchorsOnThePaddedCentreNotTheMiddleOfTheView() {
        // The same anchor, 100 points under the point the camera looks at
        // in both cases, shifts the camera alike.
        let unpadded = compensatedCenter(anchor: CGPoint(x: 200, y: 500), centerOffset: .zero)
        let padded = compensatedCenter(anchor: CGPoint(x: 200, y: 350), centerOffset: SIMD2<Double>(0, -150))
        XCTAssertEqual(padded.x, unpadded.x, accuracy: 1e-15)
        XCTAssertEqual(padded.y, unpadded.y, accuracy: 1e-15)
        XCTAssertNotEqual(unpadded.y, 0.4)
    }

    // MARK: - Flight

    func testAFlightCarriesThePaddingByItsOwnEasing() throws {
        let animator = CameraFlightAnimator()
        let start = ImmersiveMapCameraState(centerWorldMercator: SIMD2<Double>(0.5, 0.5), zoom: 2, bearing: 0, pitch: 0)
        let target = ImmersiveMapCameraState(centerWorldMercator: SIMD2<Double>(0.5, 0.5), zoom: 0.8, bearing: 0, pitch: 0)
        XCTAssertTrue(animator.start(from: start,
                                     to: target,
                                     startPadding: ImmersiveMapCameraPadding(top: 900),
                                     targetPadding: .zero,
                                     duration: 2,
                                     routeStyle: .greatCircle,
                                     altitudeStyle: .direct,
                                     currentTime: 10))

        let first = try XCTUnwrap(animator.advance(currentTime: 10))
        XCTAssertEqual(first.padding, ImmersiveMapCameraPadding(top: 900))
        let middle = try XCTUnwrap(animator.advance(currentTime: 11))
        XCTAssertEqual(middle.padding.top, 450, accuracy: 1e-9)
        XCTAssertFalse(middle.didFinish)
        let last = try XCTUnwrap(animator.advance(currentTime: 12))
        XCTAssertEqual(last.padding, .zero)
        XCTAssertTrue(last.didFinish)
    }

    func testAFlightOfThePaddingAloneIsAFlight() throws {
        let animator = CameraFlightAnimator()
        let state = ImmersiveMapCameraState(centerWorldMercator: SIMD2<Double>(0.3, 0.4), zoom: 9, bearing: 0, pitch: 0)

        XCTAssertFalse(animator.start(from: state, to: state, duration: 1, routeStyle: .mercatorShortestPath,
                                      altitudeStyle: .direct, currentTime: 0),
                       "Nothing to fly")
        XCTAssertTrue(animator.start(from: state,
                                     to: state,
                                     startPadding: .zero,
                                     targetPadding: ImmersiveMapCameraPadding(bottom: 300),
                                     duration: 1,
                                     routeStyle: .mercatorShortestPath,
                                     altitudeStyle: .direct,
                                     currentTime: 0))

        let middle = try XCTUnwrap(animator.advance(currentTime: 0.5))
        XCTAssertEqual(middle.cameraState, state, "The camera stays, the picture moves")
        XCTAssertEqual(middle.padding.bottom, 150, accuracy: 1e-9)
    }
}
