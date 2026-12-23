// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import CoreGraphics
@testable import ImmersiveMap
import XCTest

/// Two fingers have one meaning until they lift: a pinch zooms and never
/// turns or tilts, a turn never zooms or tilts, and a side-by-side drag
/// never zooms or turns.
final class TwoFingerGestureArbiterTests: XCTestCase {
    /// Two fingers side by side, 100 points apart.
    private func sideBySide() -> TwoFingerGestureArbiter {
        var arbiter = TwoFingerGestureArbiter()
        arbiter.begin(first: CGPoint(x: 150, y: 100), second: CGPoint(x: 250, y: 100))
        return arbiter
    }

    func testATouchStartsUndecided() {
        XCTAssertEqual(sideBySide().mode, .undecided)
    }

    func testFingersStackedNeverTilt() {
        var stacked = TwoFingerGestureArbiter()
        stacked.begin(first: CGPoint(x: 200, y: 50), second: CGPoint(x: 210, y: 200))
        XCTAssertEqual(stacked.mode, .undecided)
        // Both dragged down: a tilt for fingers side by side, nothing here.
        stacked.observe(first: CGPoint(x: 200, y: 90), second: CGPoint(x: 210, y: 240))
        XCTAssertEqual(stacked.mode, .undecided)
        stacked.observe(first: CGPoint(x: 200, y: 70), second: CGPoint(x: 210, y: 240))
        XCTAssertEqual(stacked.mode, .zoom)
    }

    func testATurnWithTheSpreadChangingLessIsNoPinch() {
        var arbiter = sideBySide()
        // An arc of about 14 points, each finger 5 points further out.
        arbiter.observe(first: CGPoint(x: 146.5, y: 85), second: CGPoint(x: 253.5, y: 115))
        XCTAssertEqual(arbiter.mode, .rotate)
    }

    func testATurnThatDriftsOutAsFarAsItTurnsIsATurn() {
        var arbiter = sideBySide()
        // An arc of about 9 points, each finger 7 points further out.
        arbiter.observe(first: CGPoint(x: 144, y: 90), second: CGPoint(x: 256, y: 110))
        XCTAssertEqual(arbiter.mode, .rotate)
    }

    func testATouchReadAsATurnBecomesAPinchWhenTheFingersGoOnApart() {
        var arbiter = sideBySide()
        arbiter.observe(first: CGPoint(x: 146.5, y: 85), second: CGPoint(x: 253.5, y: 115))
        XCTAssertEqual(arbiter.mode, .rotate)
        arbiter.observe(first: CGPoint(x: 100, y: 85), second: CGPoint(x: 300, y: 115))
        XCTAssertEqual(arbiter.mode, .zoom)
    }

    func testATouchReadAsAPinchBecomesATurnWhenTheFingersGoOnAround() {
        var arbiter = sideBySide()
        arbiter.observe(first: CGPoint(x: 140, y: 100), second: CGPoint(x: 260, y: 100))
        XCTAssertEqual(arbiter.mode, .zoom)
        // A sixth of a turn about the middle, the fingers as far apart.
        arbiter.observe(first: CGPoint(x: 170, y: 48), second: CGPoint(x: 230, y: 152))
        XCTAssertEqual(arbiter.mode, .rotate)
    }

    func testAPinchOutAndBackInStaysAPinch() {
        var arbiter = sideBySide()
        arbiter.observe(first: CGPoint(x: 120, y: 100), second: CGPoint(x: 280, y: 100))
        XCTAssertEqual(arbiter.mode, .zoom)
        // Back where they began, a little turned.
        arbiter.observe(first: CGPoint(x: 150, y: 92), second: CGPoint(x: 250, y: 108))
        XCTAssertEqual(arbiter.mode, .zoom)
    }

    func testAPinchWithTheFingersTurningLessIsNoTurn() {
        var arbiter = sideBySide()
        // 20 points further apart, an arc of about 5.
        arbiter.observe(first: CGPoint(x: 140, y: 95), second: CGPoint(x: 260, y: 105))
        XCTAssertEqual(arbiter.mode, .zoom)
        arbiter.observe(first: CGPoint(x: 140, y: 60), second: CGPoint(x: 260, y: 140))
        XCTAssertEqual(arbiter.mode, .zoom)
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
        XCTAssertEqual(arbiter.mode, .undecided)
        // Dragged down after, it still does not tilt, and a pinch is a pinch.
        arbiter.observe(first: CGPoint(x: 160, y: 140), second: CGPoint(x: 260, y: 140))
        XCTAssertEqual(arbiter.mode, .undecided)
        arbiter.observe(first: CGPoint(x: 150, y: 140), second: CGPoint(x: 270, y: 140))
        XCTAssertEqual(arbiter.mode, .zoom)
    }

    func testFingersPullingApartAreAPinchAndNeverTiltAfter() {
        var arbiter = sideBySide()
        arbiter.observe(first: CGPoint(x: 144, y: 101), second: CGPoint(x: 256, y: 101))
        XCTAssertEqual(arbiter.mode, .undecided)
        arbiter.observe(first: CGPoint(x: 142, y: 101), second: CGPoint(x: 258, y: 101))
        XCTAssertEqual(arbiter.mode, .zoom)

        arbiter.observe(first: CGPoint(x: 142, y: 160), second: CGPoint(x: 258, y: 160))
        XCTAssertEqual(arbiter.mode, .zoom)
    }

    func testOneFingerPullingAwayIsAPinch() {
        var arbiter = sideBySide()
        arbiter.observe(first: CGPoint(x: 150, y: 100), second: CGPoint(x: 266, y: 100))
        XCTAssertEqual(arbiter.mode, .zoom)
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
        XCTAssertEqual(arbiter.mode, .rotate)
    }

    func testOneFingerPivotingAboutTheOtherIsATurn() {
        var arbiter = sideBySide()
        arbiter.observe(first: CGPoint(x: 150, y: 100), second: CGPoint(x: 250, y: 85))
        XCTAssertEqual(arbiter.mode, .undecided)
        arbiter.observe(first: CGPoint(x: 150, y: 100), second: CGPoint(x: 250, y: 70))
        XCTAssertEqual(arbiter.mode, .rotate)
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
        XCTAssertEqual(arbiter.mode, .undecided)
    }
}
