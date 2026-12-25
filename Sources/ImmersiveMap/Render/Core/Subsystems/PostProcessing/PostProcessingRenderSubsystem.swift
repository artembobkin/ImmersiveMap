// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal

/// What is done to the finished world pass, as the first draws of the
/// overlay pass: FXAA carries it from the post-processing input into the
/// drawable with the glow added over it, or one draw does both in a frame
/// that has the glow alone. The glow's own passes run before (`BloomStep`),
/// each a draw of this subsystem too. The layers are planned only with FXAA
/// or the glow on (`RenderPassGraph`).
final class PostProcessingRenderSubsystem: RenderSubsystem {
    let name: String = "PostProcessing"

    private let fxaaPipeline: FXAAPipeline
    private let bloomPipeline: BloomPipeline
    private let inputTextureProvider: () -> MTLTexture?
    private let bloomTexturesProvider: () -> BloomTextures?

    init(fxaaPipeline: FXAAPipeline,
         bloomPipeline: BloomPipeline,
         inputTextureProvider: @escaping () -> MTLTexture?,
         bloomTexturesProvider: @escaping () -> BloomTextures?) {
        self.fxaaPipeline = fxaaPipeline
        self.bloomPipeline = bloomPipeline
        self.inputTextureProvider = inputTextureProvider
        self.bloomTexturesProvider = bloomTexturesProvider
    }

    func encode(layer: RenderLayer, encoder: MTLRenderCommandEncoder, frameContext: FrameContext) {
        guard layer == .postProcessing || layer == .bloom,
              let inputTexture = inputTextureProvider() else {
            return
        }
        let settings = frameContext.services.settings.postProcessing
        // Nil in a frame whose plan has no glow: the plan lets the textures go.
        let bloomTextures = bloomTexturesProvider()

        if layer == .bloom {
            guard let bloomTextures,
                  let step = frameContext.state[BloomFrameState.self].step else {
                return
            }
            bloomPipeline.draw(step: step,
                               renderEncoder: encoder,
                               worldTexture: inputTexture,
                               textures: bloomTextures,
                               settings: settings)
            return
        }

        if settings.fxaaEnabled == false, let bloomTextures {
            bloomPipeline.drawComposite(renderEncoder: encoder,
                                        worldTexture: inputTexture,
                                        textures: bloomTextures,
                                        settings: settings)
            return
        }
        fxaaPipeline.draw(renderEncoder: encoder,
                          sourceTexture: inputTexture,
                          drawSize: frameContext.drawSize)
        if let bloomTextures {
            bloomPipeline.drawAdd(renderEncoder: encoder,
                                  textures: bloomTextures,
                                  settings: settings)
        }
    }

}
