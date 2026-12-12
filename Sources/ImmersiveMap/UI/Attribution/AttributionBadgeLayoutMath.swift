// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import CoreGraphics
import Foundation

/// Stateless layout math shared by the UIKit and AppKit attribution badges.
/// All coordinates are top-left origin: valid as-is on iOS, and on macOS
/// because the badge view is flipped.
enum AttributionBadgeLayoutMath {
    /// Concrete metrics of one badge size preset.
    struct Metrics: Equatable {
        /// The text's size. Every credit on the line shares it.
        let fontSize: CGFloat
        let horizontalInset: CGFloat
        let verticalInset: CGFloat
    }

    /// The words between two credits on the line.
    static let creditSeparator = " · "

    static func metrics(for size: ImmersiveMapSettings.AttributionSettings.Size) -> Metrics {
        switch size {
        case .small:
            return Metrics(fontSize: 10,
                           horizontalInset: 8,
                           verticalInset: 5)
        case .regular:
            return Metrics(fontSize: 12,
                           horizontalInset: 10,
                           verticalInset: 7)
        case .large:
            return Metrics(fontSize: 14,
                           horizontalInset: 12,
                           verticalInset: 9)
        }
    }

    /// The insets the badge keeps from the view's edges, from the view's
    /// safe area. A badge at the bottom that does not respect the bottom
    /// safe area (`AttributionSettings.respectsBottomSafeArea`) sits at the
    /// bottom edge, and moves in from each side by at least the bottom
    /// inset: a screen with a home indicator has rounded corners, and that
    /// much keeps them from cutting the line. A view with no bottom inset
    /// keeps its insets as they are.
    static func badgeInsets(safeAreaInsets: PlatformEdgeInsets,
                            position: ImmersiveMapSettings.AttributionSettings.Position,
                            respectsBottomSafeArea: Bool) -> PlatformEdgeInsets {
        let isBottom: Bool
        switch position {
        case .bottomLeading, .bottomTrailing, .bottomCenter:
            isBottom = true
        case .topLeading, .topTrailing, .topCenter:
            isBottom = false
        }
        guard isBottom, respectsBottomSafeArea == false, safeAreaInsets.bottom > 0 else {
            return safeAreaInsets
        }
        var insets = safeAreaInsets
        insets.left = max(insets.left, safeAreaInsets.bottom)
        insets.right = max(insets.right, safeAreaInsets.bottom)
        insets.bottom = 0
        return insets
    }

    /// Width the badge may occupy: bounds minus safe area minus the margin
    /// on both sides. The margin is the app-configured distance between the
    /// badge and the view edges; 0, as in the engine's style files, pins the badge into its
    /// corner.
    static func availableWidth(bounds: CGRect,
                               safeAreaInsets: PlatformEdgeInsets,
                               margin: CGFloat) -> CGFloat {
        max(0, bounds.width - safeAreaInsets.left - safeAreaInsets.right - margin * 2)
    }

    /// Badge size from the measured size of the line: the line and its
    /// insets, no wider than the width it is given, where the line is cut.
    static func badgeSize(textSize: CGSize,
                          metrics: Metrics,
                          boundingWidth: CGFloat) -> CGSize {
        let width = min(boundingWidth, ceil(textSize.width + metrics.horizontalInset * 2))
        let height = ceil(textSize.height + metrics.verticalInset * 2)

        return CGSize(width: width, height: height)
    }

