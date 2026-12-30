// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import simd

/// A sky tint and a field of drops or flakes. The camera moves the field
/// once per new view. On cached frames only the scene clock advances it.
final class WeatherEffect: PostProcessingEffect {
    let name = "Weather"
    private let pipeline: WeatherPipeline
    private var motion = ParticleMotion()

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
        let field = SIMD3(size + 2 * WeatherPipeline.margin, 1 - WeatherPipeline.nearPlane)
        let offset = motion.offset(scene: frame.scene, size: size, field: field)
        let projection = WeatherPipeline.Projection(scene: frame.scene, size: size, field: field, offset: offset)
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

    func releaseResources() {
        motion = ParticleMotion()
    }
}

/// Translation of the particle volume relative to the eye. This belongs
/// to one map, even when several maps share the same GPU pipeline.
private struct ParticleMotion {
    private var previous: (pan: SIMD2<Double>, scale: Double)?
    private var phase = SIMD3<Double>.zero

    mutating func offset(scene: PostProcessingScene?, size: SIMD2<Float>, field: SIMD3<Float>) -> SIMD3<Float> {
        guard let scene, scene.flat.renderMapSize > 0, scene.eye != .zero else {
            self = ParticleMotion()
            return .zero
        }
        // Measure the map in eye-to-target distances. The map and the eye
        // rebase together at whole zooms, so their ratio stays continuous.
        let distance = simd_length(scene.eye)
        let scale = scene.flat.renderMapSize / Double(distance)
        defer { previous = (scene.flat.pan, scale) }
        guard let previous, previous.pan != scene.flat.pan || previous.scale != scale else {
            return SIMD3<Float>(phase) * field
        }

        // Flat pan spans two units per world. Subtract in Double before
        // scaling to street zoom, wrapping longitude and flipping Mercator y.
        let delta = (scene.flat.pan - previous.pan) * 0.5
        let pan = SIMD2(delta.x - delta.x.rounded(), -delta.y) * sqrt(previous.scale * scale)
        // Zoom moves the eye along the viewing axis. Log distances add
        // to the same travel regardless of how many frames the zoom takes.
        let dolly = Float(log(scale / previous.scale))
        let travel = SIMD3(SIMD2<Float>(pan), 0) + scene.eye * (dolly / distance)
        let clip = scene.projectionView * SIMD4(travel, 0)
        let shift = SIMD3(clip.x * size.x * 0.5, -clip.y * size.y * 0.5, clip.w)

        // At the median visible depth (~0.8) particles track the ground.
        // Keep just the fraction of a box so long pans retain precision.
        phase += SIMD3<Double>(shift / field) * 0.8
        phase -= phase.rounded(.toNearestOrEven)
        return SIMD3<Float>(phase) * field
    }
}
