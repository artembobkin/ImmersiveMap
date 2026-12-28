// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import simd

/// A disc of the ground, in the flat world's xy, inside which no receiver
/// reads the far window of the shadow map: the casters whose whole shadow
/// falls in it are left out of the far window's pass
/// (`ShadowMapReuseController.farCasterHoleShare`).
struct ShadowCasterHole: Equatable {
    let center: SIMD2<Float>
    let radius: Float
    /// The height in world units allowed for when the radius was reduced by
    /// the longest shadow: something taller may throw past the disc.
    let maxCasterHeight: Float

    /// Whether the rectangle lies wholly inside: its farthest corner does.
    func holds(minimum: SIMD2<Float>, maximum: SIMD2<Float>) -> Bool {
        let farthest = simd_max(simd_abs(minimum - center), simd_abs(maximum - center))
        return simd_length_squared(farthest) <= radius * radius
    }
}