    /// Badge frame for a position, safe-area aware. Leading/trailing flip
    /// with the layout direction; centers do not.
    static func badgeFrame(badgeSize: CGSize,
                           position: ImmersiveMapSettings.AttributionSettings.Position,
                           bounds: CGRect,
                           safeAreaInsets: PlatformEdgeInsets,
                           margin: CGFloat,
                           isRightToLeft: Bool) -> CGRect {
        let contentRect = CGRect(x: safeAreaInsets.left + margin,
                                 y: safeAreaInsets.top + margin,
                                 width: max(0, bounds.width - safeAreaInsets.left - safeAreaInsets.right
                                            - margin * 2),
                                 height: max(0, bounds.height - safeAreaInsets.top - safeAreaInsets.bottom
                                             - margin * 2))

        enum HorizontalAnchor {
            case leading
            case trailing
            case center
        }

        let horizontal: HorizontalAnchor
        let isTop: Bool
        switch position {
        case .bottomTrailing:
            horizontal = .trailing
            isTop = false
        case .bottomLeading:
            horizontal = .leading
            isTop = false
        case .topTrailing:
            horizontal = .trailing
            isTop = true
        case .topLeading:
            horizontal = .leading
            isTop = true
        case .bottomCenter:
            horizontal = .center
            isTop = false
        case .topCenter:
            horizontal = .center
            isTop = true
        }

        let x: CGFloat
        switch horizontal {
        case .leading:
            x = isRightToLeft ? contentRect.maxX - badgeSize.width : contentRect.minX
        case .trailing:
            x = isRightToLeft ? contentRect.minX : contentRect.maxX - badgeSize.width
        case .center:
            x = contentRect.midX - badgeSize.width / 2
        }
        let y = isTop ? contentRect.minY : contentRect.maxY - badgeSize.height

        return CGRect(x: x, y: y, width: badgeSize.width, height: badgeSize.height)
    }

    /// The line's frame inside the badge: the badge less its insets.
    static func labelFrame(badgeBounds: CGRect, metrics: Metrics) -> CGRect {
        badgeBounds.insetBy(dx: metrics.horizontalInset, dy: metrics.verticalInset)
    }

    /// The scroll of a line wider than the room it has: from its start to
    /// its end and back, resting at each.
    struct Marquee: Equatable {
        /// How far the line moves to show its end, in points.
        let overflow: CGFloat
        /// The seconds of one way.
        let travelSeconds: Double
        /// The seconds of rest at each end.
        let pauseSeconds: Double

        /// The seconds of one round: a rest, the way out, a rest, the way
        /// back.
        var cycleSeconds: Double {
            2 * (pauseSeconds + travelSeconds)
        }

        /// The line's offsets along its scroll at `keyTimes`, as shares of
        /// `overflow`: at rest at the start, at rest at the end, back.
        static let keyOffsets: [Double] = [0, 0, 1, 1, 0]

        /// When in the round, as shares of it, the line is at each of
        /// `keyOffsets`.
        var keyTimes: [Double] {
            let cycle = cycleSeconds
            guard cycle > 0 else { return [0, 0, 0.5, 0.5, 1] }
            return [0,
                    pauseSeconds / cycle,
                    (pauseSeconds + travelSeconds) / cycle,
                    (2 * pauseSeconds + travelSeconds) / cycle,
                    1]
        }
    }

    /// A line under this much wider than its room is left still: the
    /// measured widths differ by a fraction of a point.
    static let minimumMarqueeOverflow: CGFloat = 1

    /// The scroll of a line of `textWidth` in a room of `visibleWidth`,
    /// nil for a line that fits or a speed that moves nothing.
    static func marquee(textWidth: CGFloat,
                        visibleWidth: CGFloat,
                        speed: Double,
                        pauseSeconds: Double) -> Marquee? {
        let overflow = textWidth - visibleWidth
        guard visibleWidth > 0, overflow >= minimumMarqueeOverflow, speed > 0, speed.isFinite else {
            return nil
        }
        return Marquee(overflow: overflow,
                       travelSeconds: Double(overflow) / speed,
                       pauseSeconds: pauseSeconds.isFinite ? max(pauseSeconds, 0) : 0)
    }

    /// The frame of a scrolling line inside the badge: the whole line at
    /// its own width, its start at the start of the room (the right end
    /// in a right-to-left layout), the rest of it past the other end until
    /// the scroll brings it in.
    static func marqueeLabelFrame(badgeBounds: CGRect,
                                  metrics: Metrics,
                                  textWidth: CGFloat,
                                  isRightToLeft: Bool) -> CGRect {
        let room = labelFrame(badgeBounds: badgeBounds, metrics: metrics)
        return CGRect(x: isRightToLeft ? room.maxX - textWidth : room.minX,
                      y: room.minY,
                      width: textWidth,
                      height: room.height)
    }
}
