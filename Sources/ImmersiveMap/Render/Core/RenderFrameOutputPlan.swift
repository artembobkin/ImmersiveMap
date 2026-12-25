// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

enum RenderFrameColorDestination: Equatable {
    case drawable
    case postProcessingInput
}

struct RenderFrameOutputPlan: Equatable {
    let worldColorDestination: RenderFrameColorDestination
    let usesMultisampleResolve: Bool
    /// FXAA carries the world into the drawable. Without it, in a frame
    /// with the glow, the glow's own draw does.
    let appliesFXAA: Bool
    /// The glow's passes run between the world and the overlay pass,
    /// which adds their result (`BloomStep`).
    let includesBloomPasses: Bool

    /// The overlay pass begins with the post-processing layer, and runs
    /// for it in a frame with no overlay.
    var includesPostProcessingPass: Bool {
        worldColorDestination == .postProcessingInput
    }
}

enum RenderFrameOutputPlanner {
    static func plan(fxaaEnabled: Bool,
                     bloomEnabled: Bool,
                     renderSampleCount: Int) -> RenderFrameOutputPlan {
        RenderFrameOutputPlan(
            worldColorDestination: fxaaEnabled || bloomEnabled ? .postProcessingInput : .drawable,
            usesMultisampleResolve: renderSampleCount > 1,
            appliesFXAA: fxaaEnabled,
            includesBloomPasses: bloomEnabled
        )
    }
}
