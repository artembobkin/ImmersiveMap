// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import simd

/// A single instanced strip draw. Instance zero covers the sky and ground,
/// the other instances cover only the particles' footprints.
final class WeatherPipeline: SharedGPUResources {
    /// Keep even the longest streak offscreen when it wraps around the field.
    static let margin: Float = 24
    static let nearPlane: Float = 0.24
    private static let loopSeconds: TimeInterval = 512

    /// Gravity, wind and the camera's offset in the same coordinates:
    /// x and y in points before perspective division, z in clip w.
    struct Projection {
        let downAndTilt: SIMD4<Float>
        let east: SIMD3<Float>
        let offsetAndNear: SIMD4<Float>
        let inverseField: SIMD3<Float>

        init(scene: PostProcessingScene?, size: SIMD2<Float>, field: SIMD3<Float>, offset: SIMD3<Float>) {
            offsetAndNear = SIMD4(offset, WeatherPipeline.nearPlane)
            inverseField = 1 / field
            // Convert the speed in points per second at unit depth to
            // world units, then the two clip axes back to points, y down.
            let inverseFocalLength = 2 * tan(RenderCamera.verticalFovRadians * 0.5) / size.y
            let scale = SIMD3(size.x * 0.5, -size.y * 0.5, 1) * inverseFocalLength
            func direction(_ v: SIMD4<Float>) -> SIMD3<Float> {
                SIMD3(v.x, v.y, v.w) * scale
            }
            if let scene {
                let down = -scene.projectionView.columns.2
                let tilt = sqrt(max(0, 1 - down.w * down.w))
                downAndTilt = SIMD4(direction(down), tilt)
                east = direction(scene.projectionView.columns.0)
            } else {
                downAndTilt = SIMD4(0, 1, 0, 1)
                east = SIMD3(1, 0, 0)
            }
        }
    }

    private struct Uniform {
        var projection: Projection
        var size: SIMD2<Float>
        var pixelsPerPoint: Float
        var phase: Float
        var intensity: Float
        var wind: Float
        var visibility: Float
        var snow: UInt32
        var margin = WeatherPipeline.margin
        var loopSeconds = Float(WeatherPipeline.loopSeconds)
    }

    private let state: MTLRenderPipelineState

    static func make(_ build: SharedGPUResourceBuild) throws -> WeatherPipeline {
        try WeatherPipeline(build: build)
    }

    private init(build: SharedGPUResourceBuild) throws {
        state = try PostProcessingPipelineStates.makeState(fragment: "weatherFragmentShader",
                                                           vertex: "weatherVertexShader",
                                                           pixelFormat: build.pixelFormat,
                                                           destination: .output,
                                                           blend: .overMap,
                                                           build: build)
    }

    func draw(projection: Projection, size: SIMD2<Float>, pixelsPerPoint: Float, time: TimeInterval,
              snow: Bool, intensity: Float, wind: Float, visibility: Float, count: Int,
              encoder: MTLRenderCommandEncoder) {
        // Bound the time before converting it to float. Each particle makes
        // a whole number of trips in this interval (Weather.metal).
        let phase = Float(time.truncatingRemainder(dividingBy: Self.loopSeconds) / Self.loopSeconds)
        var uniform = Uniform(projection: projection, size: size, pixelsPerPoint: pixelsPerPoint, phase: phase,
                              intensity: intensity, wind: wind, visibility: visibility, snow: snow ? 1 : 0)
        encoder.setRenderPipelineState(state)
        encoder.setVertexBytes(&uniform, length: MemoryLayout<Uniform>.stride, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count + 1)
    }
}
