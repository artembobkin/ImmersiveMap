// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// Platform-neutral badge geometry: runs under plain `swift test` on any
/// platform, which is the whole point of extracting the math from the two views.
final class AttributionBadgeLayoutMathTests: XCTestCase {
    private let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
    private let safeArea = PlatformEdgeInsets(top: 20, left: 10, bottom: 34, right: 5)
    private let badgeSize = CGSize(width: 200, height: 30)

    private var metrics: AttributionBadgeLayoutMath.Metrics {
        AttributionBadgeLayoutMath.metrics(for: .regular)
    }

    /// `.regular` keeps the historical text size and insets, so the
    /// default badge renders as it did.
    func testRegularMetricsMatchLegacyConstants() {
        XCTAssertEqual(metrics.fontSize, 12)
        XCTAssertEqual(metrics.horizontalInset, 10)
        XCTAssertEqual(metrics.verticalInset, 7)
    }

    func testMetricsScaleMonotonically() {
        let small = AttributionBadgeLayoutMath.metrics(for: .small)
        let regular = AttributionBadgeLayoutMath.metrics(for: .regular)
        let large = AttributionBadgeLayoutMath.metrics(for: .large)

        for (smaller, larger) in [(small, regular), (regular, large)] {
            XCTAssertLessThan(smaller.fontSize, larger.fontSize)
            XCTAssertLessThan(smaller.horizontalInset, larger.horizontalInset)
            XCTAssertLessThan(smaller.verticalInset, larger.verticalInset)
        }
    }

    // A non-zero margin, so the frame math is exercised with all three
    // offsets (safe area, margin, badge size) in play; the zero default is
    // covered by `AttributionBadgeMarginTests`.
    private func frame(_ position: ImmersiveMapSettings.AttributionSettings.Position,
                       isRightToLeft: Bool = false) -> CGRect {
        AttributionBadgeLayoutMath.badgeFrame(badgeSize: badgeSize,
                                              position: position,
                                              bounds: bounds,
                                              safeAreaInsets: safeArea,
                                              margin: 12,
                                              isRightToLeft: isRightToLeft)
    }

    func testBadgeFrameForEveryPosition() {
        // contentRect: x 22...783, y 32...554 (safe area + margin 12).
        XCTAssertEqual(frame(.bottomTrailing),
                       CGRect(x: 783 - 200, y: 554 - 30, width: 200, height: 30))
        XCTAssertEqual(frame(.bottomLeading),
                       CGRect(x: 22, y: 554 - 30, width: 200, height: 30))
        XCTAssertEqual(frame(.topTrailing),
                       CGRect(x: 783 - 200, y: 32, width: 200, height: 30))
        XCTAssertEqual(frame(.topLeading),
                       CGRect(x: 22, y: 32, width: 200, height: 30))
        XCTAssertEqual(frame(.bottomCenter),
                       CGRect(x: (22.0 + 783.0) / 2 - 100, y: 554 - 30, width: 200, height: 30))
        XCTAssertEqual(frame(.topCenter),
                       CGRect(x: (22.0 + 783.0) / 2 - 100, y: 32, width: 200, height: 30))
    }

    /// RTL mirrors leading/trailing but never the centers.
    func testRightToLeftFlipsLeadingAndTrailingOnly() {
        XCTAssertEqual(frame(.bottomTrailing, isRightToLeft: true).minX,
                       frame(.bottomLeading).minX)
        XCTAssertEqual(frame(.topLeading, isRightToLeft: true).minX,
                       frame(.topTrailing).minX)
        XCTAssertEqual(frame(.bottomCenter, isRightToLeft: true),
                       frame(.bottomCenter))
        XCTAssertEqual(frame(.topCenter, isRightToLeft: true),
                       frame(.topCenter))
    }

    func testAvailableWidthSubtractsSafeAreaAndMargins() {
        let width = AttributionBadgeLayoutMath.availableWidth(bounds: bounds,
                                                              safeAreaInsets: safeArea,
                                                              margin: 12)

        XCTAssertEqual(width, 800 - 10 - 5 - 12 * 2)
    }

    /// The badge is the line and its insets.
    func testBadgeSizeIsTheLineAndItsInsets() {
        let size = AttributionBadgeLayoutMath.badgeSize(textSize: CGSize(width: 120, height: 15),
                                                        metrics: metrics,
                                                        boundingWidth: 400)

        XCTAssertEqual(size.height, ceil(15 + metrics.verticalInset * 2))
        XCTAssertEqual(size.width, ceil(120 + metrics.horizontalInset * 2))
    }

