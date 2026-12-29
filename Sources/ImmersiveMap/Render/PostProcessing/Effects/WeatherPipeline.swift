// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal

/// A single instanced strip draw. Instance zero covers the sky and ground,
/// the other instances cover only the particles' footprints.
final class WeatherPipeline: SharedGPUResources {
    /// The longest streak must be entirely offscreen when a drop starts over.
    static let margin: Float = 24
    private static let loopSeconds: TimeInterval = 512

    private struct Uniform {
        var size: SIMD2<Float>
        var pixelsPerPoint: Float
        var phase: Float
        var intensity: Float
        var wind: Float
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

    func draw(size: SIMD2<Float>, pixelsPerPoint: Float, time: TimeInterval,
              snow: Bool, intensity: Float, wind: Float, count: Int,
              encoder: MTLRenderCommandEncoder) {
        // Bound the time before converting it to float. Each particle makes
        // a whole number of trips in this interval (Weather.metal).
        let phase = Float(time.truncatingRemainder(dividingBy: Self.loopSeconds) / Self.loopSeconds)
        var uniform = Uniform(size: size, pixelsPerPoint: pixelsPerPoint, phase: phase,
                              intensity: intensity, wind: wind, snow: snow ? 1 : 0)
        encoder.setRenderPipelineState(state)
        encoder.setVertexBytes(&uniform, length: MemoryLayout<Uniform>.stride, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count + 1)
    }
}
