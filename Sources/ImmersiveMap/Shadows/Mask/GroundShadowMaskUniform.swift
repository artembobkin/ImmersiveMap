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
    /// The ground shade's window: its middle in the world, one over its
    /// side, and the shade's strength, 0 without it.
    var shadeWindow: SIMD4<Float>
    /// The levels of the coverage the band at the wall, the close one and
    /// the wide one are read at, and one over the radius the shade fades at.
    var shadeFilter: SIMD4<Float>
    /// How much each of the three weighs.
    var shadeWeights: SIMD4<Float>

    init(projectionView: matrix_float4x4,
         viewportSize: SIMD2<Float>,
         unitsPerMeter: Float,
         softness: Float,
         groundShade: GroundShadeWindow? = nil) {
        self.inverseProjectionView = simd_inverse(projectionView)
        self.viewportSize = viewportSize
        self.unitsPerMeter = unitsPerMeter
        self.softness = softness
        if let groundShade {
            shadeWindow = SIMD4<Float>(Float(groundShade.center.x),
                                       Float(groundShade.center.y),
                                       Float(1 / (2 * groundShade.half)),
                                       groundShade.strength)
            shadeFilter = SIMD4<Float>(groundShade.levels, groundShade.inverseFadeRadius)
            shadeWeights = SIMD4<Float>(groundShade.weights, 0)
        } else {
            shadeWindow = .zero
            shadeFilter = .zero
            shadeWeights = .zero
        }
    }
}
