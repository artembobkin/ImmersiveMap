// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import CoreGraphics
import Metal

/// The pipelines of FXAA (`FXAA.metal`) and its one draw.
final class FXAAPipeline {
    private struct Uniform {
        var inverseViewportSize: SIMD2<Float>
    }

    private let states: PostProcessingPipelineStates

    init(build: SharedGPUResourceBuild) throws {
        states = try PostProcessingPipelineStates(fragment: "fxaaFragmentShader", build: build)
    }

    func draw(source: MTLTexture,
              destination: PostProcessingDestination,
              encoder: MTLRenderCommandEncoder,
              drawSize: CGSize) {
        let width = max(Float(drawSize.width), 1.0)
        let height = max(Float(drawSize.height), 1.0)
        var uniform = Uniform(inverseViewportSize: SIMD2<Float>(1.0 / width, 1.0 / height))

        encoder.setRenderPipelineState(states.state(for: destination))
        encoder.setFragmentTexture(source, index: 0)
        encoder.setFragmentBytes(&uniform,
                                 length: MemoryLayout<Uniform>.stride,
                                 index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }
}

/// Shared by every renderer of the process (`SharedRenderResources`).
extension FXAAPipeline: SharedGPUResources {
    static func make(_ build: SharedGPUResourceBuild) throws -> FXAAPipeline {
        try FXAAPipeline(build: build)
    }
}
