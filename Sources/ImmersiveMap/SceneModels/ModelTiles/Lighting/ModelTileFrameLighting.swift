// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import simd

/// Everything the models of the model tiles are lit by in a frame, the Swift
/// side of the whole `ModelTileLighting` in ModelTile.metal: the hour's
/// walls and lights (`ModelTileLightingUniform`), then the day's light on a
/// wall, the sun, the sky a curtain wall's glass shows and the length of a
/// metre, which the walls' shade toward the street is measured in.
struct ModelTileFrameLighting: Equatable {
    /// The hour's vectors, then the sun with the share of the day in `w`,
    /// the sky's colour with the metres of a world unit in `w`, and the
    /// horizon's colour with the glass's reflection in `w`.
    let vectors: [SIMD4<Float>]

    /// `darkness` is the frame's, the app's or the style's, `zoom` the
    /// camera's and `worldUnitsPerMeter` the length of a metre on the ground
    /// at the frame's centre.
    init(scene: ImmersiveMapSettings.SceneSettings, darkness: Double, zoom: Double, worldUnitsPerMeter: Double) {
        let hour = ModelTileLightingUniform(settings: scene.modelLighting, darkness: darkness, zoom: zoom)
        let direction = scene.light.direction
        let length = simd_length(direction)
        let sun = length > 0 && length.isFinite ? direction / length : SIMD3<Float>(0, 0, 1)
        let metersPerUnit = worldUnitsPerMeter > 0 && worldUnitsPerMeter.isFinite ? Float(1 / worldUnitsPerMeter) : 0
        let reflection = scene.modelLighting.glassReflection
        vectors = hour.vectors + [
            SIMD4(sun, Float(1 - darkness)),
            SIMD4(scene.fog.skyColor.value(atZoom: zoom), metersPerUnit),
            SIMD4(scene.fog.horizonColor.value(atZoom: zoom), reflection.isFinite ? min(max(reflection, 0), 1) : 0)
        ]
    }
}
