// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import simd

/// Per-frame input of the ground shadow mask pass; the layout mirrors
/// `GroundShadowMaskUniform` in GroundShadowMask.metal (pinned by
/// `ShadowUniformLayoutTests`).
///
/// The pass reconstructs the ground-plane point under every pixel from the
/// inverse projection-view and samples the shadow map there once, so the
/// blended ground layers can read one value instead of each sampling the map
/// again for the same pixel.
struct GroundShadowMaskUniform {
    var inverseProjectionView: matrix_float4x4
    /// Mask size in pixels, equal to the drawable size.
    var viewportSize: SIMD2<Float>
    /// World units per metre on the ground at the frame's centre.
    var unitsPerMeter: Float
    /// The share of the soft shadow in the mask
    /// (`ShadowSettings.groundSoftness`): 0 is the windows' plain compare.
    var softness: Float

    init(projectionView: matrix_float4x4, viewportSize: SIMD2<Float>, unitsPerMeter: Float, softness: Float) {
        self.inverseProjectionView = simd_inverse(projectionView)
        self.viewportSize = viewportSize
        self.unitsPerMeter = unitsPerMeter
        self.softness = softness
    }
}
