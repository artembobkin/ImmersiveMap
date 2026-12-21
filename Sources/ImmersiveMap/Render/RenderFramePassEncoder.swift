// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import QuartzCore

/// Encodes the render passes of one frame: acquires the render target, prepares attachments and the pass plan, and invokes subsystem encoders.
final class RenderFramePassEncoder {
    private let attachments: FrameAttachmentStore
    private let passGraph = RenderPassGraph()
    private let renderGraph: RenderGraph

    init(attachments: FrameAttachmentStore,
         renderGraph: RenderGraph) {
        self.attachments = attachments
        self.renderGraph = renderGraph
    }

    func encode(frameContext: FrameContext,
                acquireTarget: () -> FrameRenderTarget?,
                settings: ImmersiveMapSettings) -> FrameRenderTarget? {
        guard let commandBuffer = frameContext.commandBuffer else {
            frameContext.services.diagnostics.recordSkipReason(.missingCommandBuffer)
            return nil
        }

        // The closure only wraps a target the caller already holds (the live
        // path's display-link drawable, the export path's texture); resolving
        // it after the command-buffer guard keeps the skip diagnostics ordered.
        guard let target = acquireTarget() else {
            frameContext.services.diagnostics.recordSkipReason(.missingDrawable)
            return nil
        }

        recordDisabledLayerSkips(settings: settings,
                                 frameContext: frameContext)

        let passNodes = passGraph.plan(frameContext: frameContext,
                                       settings: settings,
                                       attachments: attachments,
                                       target: target,
                                       renderGraph: renderGraph)

        let signposter = MapSignposts.render
        for passNode in passNodes {
            guard let descriptor = passNode.descriptorProvider.makeRenderPassDescriptor(frameContext: frameContext,
                                                                                       attachments: attachments,
                                                                                       target: target),
                  let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else {
                if let slot = ShadowCascadeSlot.allCases.first(where: { $0.passName == passNode.name }) {
                    frameContext.shadowMapReuse.invalidate(slot)
                }
                continue
            }
            // Names the encoder in GPU captures and Metal System Trace.
            renderEncoder.label = passNode.name.rawValue

            let passSignpostState = signposter.beginInterval("encodePass", "\(passNode.name.rawValue)")
            let passStart = CACurrentMediaTime()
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
            frameContext.diagnostics.recordMetalPass(passNode.name,
                                                     duration: CACurrentMediaTime() - passStart)
            signposter.endInterval("encodePass", passSignpostState)
        }

        return target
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
