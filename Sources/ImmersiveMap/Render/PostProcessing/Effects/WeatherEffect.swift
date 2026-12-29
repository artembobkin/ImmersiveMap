// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal

/// A sky tint and a field of drops or flakes. The GPU places particles
/// directly from the frame clock, so an export and a live map see the same
/// weather at the same scene time.
final class WeatherEffect: PostProcessingEffect {
    let name = "Weather"
    private let pipeline: WeatherPipeline

    init(pipeline: WeatherPipeline) {
        self.pipeline = pipeline
    }

    func isEnabled(in settings: ImmersiveMapSettings.PostProcessingSettings) -> Bool {
        settings.hasPrecipitation
    }

    /// Rain, snow and their sky tint belong below the cloud layer. Fade
    /// them in over one zoom level after the globe has fully unrolled.
    func visibility(in scene: PostProcessingScene?) -> Float {
        guard let scene else { return 1 }
        guard scene.surface == .flat else { return 0 }
        guard scene.presentation.isGlobeEnabled else { return 1 }
        let start = scene.presentation.automaticTransitionStartZoom + scene.presentation.automaticTransitionSpan
        return Float(smoothstep(scene.zoom - start))
    }

    func plan(frame: PostProcessingFrame) -> PostProcessingEffectPlan? {
        let visibility = frame.visibility
        let scale = ScreenScale(contentsScale: frame.pixelsPerPoint)
        let size = SIMD2<Float>(scale.points(Float(frame.drawSize.width)), scale.points(Float(frame.drawSize.height)))
        let projection = WeatherPipeline.Projection(scene: frame.scene, size: size)
        let field = size + 2 * WeatherPipeline.margin
        let area = field.x * field.y
        let pipeline = pipeline
        return .animation { tick, encoder in
            let settings = tick.settings
            let intensity = Float(min(settings.weatherIntensity, 1))
            let wind = settings.weatherWind.isFinite ? Float(min(max(settings.weatherWind, -1), 1)) : 0
            let snow = settings.weather == .snow
            // About a third of the volume contributes visible particles.
            // Keep the same screen density and cap for large exports.
            let count = Int(min(16_384, 3 * area * intensity / (snow ? 570 : 390)))
            pipeline.draw(projection: projection, size: size, pixelsPerPoint: scale.pixelsPerPoint, time: tick.time,
                          snow: snow, intensity: intensity, wind: wind, visibility: visibility,
                          count: count, encoder: encoder)
        }
    }
}
