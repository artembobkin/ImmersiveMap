// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import simd

/// What the models of the model tiles are lit by in a frame, the Swift side
/// of `ModelTileLighting` in ModelTile.metal: the factor of the walls and
/// the state of every light at the frame's darkness. Which lights burn is
/// decided here, once a frame, so the shader only looks its texel's code
/// up.
struct ModelTileLightingUniform: Equatable {
    /// What a light's `w` says of it.
    enum LightState: Float {
        /// It does not burn: the texel is a wall.
        case unlit = 0
        /// It burns in the colour of `xyz`.
        case ownColor = 1
        /// It burns in the texture's colour, multiplied by `xyz`.
        case textureColor = 2
    }

    static let lightCount = ImmersiveMapSettings.ModelLightingSettings.maximumLightCount

    /// The walls' factor in `xyz`, and in `w` whether any light burns, then
    /// a vector a code.
    let vectors: [SIMD4<Float>]

    /// `darkness` is the frame's, the app's or the style's, and `zoom` the
    /// camera's.
    init(settings: ImmersiveMapSettings.ModelLightingSettings, darkness: Double, zoom: Double) {
        // Exactly one at darkness 0, so the day is the texture's colour.
        let wall = 1 + (settings.nightTint.value(atZoom: zoom) - 1) * Float(darkness)
        var lights = [SIMD4<Float>](repeating: SIMD4(repeating: 0), count: Self.lightCount)
        var anyBurns = false
        for (code, light) in settings.lights.prefix(Self.lightCount).enumerated()
        where light.isLit(atDarkness: darkness) {
            let color = (light.color ?? SIMD3(repeating: 1)) * light.brightness
            let state: LightState = light.color == nil ? .textureColor : .ownColor
            lights[code] = SIMD4(color, state.rawValue)
            anyBurns = true
        }
        vectors = [SIMD4(wall, anyBurns ? 1 : 0)] + lights
    }
}
