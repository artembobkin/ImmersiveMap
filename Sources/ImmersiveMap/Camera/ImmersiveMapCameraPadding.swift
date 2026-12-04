// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import CoreGraphics
import Foundation

/// The part of the map view the camera leaves out when it centres: the
/// point the camera looks at (the globe's centre on the sphere, the camera
/// target on the flat map) is the centre of the view's bounds inset by the
/// padding, in points. A map under a bottom sheet gives the sheet's height
/// as `bottom`, and the map's centre is then the centre of what the sheet
/// leaves uncovered. The whole view is still drawn: the padding moves the
/// centre, it clips nothing.
///
/// A padding may be larger than the view, which puts the centre outside
/// it: a `top` of twice the view's height leaves the globe's centre half a
/// view under the bottom edge, the planet rising from it. A negative side
/// moves the centre the other way.
public struct ImmersiveMapCameraPadding: Equatable, Sendable {
    public static let zero = ImmersiveMapCameraPadding()

    public var top: Double
    public var left: Double
    public var bottom: Double
    public var right: Double

    public init(top: Double = 0, left: Double = 0, bottom: Double = 0, right: Double = 0) {
        self.top = top.isFinite ? top : 0
        self.left = left.isFinite ? left : 0
        self.bottom = bottom.isFinite ? bottom : 0
        self.right = right.isFinite ? right : 0
    }

    /// Where the padded centre lies from the centre of the view, in
    /// points, x to the right and y down.
    var centerOffset: SIMD2<Double> {
        SIMD2<Double>((left - right) * 0.5, (top - bottom) * 0.5)
    }

    /// The size of a view of `viewSize` inset by the padding, never
    /// negative.
    func insetSize(of viewSize: CGSize) -> CGSize {
        CGSize(width: max(Double(viewSize.width) - left - right, 0),
               height: max(Double(viewSize.height) - top - bottom, 0))
    }

    /// The padding a share of the way from this one to `other`, what a
    /// flight animates.
    func interpolated(to other: ImmersiveMapCameraPadding, progress: Double) -> ImmersiveMapCameraPadding {
        func mix(_ from: Double, _ to: Double) -> Double { from + (to - from) * progress }
        return ImmersiveMapCameraPadding(top: mix(top, other.top),
                                         left: mix(left, other.left),
                                         bottom: mix(bottom, other.bottom),
                                         right: mix(right, other.right))
    }
}
