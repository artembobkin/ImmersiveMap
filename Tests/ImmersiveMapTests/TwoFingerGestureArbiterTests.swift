// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import CoreGraphics
@testable import ImmersiveMap
import XCTest

/// Two fingers have one meaning until they lift: a pinch or a turn never
/// tilts, and a side-by-side drag never zooms or turns.
final class TwoFingerGestureArbiterTests: XCTestCase {
    /// Two fingers side by side, 100 points apart.
    private func sideBySide() -> TwoFingerGestureArbiter {
        var arbiter = TwoFingerGestureArbiter()
        arbiter.begin(first: CGPoint(x: 150, y: 100), second: CGPoint(x: 250, y: 100))
        return arbiter
    }

    func testATouchStartsUndecidedOrAsAPinchWhenTheFingersAreStacked() {
        XCTAssertEqual(sideBySide().mode, .undecided)

        var stacked = TwoFingerGestureArbiter()
        stacked.begin(first: CGPoint(x: 200, y: 50), second: CGPoint(x: 210, y: 200))
        XCTAssertEqual(stacked.mode, .zoomRotate)
    }

    func testAVerticalDragIsATiltAndNeverZoomsOrTurnsAfter() {
        var arbiter = sideBySide()
        // The first finger moves, the second has not yet: no turn.
        arbiter.observe(first: CGPoint(x: 150, y: 110), second: CGPoint(x: 250, y: 100))
        XCTAssertEqual(arbiter.mode, .undecided)
        arbiter.observe(first: CGPoint(x: 150, y: 110), second: CGPoint(x: 250, y: 110))
        XCTAssertEqual(arbiter.mode, .tilt)

        arbiter.observe(first: CGPoint(x: 100, y: 200), second: CGPoint(x: 300, y: 110))
        XCTAssertEqual(arbiter.mode, .tilt)
    }

    func testAHorizontalDragIsNoTilt() {
        var arbiter = sideBySide()
        arbiter.observe(first: CGPoint(x: 160, y: 101), second: CGPoint(x: 260, y: 101))
        XCTAssertEqual(arbiter.mode, .zoomRotate)
    }

    func testFingersPullingApartAreAPinchAndNeverTiltAfter() {
        var arbiter = sideBySide()
        arbiter.observe(first: CGPoint(x: 147, y: 101), second: CGPoint(x: 252, y: 101))
        XCTAssertEqual(arbiter.mode, .undecided)
        arbiter.observe(first: CGPoint(x: 147, y: 101), second: CGPoint(x: 254, y: 101))
        XCTAssertEqual(arbiter.mode, .zoomRotate)

        arbiter.observe(first: CGPoint(x: 147, y: 160), second: CGPoint(x: 254, y: 160))
        XCTAssertEqual(arbiter.mode, .zoomRotate)
    }

    func testOneFingerPullingAwayIsAPinch() {
        var arbiter = sideBySide()
        arbiter.observe(first: CGPoint(x: 150, y: 100), second: CGPoint(x: 256, y: 100))
        XCTAssertEqual(arbiter.mode, .zoomRotate)
    }

    func testFingersTurningAboutTheirMiddleAreATurn() {
        var arbiter = sideBySide()
        let turned = { (angle: CGFloat) in
            (CGPoint(x: 200 - 50 * cos(angle), y: 100 - 50 * sin(angle)),
             CGPoint(x: 200 + 50 * cos(angle), y: 100 + 50 * sin(angle)))
        }
        let small = turned(0.15)
        arbiter.observe(first: small.0, second: small.1)
        XCTAssertEqual(arbiter.mode, .undecided, "an arc of 7.5 points")
        let large = turned(0.2)
        arbiter.observe(first: large.0, second: large.1)
        XCTAssertEqual(arbiter.mode, .zoomRotate)
    }

    func testOneFingerPivotingAboutTheOtherIsATurn() {
        var arbiter = sideBySide()
        arbiter.observe(first: CGPoint(x: 150, y: 100), second: CGPoint(x: 250, y: 85))
        XCTAssertEqual(arbiter.mode, .undecided)
        arbiter.observe(first: CGPoint(x: 150, y: 100), second: CGPoint(x: 250, y: 70))
        XCTAssertEqual(arbiter.mode, .zoomRotate)
    }

    func testTheFingersMayBeNamedInEitherOrder() {
        var arbiter = sideBySide()
        arbiter.observe(first: CGPoint(x: 250, y: 110), second: CGPoint(x: 150, y: 110))
        XCTAssertEqual(arbiter.mode, .tilt)
    }

    func testTheMeaningLastsUntilTheFingersLift() {
        var arbiter = sideBySide()
        arbiter.observe(first: CGPoint(x: 150, y: 110), second: CGPoint(x: 250, y: 110))
        arbiter.begin(first: CGPoint(x: 200, y: 50), second: CGPoint(x: 210, y: 200))
        XCTAssertEqual(arbiter.mode, .tilt, "a gesture that begins later in the touch changes nothing")

        arbiter.end()
        XCTAssertEqual(arbiter.mode, .idle)
        arbiter.begin(first: CGPoint(x: 200, y: 50), second: CGPoint(x: 210, y: 200))
        XCTAssertEqual(arbiter.mode, .zoomRotate)
    }
}