    /// A map under the safe area, as `.ignoresSafeArea()` lays it out on an
    /// iPhone: a bottom badge sits on the bottom edge by default, moved in
    /// from the sides by the bottom inset, clear of the rounded corners.
    func testABottomBadgeSitsOnTheBottomEdgeByDefault() {
        let phone = PlatformEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
        let insets = AttributionBadgeLayoutMath.badgeInsets(safeAreaInsets: phone,
                                                            position: .bottomTrailing,
                                                            respectsBottomSafeArea: false)
        XCTAssertEqual(insets.bottom, 0)
        XCTAssertEqual(insets.left, 34)
        XCTAssertEqual(insets.right, 34)
        XCTAssertEqual(insets.top, 59)

        let bounds = CGRect(x: 0, y: 0, width: 402, height: 874)
        let frame = AttributionBadgeLayoutMath.badgeFrame(badgeSize: badgeSize,
                                                          position: .bottomTrailing,
                                                          bounds: bounds,
                                                          safeAreaInsets: insets,
                                                          margin: 0,
                                                          isRightToLeft: false)
        XCTAssertEqual(frame.maxY, bounds.maxY, "the very bottom of the screen")
        XCTAssertEqual(frame.maxX, bounds.maxX - 34)
    }

    /// Respecting the bottom safe area, and every top position, keeps the
    /// view's insets as they are. A side inset larger than the bottom one,
    /// a phone in landscape, is kept too.
    func testTheSafeAreaIsKeptWhereTheBadgeRespectsItOrSitsAtTheTop() {
        let phone = PlatformEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
        let respected = AttributionBadgeLayoutMath.badgeInsets(safeAreaInsets: phone,
                                                               position: .bottomCenter,
                                                               respectsBottomSafeArea: true)
        XCTAssertEqual(respected.bottom, 34)
        XCTAssertEqual(respected.left, 0)

        let top = AttributionBadgeLayoutMath.badgeInsets(safeAreaInsets: phone,
                                                         position: .topLeading,
                                                         respectsBottomSafeArea: false)
        XCTAssertEqual(top.bottom, 34)
        XCTAssertEqual(top.top, 59)

        let landscape = PlatformEdgeInsets(top: 0, left: 59, bottom: 21, right: 59)
        let sides = AttributionBadgeLayoutMath.badgeInsets(safeAreaInsets: landscape,
                                                           position: .bottomLeading,
                                                           respectsBottomSafeArea: false)
        XCTAssertEqual(sides.left, 59)
        XCTAssertEqual(sides.right, 59)
        XCTAssertEqual(sides.bottom, 0)
    }

    /// A map inside the safe area has no bottom inset: nothing moves.
    func testAMapInsideTheSafeAreaKeepsItsInsets() {
        let inside = PlatformEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        let insets = AttributionBadgeLayoutMath.badgeInsets(safeAreaInsets: inside,
                                                            position: .bottomTrailing,
                                                            respectsBottomSafeArea: false)
        XCTAssertEqual(insets.left, 0)
        XCTAssertEqual(insets.right, 0)
        XCTAssertEqual(insets.bottom, 0)
    }

    /// The modifier sets the setting and leaves the rest of the badge alone.
    func testTheModifierSetsTheBottomSafeArea() {
        XCTAssertFalse(ImmersiveMapSettings.default.attribution.respectsBottomSafeArea)
        let settings = ImmersiveMapView()
            .attributionSettings(position: .bottomCenter)
            .attributionSettings(respectsBottomSafeArea: true)
            .settings
            .attribution
        XCTAssertTrue(settings.respectsBottomSafeArea)
        XCTAssertEqual(settings.position, .bottomCenter)
    }

    /// A line longer than the width it is given fills that width, and the
    /// label cuts it: the line may run along the whole edge of the map and
    /// no further.
    func testBadgeSizeClampsToTheBoundingWidth() {
        let size = AttributionBadgeLayoutMath.badgeSize(textSize: CGSize(width: 1000, height: 15),
                                                        metrics: metrics,
                                                        boundingWidth: 400)

        XCTAssertEqual(size.width, 400)
    }

    /// The line sits inside the insets.
    // MARK: - The scroll of a line that does not fit

    func testALineThatFitsDoesNotScroll() {
        XCTAssertNil(AttributionBadgeLayoutMath.marquee(textWidth: 200, visibleWidth: 300, speed: 30, pauseSeconds: 2))
        XCTAssertNil(AttributionBadgeLayoutMath.marquee(textWidth: 300.4, visibleWidth: 300, speed: 30, pauseSeconds: 2),
                     "A fraction of a point over is the measure's noise")
    }

