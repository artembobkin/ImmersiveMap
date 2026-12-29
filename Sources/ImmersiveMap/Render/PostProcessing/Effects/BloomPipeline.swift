// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal

/// The small textures of the glow, for a frame of one size
/// (`BloomEffect`): the bright parts of the
/// world at a quarter, an eighth and a sixteenth of the frame, and the two
/// mixes made of them on the way back up.
struct BloomTextures {
    /// Half floats: a dim haze over a dark map shows the steps of eight bits.
    static let pixelFormat: MTLPixelFormat = .rgba16Float
    /// The frame's size over this is the narrowest of the glow's textures.
    static let firstDivisor = 4

    /// The bright parts, narrowest first: a quarter, an eighth, a sixteenth.
    let downs: [MTLTexture]
    /// The mixes, at a quarter and at an eighth. The first is the finished glow.
    let ups: [MTLTexture]

    var result: MTLTexture { ups[0] }
}

/// The passes of the glow between the world pass and the overlay pass, in
/// the order they run.
enum BloomStep: Int, CaseIterable {
    /// The world into a quarter of its size, what is under the threshold left out.
    case prefilter
    case halveToEighth
    case halveToSixteenth
    /// The eighth mixed with the sixteenth.
    case mixAtEighth
    /// The quarter mixed with that: the finished glow.
    case mixAtQuarter

    func target(in textures: BloomTextures) -> MTLTexture {
        switch self {
        case .prefilter: textures.downs[0]
        case .halveToEighth: textures.downs[1]
        case .halveToSixteenth: textures.downs[2]
        case .mixAtEighth: textures.ups[1]
        case .mixAtQuarter: textures.ups[0]
        }
    }
}

/// The glow around the bright parts of the world
/// (`PostProcessingSettings.bloomEnabled`): the pipelines of `Bloom.metal`
/// and the draws of its passes.
final class BloomPipeline {
    private struct Uniform {
        var sourceTexel: SIMD2<Float>
        var widerTexel: SIMD2<Float>
        var threshold: Float
        var scatter: Float
        var intensity: Float
        var padding: Float = 0
    }

    private let prefilterState: MTLRenderPipelineState
    private let downState: MTLRenderPipelineState
    private let upState: MTLRenderPipelineState
    private let addState: MTLRenderPipelineState

    init(build: SharedGPUResourceBuild) throws {
        func makeState(_ fragment: String) throws -> MTLRenderPipelineState {
            try PostProcessingPipelineStates.makeState(fragment: fragment,
                                                       pixelFormat: BloomTextures.pixelFormat,
                                                       destination: .texture,
                                                       build: build)
        }
        prefilterState = try makeState("bloomPrefilterFragmentShader")
        downState = try makeState("bloomDownFragmentShader")
        upState = try makeState("bloomUpFragmentShader")
        addState = try PostProcessingPipelineStates.makeState(fragment: "bloomAddFragmentShader",
                                                              pixelFormat: build.pixelFormat,
                                                              destination: .output,
                                                              blend: .add,
                                                              build: build)
    }

    /// One of the glow's own passes, into the texture `step` names.
    /// `worldTexture` is the finished world, the post-processing's input.
    func draw(step: BloomStep,
              renderEncoder: MTLRenderCommandEncoder,
              worldTexture: MTLTexture,
              textures: BloomTextures,
              settings: ImmersiveMapSettings.PostProcessingSettings) {
        switch step {
        case .prefilter:
            draw(prefilterState, renderEncoder: renderEncoder, source: worldTexture, settings: settings)
        case .halveToEighth:
            draw(downState, renderEncoder: renderEncoder, source: textures.downs[0], settings: settings)
        case .halveToSixteenth:
            draw(downState, renderEncoder: renderEncoder, source: textures.downs[1], settings: settings)
        case .mixAtEighth:
            draw(upState, renderEncoder: renderEncoder, source: textures.downs[1], wider: textures.downs[2], settings: settings)
        case .mixAtQuarter:
            draw(upState, renderEncoder: renderEncoder, source: textures.downs[0], wider: textures.ups[1], settings: settings)
        }
    }

    /// The finished glow added over the picture in the frame's target.
    func drawAdd(renderEncoder: MTLRenderCommandEncoder,
                 textures: BloomTextures,
                 settings: ImmersiveMapSettings.PostProcessingSettings) {
        draw(addState, renderEncoder: renderEncoder, source: textures.result, settings: settings)
    }

    private func draw(_ state: MTLRenderPipelineState,
                      renderEncoder: MTLRenderCommandEncoder,
                      source: MTLTexture,
                      wider: MTLTexture? = nil,
                      settings: ImmersiveMapSettings.PostProcessingSettings) {
        func texel(_ texture: MTLTexture) -> SIMD2<Float> {
            SIMD2<Float>(1.0 / Float(max(texture.width, 1)), 1.0 / Float(max(texture.height, 1)))
        }
        var uniform = Uniform(sourceTexel: texel(source),
                              widerTexel: wider.map(texel) ?? .zero,
                              threshold: Float(settings.bloomThreshold),
                              scatter: Float(settings.bloomScatter),
                              intensity: Float(settings.bloomIntensity))
        renderEncoder.setRenderPipelineState(state)
        renderEncoder.setFragmentTexture(source, index: 0)
        if let wider {
            renderEncoder.setFragmentTexture(wider, index: 1)
        }
        renderEncoder.setFragmentBytes(&uniform,
                                       length: MemoryLayout<Uniform>.stride,
                                       index: 0)
        renderEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }
}

/// Shared by every renderer of the process (`SharedRenderResources`).
extension BloomPipeline: SharedGPUResources {
    static func make(_ build: SharedGPUResourceBuild) throws -> BloomPipeline {
        try BloomPipeline(build: build)
    }
}
