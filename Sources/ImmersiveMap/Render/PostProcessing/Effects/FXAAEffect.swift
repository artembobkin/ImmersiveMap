// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal

/// FXAA over the picture (`PostProcessingSettings.fxaaEnabled`): a rewrite
/// of one draw that holds no texture of its own.
final class FXAAEffect: PostProcessingEffect {
    let name = "FXAA"

    private let pipeline: FXAAPipeline

    init(pipeline: FXAAPipeline) {
        self.pipeline = pipeline
    }

    func isEnabled(in settings: ImmersiveMapSettings.PostProcessingSettings) -> Bool {
        settings.fxaaEnabled
    }

    func plan(frame: PostProcessingFrame) -> PostProcessingEffectPlan? {
        let pipeline = pipeline
        let drawSize = frame.drawSize
        return .rewrite { source, destination, encoder in
            pipeline.draw(source: source,
                          destination: destination,
                          encoder: encoder,
                          drawSize: drawSize)
        }
    }
}
