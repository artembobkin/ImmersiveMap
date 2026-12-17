// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import CoreGraphics

/// Gives two fingers on the map one meaning at a time. A pinch and a turn
/// zoom and rotate the map and never tilt it. Two fingers side by side
/// dragged up or down tilt it and never zoom or turn it. The touch starts
/// undecided, and while it is undecided none of the three moves the camera.
/// It is settled by where the fingers are against where they were when the
/// first gesture began, and stays settled until they lift:
///
/// - a pinch: the spread changed by `pinchSlop` and by no less than the
///   fingers' middle moved;
/// - a turn: a finger's arc about the middle reached `rotationArcSlop` while
///   the middle moved less than twice that;
/// - a drag: the middle moved `TwoFingerTiltGestureMath.activationDistance`
///   and at least twice a finger's arc, a tilt if mostly vertically
///   (`TwoFingerTiltGestureMath.intent`) and a pinch or a turn otherwise.
///
/// The totals, not the steps, decide, because the system reports the two
/// fingers one after the other: a side-by-side drag looks like a turn for the
/// moment one finger has moved and the other has not. And the fingers decide,
/// not the recognizers, which each begin past a threshold of their own.
/// The same rule is in the web and Android engines.
struct TwoFingerGestureArbiter: Equatable {
    enum Mode: Equatable {
        /// No two-finger gesture under way.
        case idle
        /// Too little movement to tell.
        case undecided
        /// A pinch or a turn: zoom and rotation, no tilt.
        case zoomRotate
        /// A side-by-side drag: tilt alone.
        case tilt
    }

    /// How far, in points, the fingers' spread must change to make a pinch.
    static let pinchSlop: CGFloat = 6
    /// How far, in points, a finger must travel about the fingers' middle to make a turn.
    static let rotationArcSlop: CGFloat = 8

    private(set) var mode: Mode = .idle
    private var startFirst: CGPoint = .zero
    private var startSecond: CGPoint = .zero

    /// The first gesture of the touch begins with the fingers here. Fingers
    /// stacked closer to vertically than horizontally never tilt, so they are
    /// a pinch or a turn from the start.
    mutating func begin(first: CGPoint, second: CGPoint) {
        guard mode == .idle else { return }
        startFirst = first
        startSecond = second
        mode = TwoFingerTiltGestureMath.touchLayoutAllowsTilt(first, second) ? .undecided : .zoomRotate
    }

    /// The fingers are here now. Which finger is which does not matter.
    mutating func observe(first: CGPoint, second: CGPoint) {
        guard mode == .undecided else { return }
        let startSpread = Self.distance(startFirst, startSecond)
        let spreadChange = abs(Self.distance(first, second) - startSpread)
        let rotationArc = Self.lineTurn(from: (startFirst, startSecond), to: (first, second)) * startSpread / 2
        let translation = CGPoint(x: (first.x + second.x - startFirst.x - startSecond.x) / 2,
                                  y: (first.y + second.y - startFirst.y - startSecond.y) / 2)
        let travel = abs(translation.x) + abs(translation.y)
        if spreadChange >= Self.pinchSlop, spreadChange >= travel {
            mode = .zoomRotate
        } else if rotationArc >= Self.rotationArcSlop, travel < 2 * rotationArc {
            mode = .zoomRotate
        } else if travel >= 2 * rotationArc {
            switch TwoFingerTiltGestureMath.intent(ofTranslation: translation) {
            case .undecided:
                break
            case .tilt:
                mode = .tilt
            case .other:
                mode = .zoomRotate
            }
        }
    }

    /// The fingers are up: the next touch decides anew.
    mutating func end() {
        self = TwoFingerGestureArbiter()
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(b.x - a.x, b.y - a.y)
    }

    /// How far the line through the fingers turned, in radians from 0 to a
    /// quarter turn: a line has no direction, so the fingers may be named in
    /// either order.
    private static func lineTurn(from start: (CGPoint, CGPoint), to end: (CGPoint, CGPoint)) -> CGFloat {
        let startAngle = atan2(start.1.y - start.0.y, start.1.x - start.0.x)
        let endAngle = atan2(end.1.y - end.0.y, end.1.x - end.0.x)
        let turn = abs(remainder(endAngle - startAngle, .pi))
        return turn.isFinite ? turn : 0
    }
}