    func testNoSpeedLeavesTheLineStill() {
        XCTAssertNil(AttributionBadgeLayoutMath.marquee(textWidth: 500, visibleWidth: 300, speed: 0, pauseSeconds: 2))
        XCTAssertNil(AttributionBadgeLayoutMath.marquee(textWidth: 500, visibleWidth: 0, speed: 30, pauseSeconds: 2))
    }

    func testAnOverflowingLineScrollsItsOverflowAtTheSpeed() throws {
        let marquee = try XCTUnwrap(AttributionBadgeLayoutMath.marquee(textWidth: 450,
                                                                       visibleWidth: 300,
                                                                       speed: 30,
                                                                       pauseSeconds: 2))

        XCTAssertEqual(marquee.overflow, 150)
        XCTAssertEqual(marquee.travelSeconds, 5)
        XCTAssertEqual(marquee.cycleSeconds, 14, "A rest, the way out, a rest, the way back")
    }

    func testTheLineRestsAtBothEndsOfItsScroll() throws {
        let marquee = try XCTUnwrap(AttributionBadgeLayoutMath.marquee(textWidth: 450,
                                                                       visibleWidth: 300,
                                                                       speed: 30,
                                                                       pauseSeconds: 2))
        let times = marquee.keyTimes

        XCTAssertEqual(AttributionBadgeLayoutMath.Marquee.keyOffsets, [0, 0, 1, 1, 0])
        XCTAssertEqual(times.count, AttributionBadgeLayoutMath.Marquee.keyOffsets.count)
        XCTAssertEqual(times[0], 0)
        XCTAssertEqual(times[1], 2.0 / 14, accuracy: 1e-12)
        XCTAssertEqual(times[2], 7.0 / 14, accuracy: 1e-12)
        XCTAssertEqual(times[3], 9.0 / 14, accuracy: 1e-12)
        XCTAssertEqual(times[4], 1)
    }

    func testANegativePauseIsNoPause() throws {
        let marquee = try XCTUnwrap(AttributionBadgeLayoutMath.marquee(textWidth: 330,
                                                                       visibleWidth: 300,
                                                                       speed: 30,
                                                                       pauseSeconds: -1))
        XCTAssertEqual(marquee.pauseSeconds, 0)
        XCTAssertEqual(marquee.keyTimes, [0, 0, 0.5, 0.5, 1])
    }

    func testAScrollingLineStartsAtTheStartOfItsRoom() {
        let badge = CGRect(x: 0, y: 0, width: 320, height: 30)

        let leftToRight = AttributionBadgeLayoutMath.marqueeLabelFrame(badgeBounds: badge,
                                                                       metrics: metrics,
                                                                       textWidth: 450,
                                                                       isRightToLeft: false)
        XCTAssertEqual(leftToRight, CGRect(x: 10, y: 7, width: 450, height: 16))

        let rightToLeft = AttributionBadgeLayoutMath.marqueeLabelFrame(badgeBounds: badge,
                                                                       metrics: metrics,
                                                                       textWidth: 450,
                                                                       isRightToLeft: true)
        XCTAssertEqual(rightToLeft.maxX, 310, "The line's start is at the right end of the room")
        XCTAssertEqual(rightToLeft.width, 450)
    }

    func testTheScrollIsOnByDefaultAndTheModifierSetsIt() {
        let defaults = ImmersiveMapSettings.AttributionSettings()
        XCTAssertTrue(defaults.scrollsWhenOverflowing)
        XCTAssertEqual(defaults.scrollSpeed, 30)
        XCTAssertEqual(defaults.scrollPauseSeconds, 2)

        let settings = ImmersiveMapSettings.default.attributionSettings(scrollsWhenOverflowing: false, scrollSpeed: 45)
        XCTAssertFalse(settings.attribution.scrollsWhenOverflowing)
        XCTAssertEqual(settings.attribution.scrollSpeed, 45)
        XCTAssertEqual(settings.attribution.scrollPauseSeconds, 2, "An omitted value is left as configured")
    }

    func testLabelFrameIsTheBadgeLessItsInsets() {
        let badgeBounds = CGRect(x: 0, y: 0, width: 150, height: 40)

        let frame = AttributionBadgeLayoutMath.labelFrame(badgeBounds: badgeBounds, metrics: metrics)

        XCTAssertEqual(frame.minX, metrics.horizontalInset)
        XCTAssertEqual(frame.minY, metrics.verticalInset)
        XCTAssertEqual(frame.width, 150 - metrics.horizontalInset * 2)
        XCTAssertEqual(frame.height, 40 - metrics.verticalInset * 2)
    }
}
