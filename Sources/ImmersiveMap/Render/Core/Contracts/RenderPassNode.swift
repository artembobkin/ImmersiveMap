// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import QuartzCore

enum RenderPassName: String, CaseIterable {
    case shadowMap
    case farShadowMap
    /// The ground shade's two passes, run only when its heights went stale.
    case groundShadeHeights
    case groundShadeCoverage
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
    /// Work that follows the pass on the frame's command buffer and is no
    /// render pass, a blit that makes the levels of what the pass drew.
    var afterPass: ((MTLCommandBuffer) -> Void)?
}
