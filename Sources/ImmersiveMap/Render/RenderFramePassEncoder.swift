// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import QuartzCore

/// Prepares attachments and the pass plan and invokes subsystem encoders
/// for the drawable or offscreen texture supplied by the frame engine.
final class RenderFramePassEncoder {
    private let attachments: FrameAttachmentStore
    private let passGraph = RenderPassGraph()
    private let renderGraph: RenderGraph
    private let postProcessing: PostProcessingSystem

    init(attachments: FrameAttachmentStore,
         renderGraph: RenderGraph,
         postProcessing: PostProcessingSystem) {
        self.attachments = attachments
        self.renderGraph = renderGraph
        self.postProcessing = postProcessing
    }

    func encode(frameContext: FrameContext,
                target: FrameRenderTarget,
                settings: ImmersiveMapSettings,
                cacheScene: Bool) -> (didEncode: Bool, postProcessing: PostProcessingFramePlan?) {
        guard let commandBuffer = frameContext.commandBuffer else {
            frameContext.services.diagnostics.recordSkipReason(.missingCommandBuffer)
            return (false, nil)
        }

        recordDisabledLayerSkips(settings: settings,
                                 frameContext: frameContext)

        let plan = passGraph.plan(frameContext: frameContext,
                                  settings: settings,
                                  attachments: attachments,
                                  target: target,
                                  renderGraph: renderGraph,
                                  postProcessing: postProcessing,
                                  cacheScene: cacheScene)

        let signposter = MapSignposts.render
        for passNode in plan.nodes {
            guard let descriptor = passNode.descriptorProvider.makeRenderPassDescriptor(frameContext: frameContext,
                                                                                       attachments: attachments,
                                                                                       target: target),
                  let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else {
                // A partial scene cannot be reused. Keep the animation
                // active so the next tick can attempt a complete frame.
                if plan.postProcessing?.isAnimated == true { return (false, plan.postProcessing) }
                continue
            }
            // Names the encoder in GPU captures and Metal System Trace.
            renderEncoder.label = passNode.name.rawValue

            let passSignpostState = signposter.beginInterval("encodePass", "\(passNode.name.rawValue)")
            let passStart = CACurrentMediaTime()
            passNode.draw?(renderEncoder)
            for layer in passNode.layers {
                let layerStart = CACurrentMediaTime()
                // Debug group per layer: in a GPU frame capture the pass's
                // commands fold into nodes named starfield, globeVectorSurface,
                // labels and so on, instead of one flat run of anonymous calls.
                renderEncoder.pushDebugGroup(layer.rawValue)
                renderGraph.encode(layer: layer,
                                   encoder: renderEncoder,
                                   frameContext: frameContext)
                renderEncoder.popDebugGroup()
                frameContext.diagnostics.recordLayer(layer,
                                                     duration: CACurrentMediaTime() - layerStart)
            }
            renderEncoder.endEncoding()
            passNode.afterPass?(commandBuffer)
            frameContext.diagnostics.recordMetalPass(passNode.name,
                                                     duration: CACurrentMediaTime() - passStart)
            signposter.endInterval("encodePass", passSignpostState)
        }

        return (true, plan.postProcessing)
    }

    /// A tick of the animation alone. The world, the effect textures and
    /// the transparent overlay were written earlier on this command queue.
    func encodeAnimation(_ plan: PostProcessingFramePlan, tick: PostProcessingTick,
                         commandBuffer: MTLCommandBuffer, target: FrameRenderTarget) -> Bool {
        guard let descriptor = RenderPassGraph.overlayDescriptor(texture: target.texture, attachments: attachments),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else { return false }
        encoder.label = "postProcessingAnimation"
        plan.drawOutput(tick, encoder)
        encoder.endEncoding()
        return true
    }

    private func recordDisabledLayerSkips(settings: ImmersiveMapSettings,
                                          frameContext: FrameContext) {
        let passAvailability = renderGraph.passAvailability(settings: settings,
                                                            renderSurfaceMode: frameContext.renderSurfaceMode)
        let layerPlan = RenderLayerPlanner.plan(availability: passAvailability)
        for planItem in layerPlan where planItem.enabled == false {
            if let reason = planItem.skipReason {
                frameContext.services.diagnostics.recordSkipReason(reason)
            }
        }
    }
}
