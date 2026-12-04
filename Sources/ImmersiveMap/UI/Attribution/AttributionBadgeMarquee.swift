// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import QuartzCore

/// The scroll of an attribution line too wide for the map, shared by the
/// UIKit and AppKit badges: a Core Animation animation on the label's
/// layer and a mask on the badge's that fades the line's ends out. The
/// render server runs it, so it costs no frame of the map and nothing on
/// the main thread while the map is idle. The geometry and the timing are
/// `AttributionBadgeLayoutMath.Marquee`.
final class AttributionBadgeMarquee {
    private static let animationKey = "ImmersiveMap.attributionMarquee"

    /// What the running scroll was made for, to tell a layout pass that
    /// changes nothing from one that needs the scroll started again.
    private struct Configuration: Equatable {
        let marquee: AttributionBadgeLayoutMath.Marquee
        let isRightToLeft: Bool
        let line: Int
    }

    private var running: Configuration?
    private let fadeMask = CAGradientLayer()

    init() {
        fadeMask.startPoint = CGPoint(x: 0, y: 0.5)
        fadeMask.endPoint = CGPoint(x: 1, y: 0.5)
        fadeMask.colors = [CGColor(gray: 0, alpha: 0),
                           CGColor(gray: 0, alpha: 1),
                           CGColor(gray: 0, alpha: 1),
                           CGColor(gray: 0, alpha: 0)]
    }

    /// Scrolls `labelLayer` by `marquee` inside `badgeLayer`, or stops the
    /// scroll for nil. `line` changes with the credits on the line: the
    /// scroll then starts again from the line's start. `fadeWidth` is how
    /// far in from each edge of the badge the line fades out. A scroll
    /// that is already running as asked is left alone, unless the layer
    /// lost it (a view taken off its window and put back).
    func update(_ marquee: AttributionBadgeLayoutMath.Marquee?,
                labelLayer: CALayer?,
                badgeLayer: CALayer?,
                fadeWidth: CGFloat,
                isRightToLeft: Bool,
                line: Int) {
        guard let marquee, let labelLayer, let badgeLayer, badgeLayer.bounds.width > 0 else {
            labelLayer?.removeAnimation(forKey: Self.animationKey)
            if badgeLayer?.mask === fadeMask {
                badgeLayer?.mask = nil
            }
            running = nil
            return
        }

        // The mask follows the badge without an animation of its own.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fadeMask.frame = badgeLayer.bounds
        let fade = min(max(Double(fadeWidth / badgeLayer.bounds.width), 0), 0.5)
        fadeMask.locations = [0, NSNumber(value: fade), NSNumber(value: 1 - fade), 1]
        if badgeLayer.mask !== fadeMask {
            badgeLayer.mask = fadeMask
        }
        CATransaction.commit()

        let configuration = Configuration(marquee: marquee, isRightToLeft: isRightToLeft, line: line)
        guard configuration != running || labelLayer.animation(forKey: Self.animationKey) == nil else {
            return
        }
        running = configuration
        labelLayer.removeAnimation(forKey: Self.animationKey)
        labelLayer.add(Self.animation(marquee, isRightToLeft: isRightToLeft), forKey: Self.animationKey)
    }

    /// The scroll as an animation of a layer's translation along x: the
    /// line moves toward its start's side to bring its end in, the other
    /// way in a right-to-left layout.
    static func animation(_ marquee: AttributionBadgeLayoutMath.Marquee, isRightToLeft: Bool) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: "transform.translation.x")
        let reach = Double(marquee.overflow) * (isRightToLeft ? 1 : -1)
        animation.values = AttributionBadgeLayoutMath.Marquee.keyOffsets.map { $0 * reach }
        animation.keyTimes = marquee.keyTimes.map { NSNumber(value: $0) }
        animation.calculationMode = .linear
        animation.duration = marquee.cycleSeconds
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        return animation
    }
}
