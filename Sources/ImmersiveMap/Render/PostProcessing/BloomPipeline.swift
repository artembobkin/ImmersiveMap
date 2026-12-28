// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal

/// The small textures of the glow, for a frame of one size
/// (`FrameAttachmentStore.ensureBloomTextures`): the bright parts of the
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

/// The passes of the glow between the world pass and the post-processing
/// pass, in the order they run.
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

/// Which of the glow's passes is being encoded: set by the pass plan as
/// each pass begins (`RenderPassGraph`), read by the subsystem that draws it.
struct BloomFrameState: FrameState {
    var step: BloomStep?
}

/// The glow around the bright parts of the world
/// (`PostProcessingSettings.bloomEnabled`): the pipelines of `Bloom.metal`
/// and the draws of its passes. The vertex stage is FXAA's fullscreen
/// triangle.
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
    private let compositeState: MTLRenderPipelineState

    init(metalDevice: MTLDevice,
         pixelFormat: MTLPixelFormat,
         library: MTLLibrary) throws {
        // The last two draw in the overlay pass, over its depth, which they
        // neither test nor write (`RenderPassGraph`).
        func makeState(_ fragment: String,
                       format: MTLPixelFormat,
                       inOverlayPass: Bool = false,
                       adds: Bool = false) throws -> MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = fragment
            descriptor.vertexFunction = library.makeFunction(name: "postProcessingVertexShader")
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            let attachment = descriptor.colorAttachments[0]!
            attachment.pixelFormat = format
            if inOverlayPass {
                descriptor.depthAttachmentPixelFormat = .mapDepthStencil
                descriptor.stencilAttachmentPixelFormat = .mapDepthStencil
            }
            if adds {
                // The glow's colour added, the frame's alpha kept: with
                // transparent space it is the map's coverage.
                attachment.isBlendingEnabled = true
                attachment.sourceRGBBlendFactor = .one
                attachment.destinationRGBBlendFactor = .one
                attachment.sourceAlphaBlendFactor = .zero
                attachment.destinationAlphaBlendFactor = .one
            }
            return try metalDevice.makeRenderPipelineState(descriptor: descriptor)
        }
        prefilterState = try makeState("bloomPrefilterFragmentShader", format: BloomTextures.pixelFormat)
        downState = try makeState("bloomDownFragmentShader", format: BloomTextures.pixelFormat)
        upState = try makeState("bloomUpFragmentShader", format: BloomTextures.pixelFormat)
        addState = try makeState("bloomAddFragmentShader", format: pixelFormat, inOverlayPass: true, adds: true)
        compositeState = try makeState("bloomCompositeFragmentShader", format: pixelFormat, inOverlayPass: true)
    }

    /// One of the glow's own passes, into the texture `step` names.
    /// `worldTexture` is the finished world, the post-processing input.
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

    /// The finished glow added over what FXAA has drawn.
    func drawAdd(renderEncoder: MTLRenderCommandEncoder,
                 textures: BloomTextures,
                 settings: ImmersiveMapSettings.PostProcessingSettings) {
        draw(addState, renderEncoder: renderEncoder, source: textures.result, settings: settings)
    }

    /// The world with the finished glow over it, into the pass's target in
    /// one draw: for a frame FXAA does not carry across.
    func drawComposite(renderEncoder: MTLRenderCommandEncoder,
                       worldTexture: MTLTexture,
                       textures: BloomTextures,
                       settings: ImmersiveMapSettings.PostProcessingSettings) {
        draw(compositeState, renderEncoder: renderEncoder, source: worldTexture, wider: textures.result, settings: settings)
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
        try BloomPipeline(metalDevice: build.device,
                      pixelFormat: build.pixelFormat,
                      library: build.library)
    }
}
