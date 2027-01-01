// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import QuartzCore

enum RenderPassName: String, CaseIterable {
    case shadowMap
    case farShadowMap
    case groundShadowMask
    case world
    /// One of the post-processing's own passes between the world and the
    /// overlay (`PostProcessingFramePlan.passes`).
    case postProcessing
    case overlay
}

protocol RenderPassDescriptorProvider: AnyObject {
    func makeRenderPassDescriptor(frameContext: FrameContext,
                                  attachments: FrameAttachmentStore,
                                  target: FrameRenderTarget?) -> MTLRenderPassDescriptor?
}

struct RenderPassNode {
    let name: RenderPassName
    let descriptorProvider: any RenderPassDescriptorProvider
    let layers: [RenderLayer]
    /// What the pass draws before its layers and by no subsystem: the
    /// post-processing's draws (`PostProcessingSystem`).
    var draw: ((MTLRenderCommandEncoder) -> Void)?
}
