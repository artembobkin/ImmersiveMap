// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal

extension ImmersiveMapSettings.PostProcessingSettings {
    fileprivate var hasPrecipitation: Bool {
        weather != .clear && weatherIntensity.isFinite && weatherIntensity > 0
    }

    /// Keep the cached background only if the same static effects and
    /// the weather draw are still needed. Switching off follows the normal
    /// settings path, which releases the textures and pauses the animation.
    func canUpdateAnimation(to next: Self) -> Bool {
        guard isEnabled, hasPrecipitation, next.hasPrecipitation else { return false }
        var updated = self
        updated.weather = next.weather
        updated.weatherIntensity = next.weatherIntensity
        updated.weatherWind = next.weatherWind
        return updated == next
    }
}

/// A veil of cloud and a field of drops or flakes. The GPU places particles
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

    func plan(frame: PostProcessingFrame) -> PostProcessingEffectPlan? {
        let scale = ScreenScale(contentsScale: frame.pixelsPerPoint)
        let size = SIMD2<Float>(scale.points(Float(frame.drawSize.width)), scale.points(Float(frame.drawSize.height)))
        let field = size + 2 * WeatherPipeline.margin
        let area = field.x * field.y
        let pipeline = pipeline
        return .animation { tick, encoder in
            let settings = tick.settings
            let intensity = Float(min(settings.weatherIntensity, 1))
            let wind = settings.weatherWind.isFinite ? Float(min(max(settings.weatherWind, -1), 1)) : 0
            let snow = settings.weather == .snow
            // Constant density per square point, bounded for very large exports.
            let count = Int(min(16_384, area * intensity / (snow ? 570 : 390)))
            pipeline.draw(size: size, pixelsPerPoint: scale.pixelsPerPoint, time: tick.time,
                          snow: snow, intensity: intensity, wind: wind,
                          count: count, encoder: encoder)
        }
    }
}
