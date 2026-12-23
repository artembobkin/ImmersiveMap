// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import CoreGraphics

/// Gives two fingers on the map one meaning at a time: a pinch zooms the
/// map, a turn rotates it, and two fingers side by side dragged up or down
/// tilt it, and none of the three does what another does. The touch starts
/// undecided, and while it is undecided nothing moves the camera.
///
/// A pinch and a turn are told apart by how far a finger went along the
/// line through the two (half the change of their spread) against how far
/// it went around their middle (its arc), both in points:
///
/// - a turn: the arc reached `decisionDistance` and is no shorter than the
///   way along the line. A hand that turns also drifts in and out, so the
///   even case is a turn;
/// - a pinch: the way along the line reached `decisionDistance` and is
///   `pinchLead` times the arc or more;
/// - in between the touch waits, and at `forcedDecisionDistance` the longer
///   of the two has it.
///
/// A touch that may tilt (`TwoFingerTiltGestureMath.touchLayoutAllowsTilt`)
/// is a pinch or a turn only while the fingers' middle stays behind
/// (a pinch: the spread changed by no less than the middle moved, a turn:
/// the middle moved less than twice the arc). A middle that moved
/// `TwoFingerTiltGestureMath.activationDistance` and at least twice the
/// arc is a drag, a tilt if mostly vertical
/// (`TwoFingerTiltGestureMath.intent`), and one that is no tilt leaves the
/// touch to become a pinch or a turn.
///
/// A tilt stays a tilt until the fingers lift. A pinch and a turn are a
/// first reading of small movements, so each gives way to the other when
/// the fingers go on to show it was wrong: when all the way they went the
/// other way since they came down is `correctionLead` times the way they
/// went this one, and `correctionDistance` at least.
///
/// The totals, not the steps, decide the first meaning, because the system
/// reports the two fingers one after the other: a side-by-side drag looks
/// like a turn for the moment one finger has moved and the other has not.
/// And the fingers decide, not the recognizers, which each begin past a
/// threshold of their own.
struct TwoFingerGestureArbiter: Equatable {
    enum Mode: Equatable {
        /// No two-finger gesture under way.
        case idle
        /// Too little movement to tell.
        case undecided
        /// A pinch: zoom alone.
        case zoom
        /// A turn: rotation alone.
        case rotate
        /// A side-by-side drag: tilt alone.
        case tilt
    }

    /// How far, in points, a finger must go along the line or around the middle to make a pinch or a turn.
    static let decisionDistance: CGFloat = 8
    /// How many times the arc the way along the line must be to make a pinch.
    static let pinchLead: CGFloat = 1.5
    /// The distance, in points, at which a touch that is neither clearly is the one it is more.
    static let forcedDecisionDistance: CGFloat = 24
    /// How many times this meaning's way the other's must be to take the touch over.
    static let correctionLead: CGFloat = 2
    /// How far, in points, the fingers must have gone the other way to take the touch over.
    static let correctionDistance: CGFloat = 24

    private(set) var mode: Mode = .idle
    private var startFirst: CGPoint = .zero
    private var startSecond: CGPoint = .zero
    private var lastFirst: CGPoint = .zero
    private var lastSecond: CGPoint = .zero
    /// Whether the touch may still turn out a tilt.
    private var mayTilt = false
    /// All the way a finger went along the line and around the middle since the touch began, back and forth counted.
    private var radialPath: CGFloat = 0
    private var arcPath: CGFloat = 0

    /// The first gesture of the touch begins with the fingers here. Fingers
    /// stacked closer to vertically than horizontally never tilt, so they
    /// are to be a pinch or a turn.
    mutating func begin(first: CGPoint, second: CGPoint) {
        guard mode == .idle else { return }
        startFirst = first
        startSecond = second
        lastFirst = first
        lastSecond = second
        mayTilt = TwoFingerTiltGestureMath.touchLayoutAllowsTilt(first, second)
        mode = .undecided
    }

    /// The fingers are here now. Which finger is which does not matter.
    mutating func observe(first: CGPoint, second: CGPoint) {
        guard mode != .idle, mode != .tilt else { return }
        let lastSpread = Self.distance(lastFirst, lastSecond)
        let spread = Self.distance(first, second)
        radialPath += abs(spread - lastSpread) / 2
        arcPath += Self.lineTurn(from: (lastFirst, lastSecond), to: (first, second)) * (spread + lastSpread) / 4
        lastFirst = first
        lastSecond = second

        switch mode {
        case .undecided:
            decide(first: first, second: second)
        case .zoom:
            if arcPath >= Self.correctionDistance, arcPath >= Self.correctionLead * radialPath {
                mode = .rotate
            }
        case .rotate:
            if radialPath >= Self.correctionDistance, radialPath >= Self.correctionLead * arcPath {
                mode = .zoom
            }
        case .idle, .tilt:
            break
        }
    }

    private mutating func decide(first: CGPoint, second: CGPoint) {
        let startSpread = Self.distance(startFirst, startSecond)
        let spreadChange = abs(Self.distance(first, second) - startSpread)
        let radial = spreadChange / 2
        let arc = Self.lineTurn(from: (startFirst, startSecond), to: (first, second)) * startSpread / 2
        let translation = CGPoint(x: (first.x + second.x - startFirst.x - startSecond.x) / 2,
                                  y: (first.y + second.y - startFirst.y - startSecond.y) / 2)
        let travel = abs(translation.x) + abs(translation.y)

        let isPinch: Bool
        let isTurn: Bool
        if max(radial, arc) >= Self.forcedDecisionDistance {
            isPinch = radial > arc
            isTurn = isPinch == false
        } else {
            isPinch = radial >= Self.decisionDistance && radial >= Self.pinchLead * arc
            isTurn = arc >= Self.decisionDistance && arc >= radial
        }

        if isPinch, mayTilt == false || spreadChange >= travel {
            mode = .zoom
        } else if isTurn, mayTilt == false || travel < 2 * arc {
            mode = .rotate
        } else if mayTilt, travel >= 2 * arc {
            switch TwoFingerTiltGestureMath.intent(ofTranslation: translation) {
            case .undecided:
                break
            case .other:
                // No tilt is not yet a pinch or a turn: the fingers say which.
                mayTilt = false
                decide(first: first, second: second)
            case .tilt:
                mode = .tilt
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
