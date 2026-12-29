// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import simd

/// A drifting layer on the globe. Only the rotation and coverage change
/// on a cached frame.
final class CloudEffect: PostProcessingEffect {
    let name = "Clouds"
    private let pipeline: CloudPipeline
    private var mask: MTLTexture?

    init(pipeline: CloudPipeline) {
        self.pipeline = pipeline
    }

    func isEnabled(in settings: ImmersiveMapSettings.PostProcessingSettings) -> Bool {
        settings.hasClouds
    }

    /// At high latitudes and steep pitches the camera gets close to the
    /// surface sooner than its zoom would suggest. Fade before reaching
    /// the shell in either case, and before the globe begins to unroll.
    func visibility(in scene: PostProcessingScene?) -> Float {
        guard let scene, scene.surface == .spherical, scene.globe.radius > 0 else { return 0 }
        let end = min(scene.presentation.automaticTransitionStartZoom, 6)
        let byZoom = 1 - smoothstep(edge0: end - 3, edge1: end, x: scene.zoom)
        let altitude = simd_length(scene.eyeInGlobeRadii) - 1
        let byHeight = smoothstep(edge0: 0.035, edge1: 0.19, x: altitude)
        return Float(byZoom) * byHeight
    }

    func plan(frame: PostProcessingFrame) -> PostProcessingEffectPlan? {
        guard let scene = frame.scene else { return nil }
        if mask == nil { mask = pipeline.makeMask() }
        guard let mask else { return nil }
        let pipeline = pipeline
        let projection = CloudPipeline.Projection(scene: scene, visibility: frame.visibility)
        return .animation { tick, encoder in
            pipeline.draw(projection: projection, mask: mask, time: tick.time,
                          coverage: Float(min(tick.settings.cloudCoverage, 1)), encoder: encoder)
        }
    }

    func releaseResources() {
        mask = nil
    }
}
