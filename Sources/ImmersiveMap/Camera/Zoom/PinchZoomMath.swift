// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// The zoom a pinch asks for. The scale is how many times further apart
/// the fingers are, and the zoom is its logarithm, so with a factor of 1 the
/// map grows as the fingers spread and the ground under them stays under
/// them. A velocity along the scale's direction boosts it, up to the limit.
enum PinchZoomMath {
    static func zoomDelta(scale: Double,
                          velocity: Double,
                          pinchZoomFactor: Double,
                          pinchZoomVelocityFactor: Double,
                          pinchZoomVelocityLimit: Double) -> Double {
        guard scale.isFinite, scale > 0 else {
            return 0
        }

        let scaleDelta = log2(scale)
        guard scaleDelta.isFinite,
              velocity.isFinite,
              pinchZoomFactor.isFinite,
              pinchZoomVelocityFactor.isFinite,
              pinchZoomVelocityLimit.isFinite else {
            return 0
        }

        let alignedVelocityMagnitude: Double
        if scaleDelta == 0 || scaleDelta * velocity <= 0 {
            alignedVelocityMagnitude = 0
        } else {
            alignedVelocityMagnitude = min(abs(velocity), max(0, pinchZoomVelocityLimit))
        }

        let boost = 1.0 + alignedVelocityMagnitude * max(0, pinchZoomVelocityFactor)
        return scaleDelta * pinchZoomFactor * boost
    }
}
