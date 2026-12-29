// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import QuartzCore

final class RenderPassGraph {
    static func isWorldLayer(_ layer: RenderLayer) -> Bool {
        switch layer {
        case .starfield, .globeVectorSurface, .globeCap,
             .placementStencil, .flatMapSurface, .flatMapRoads, .appLayers, .surfaceLabels, .buildingExtrusion,
             .sceneModels, .horizon:
            return true
        case .shadowCasters, .farShadowCasters, .groundShadeCasters, .groundShadeCoverage,
             .groundShadowMask,
             .labels, .tileGrid, .pins, .debugOverlay:
            return false
        }
    }

    static func isOverlayLayer(_ layer: RenderLayer) -> Bool {
        switch layer {
        case .labels, .tileGrid, .pins, .debugOverlay:
            return true
        case .shadowCasters, .farShadowCasters, .groundShadeCasters, .groundShadeCoverage,
             .groundShadowMask, .starfield,
             .globeVectorSurface, .globeCap, .placementStencil, .flatMapSurface, .flatMapRoads, .appLayers,
             .surfaceLabels, .buildingExtrusion, .sceneModels, .horizon:
            return false
        }
    }


    /// The world pass draw order for the frame. The planner lists the flat
    /// layers ground first; the order flips so the opaque buildings write
    /// depth before the ground is drawn and every ground fragment under a
    /// building fails its depth test unshaded (the ground writes only its
    /// rank band, farther than any building, so the flip changes nothing
    /// else).
    static func worldLayerOrder(_ layers: [RenderLayer]) -> [RenderLayer] {
        guard let surfaceIndex = layers.firstIndex(of: .flatMapSurface),
              let buildingIndex = layers.firstIndex(of: .buildingExtrusion),
              surfaceIndex < buildingIndex else {
            return layers
        }
        var ordered = layers
        ordered.remove(at: buildingIndex)
        ordered.insert(.buildingExtrusion, at: surfaceIndex)
        return ordered
    }

    /// Depth-only pass of the directional light into one window's slice of
    /// the shadow map. Ignores the drawable target: the map is a
    /// fixed-resolution offscreen depth texture that must be stored for
    /// sampling by the world pass. A plain pass into one slice, never a
    /// layered one.
    private final class ShadowMapDescriptorProvider: RenderPassDescriptorProvider {
        private let slot: ShadowCascadeSlot

        init(slot: ShadowCascadeSlot) {
            self.slot = slot
        }

        func makeRenderPassDescriptor(frameContext: FrameContext,
                                      attachments: FrameAttachmentStore,
                                      target _: FrameRenderTarget?) -> MTLRenderPassDescriptor? {
            guard let shadowState = ShadowPassGateResolver.resolve(frameContext: frameContext),
                  shadowState.slots.contains(slot),
                  let shadowMapTexture = attachments.ensureShadowMapTexture(resolution: shadowState.mapResolution) else {
                return nil
            }

            let descriptor = MTLRenderPassDescriptor()
            descriptor.depthAttachment.texture = shadowMapTexture
            descriptor.depthAttachment.slice = slot.rawValue
            descriptor.depthAttachment.loadAction = .clear
            descriptor.depthAttachment.storeAction = .store
            descriptor.depthAttachment.clearDepth = 1.0
            return descriptor
        }
    }

    /// The ground shade's heights: the depth of the roofs from straight
    /// above, cleared to the floor and stored for the coverage pass.
    private final class GroundShadeHeightsDescriptorProvider: RenderPassDescriptorProvider {
        func makeRenderPassDescriptor(frameContext _: FrameContext,
                                      attachments: FrameAttachmentStore,
                                      target _: FrameRenderTarget?) -> MTLRenderPassDescriptor? {
            guard let heights = attachments.currentGroundShadeHeightsTexture else { return nil }
            let descriptor = MTLRenderPassDescriptor()
            descriptor.depthAttachment.texture = heights
            descriptor.depthAttachment.loadAction = .clear
            descriptor.depthAttachment.storeAction = .store
            descriptor.depthAttachment.clearDepth = 1.0
            return descriptor
        }
    }

    /// The first level of the ground shade's coverage, fully overwritten by
    /// one fullscreen triangle. The levels under it are made after the pass.
    private final class GroundShadeCoverageDescriptorProvider: RenderPassDescriptorProvider {
        func makeRenderPassDescriptor(frameContext _: FrameContext,
                                      attachments: FrameAttachmentStore,
                                      target _: FrameRenderTarget?) -> MTLRenderPassDescriptor? {
            guard let coverage = attachments.currentGroundShadeCoverageTexture else { return nil }
            let descriptor = MTLRenderPassDescriptor()
            descriptor.colorAttachments[0].texture = coverage
            descriptor.colorAttachments[0].level = 0
            descriptor.colorAttachments[0].loadAction = .dontCare
            descriptor.colorAttachments[0].storeAction = .store
            return descriptor
        }
    }

    /// The ground shadow mask: a single-sample 8-bit target the size of the
    /// drawable, fully overwritten by one fullscreen triangle (so nothing to
    /// load) and stored for the world pass to read.
    private final class GroundShadowMaskDescriptorProvider: RenderPassDescriptorProvider {
        func makeRenderPassDescriptor(frameContext: FrameContext,
                                      attachments: FrameAttachmentStore,
                                      target _: FrameRenderTarget?) -> MTLRenderPassDescriptor? {
            guard frameContext.renderSurfaceMode == .flat,
                  ShadowPassGateResolver.resolve(frameContext: frameContext) != nil,
                  let maskTexture = attachments.ensureGroundShadowMaskTexture(drawSize: frameContext.drawSize) else {
                return nil
            }

            let descriptor = MTLRenderPassDescriptor()
            descriptor.colorAttachments[0].texture = maskTexture
            descriptor.colorAttachments[0].loadAction = .dontCare
            descriptor.colorAttachments[0].storeAction = .store
            return descriptor
        }
    }

    private final class WorldDescriptorProvider: RenderPassDescriptorProvider {
        private let clearColor: MTLClearColor
        private let depthTexture: MTLTexture?
        /// Where the world's depth is kept for the label pass: the depth
        /// texture itself (stored) with one sample, a resolve target with
        /// several; nil drops it when the pass ends, as always.
        private let sceneDepthTexture: MTLTexture?
        /// The post-processing's input, in a frame that has it: the world
        /// is drawn there in place of the frame's target.
        private let postProcessingInput: MTLTexture?
        private let usesMultisampleResolve: Bool

        init(clearColor: MTLClearColor,
             depthTexture: MTLTexture?,
             sceneDepthTexture: MTLTexture? = nil,
             postProcessingInput: MTLTexture?,
             usesMultisampleResolve: Bool) {
            self.clearColor = clearColor
            self.depthTexture = depthTexture
            self.sceneDepthTexture = sceneDepthTexture
            self.postProcessingInput = postProcessingInput
            self.usesMultisampleResolve = usesMultisampleResolve
        }

        func makeRenderPassDescriptor(frameContext: FrameContext,
                                      attachments: FrameAttachmentStore,
                                      target: FrameRenderTarget?) -> MTLRenderPassDescriptor? {
            guard let target else {
                return nil
            }

            let outputTexture = postProcessingInput ?? target.texture

            let descriptor = MTLRenderPassDescriptor()
            if usesMultisampleResolve {
                guard let colorTexture = attachments.ensureColorTexture(
                    drawSize: frameContext.drawSize,
                    pixelFormat: target.texture.pixelFormat
                ) else {
                    return nil
                }
                descriptor.colorAttachments[0].texture = colorTexture
                descriptor.colorAttachments[0].resolveTexture = outputTexture
                descriptor.colorAttachments[0].storeAction = .multisampleResolve
            } else {
                descriptor.colorAttachments[0].texture = outputTexture
                descriptor.colorAttachments[0].storeAction = .store
            }
            descriptor.colorAttachments[0].loadAction = .clear
            descriptor.colorAttachments[0].clearColor = clearColor
            if let depthTexture {
                descriptor.depthAttachment.texture = depthTexture
                descriptor.depthAttachment.loadAction = .clear
                descriptor.depthAttachment.storeAction = .dontCare
                descriptor.depthAttachment.clearDepth = 1.0
                if let sceneDepthTexture {
                    if sceneDepthTexture === depthTexture {
                        descriptor.depthAttachment.storeAction = .store
                    } else {
                        // One sample serves: a road name is cut at a
                        // building's edge to the pixel, not the sample.
                        descriptor.depthAttachment.resolveTexture = sceneDepthTexture
                        descriptor.depthAttachment.depthResolveFilter = .sample0
                        descriptor.depthAttachment.storeAction = .multisampleResolve
                    }
                }
                // The stencil half of the texture carries the sphere's
                // tile-priority marks and the flat map's surface bits
                // (TileSourceStencilPriority): cleared to 0, never stored.
                descriptor.stencilAttachment.texture = depthTexture
                descriptor.stencilAttachment.loadAction = .clear
                descriptor.stencilAttachment.storeAction = .dontCare
                descriptor.stencilAttachment.clearStencil = 0
            }
            return descriptor
        }
    }

    /// One of the post-processing's own passes: into the texture the pass
    /// names, every texel written, stored for the pass that reads it.
    private final class PostProcessingDescriptorProvider: RenderPassDescriptorProvider {
        private let texture: MTLTexture
        private let destination: PostProcessingDestination

        init(pass: PostProcessingPass) {
            self.texture = pass.target
            self.destination = pass.destination
        }

        func makeRenderPassDescriptor(frameContext _: FrameContext,
                                      attachments: FrameAttachmentStore,
                                      target _: FrameRenderTarget?) -> MTLRenderPassDescriptor? {
            if destination == .output {
                return RenderPassGraph.overlayDescriptor(texture: texture, attachments: attachments)
            }
            let descriptor = MTLRenderPassDescriptor()
            descriptor.colorAttachments[0].texture = texture
            descriptor.colorAttachments[0].loadAction = .dontCare
            descriptor.colorAttachments[0].storeAction = .store
            return descriptor
        }
    }

    private final class OverlayDescriptorProvider: RenderPassDescriptorProvider {
        /// False when the pass begins with the post-processing's output,
        /// which writes every pixel of the target: what the target held is
        /// not read, so the world's colour is stored once and never loaded
        /// back.
        private let loadsColor: Bool
        private let overlay: MTLTexture?

        init(loadsColor: Bool, overlay: MTLTexture? = nil) {
            self.loadsColor = loadsColor
            self.overlay = overlay
        }

        func makeRenderPassDescriptor(frameContext _: FrameContext,
                                      attachments: FrameAttachmentStore,
                                      target: FrameRenderTarget?) -> MTLRenderPassDescriptor? {
            guard let texture = overlay ?? target?.texture,
                  let descriptor = RenderPassGraph.overlayDescriptor(texture: texture, attachments: attachments) else {
                return nil
            }
            if overlay != nil {
                descriptor.colorAttachments[0].loadAction = .clear
                descriptor.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
            } else if loadsColor {
                descriptor.colorAttachments[0].loadAction = .load
            }
            return descriptor
        }
    }

    /// The same attachments serve a full frame and a tick that only
    /// composites the previous frame's textures with a new effect time.
    static func overlayDescriptor(texture: MTLTexture, attachments: FrameAttachmentStore) -> MTLRenderPassDescriptor? {
        let size = CGSize(width: texture.width, height: texture.height)
        guard let depth = attachments.ensureOverlayDepthTexture(drawSize: size) else { return nil }
        let descriptor = MTLRenderPassDescriptor()
        descriptor.colorAttachments[0].texture = texture
        descriptor.colorAttachments[0].loadAction = .dontCare
        descriptor.colorAttachments[0].storeAction = .store
        descriptor.depthAttachment.texture = depth
        descriptor.depthAttachment.loadAction = .clear
        descriptor.depthAttachment.storeAction = .dontCare
        descriptor.depthAttachment.clearDepth = 1.0
        descriptor.stencilAttachment.texture = depth
        descriptor.stencilAttachment.loadAction = .clear
        descriptor.stencilAttachment.storeAction = .dontCare
        descriptor.stencilAttachment.clearStencil = 0
        return descriptor
    }

    func plan(frameContext: FrameContext,
              settings: ImmersiveMapSettings,
              attachments: FrameAttachmentStore,
              target: FrameRenderTarget,
              renderGraph: RenderGraph,
              postProcessing: PostProcessingSystem,
              cacheScene: Bool) -> (nodes: [RenderPassNode], postProcessing: PostProcessingFramePlan?) {
        // A label layer that reads the world's depth (the road names under
        // the buildings) keeps it past the world pass, on those frames only.
        let keepsSceneDepth = frameContext.state[SceneDepthFrameState.self].isRequestedForLabels
            && attachments.supportsSceneDepth
        let depthTexture = attachments.ensureDepthTexture(drawSize: frameContext.drawSize,
                                                          keptForLabels: keepsSceneDepth)
        var sceneDepthTexture: MTLTexture?
        if keepsSceneDepth {
            sceneDepthTexture = attachments.sampleCount > 1
                ? attachments.ensureSceneDepthResolveTexture(drawSize: frameContext.drawSize)
                : depthTexture
        }
        frameContext.state[SceneDepthFrameState.self].texture = sceneDepthTexture

        let clearColor = RenderFrameClearColor.make(transition: frameContext.transition,
                                                    settings: settings,
                                                    zoom: frameContext.planningZoom,
                                                    mapColor: frameContext.services.baseColors.map)
        let layerAvailability = renderGraph.passAvailability(settings: settings,
                                                             renderSurfaceMode: frameContext.renderSurfaceMode)
        let layerPlan = RenderLayerPlanner.plan(availability: layerAvailability)
            .filter(\.enabled)
            .map(\.layer)

        var nodes: [RenderPassNode] = []
        // A frame without the ground shade holds nothing of it.
        if frameContext.renderSurfaceMode != .flat
            || ShadowPassGateResolver.resolve(frameContext: frameContext)?.groundShade == nil {
            attachments.releaseGroundShade()
            frameContext.shadowMapReuse.forgetGroundShade()
        }
        // The shadow map goes first: the world pass samples it. The gate skips the pass entirely when shadows are off
        // or the frame has no casters, and the receivers then bind the fallback
        // texture with a disabled uniform (same resolver on both sides).
        if let shadowState = ShadowPassGateResolver.resolve(frameContext: frameContext),
           let shadowMapTexture = attachments.ensureShadowMapTexture(resolution: shadowState.mapResolution) {
            // The sun is static and the buildings do not move: a window's
            // caster pass runs only when its rendered slice went stale
            // (fresh fit, new caster tile, new texture, or animating model
            // casters); otherwise the receivers keep sampling the slice
            // rendered some frames ago through matrices re-materialized for
            // this frame. The near window follows the camera and refits
            // often, the far one seldom, and each runs on its own. A change
            // of the casters alone (a tile landing, a rise step) is drawn
            // by the two windows by turns, one of them a frame late.
            for slot in frameContext.shadowMapReuse.planShadowRenders(frameContext: frameContext,
                                                                      texture: shadowMapTexture,
                                                                      slots: shadowState.slots) {
                nodes.append(RenderPassNode(name: slot.passName,
                                            descriptorProvider: ShadowMapDescriptorProvider(slot: slot),
                                            layers: [slot.casterLayer]))
            }
            // The ground shade's heights and its coverage come before the
            // mask that reads them, and only when they went stale: the
            // window moved or a caster came, went or rose. Without the
            // shade nothing of it is held or drawn.
            if frameContext.renderSurfaceMode == .flat,
               let shade = shadowState.groundShade,
               let shadeTextures = attachments.ensureGroundShadeTextures(resolution: shade.resolution) {
                if frameContext.shadowMapReuse.planGroundShadeRender(frameContext: frameContext,
                                                                     window: shade,
                                                                     texture: shadeTextures.heights) {
                    nodes.append(RenderPassNode(name: .groundShadeHeights,
                                                descriptorProvider: GroundShadeHeightsDescriptorProvider(),
                                                layers: [.groundShadeCasters]))
                    let coverage = shadeTextures.coverage
                    nodes.append(RenderPassNode(name: .groundShadeCoverage,
                                                descriptorProvider: GroundShadeCoverageDescriptorProvider(),
                                                layers: [.groundShadeCoverage],
                                                afterPass: { commandBuffer in
                        // Every level is the 2x2 mean of the one over it.
                        guard coverage.mipmapLevelCount > 1,
                              let blit = commandBuffer.makeBlitCommandEncoder() else { return }
                        blit.generateMipmaps(for: coverage)
                        blit.endEncoding()
                    }))
                }
            }
            // The ground shadow mask follows the map it samples: one lookup
            // per pixel on the ground plane (two in the band between the
            // windows), read by every blended ground layer of the world
            // pass instead of a lookup per layer.
            if frameContext.renderSurfaceMode == .flat,
               attachments.ensureGroundShadowMaskTexture(drawSize: frameContext.drawSize) != nil {
                nodes.append(RenderPassNode(name: .groundShadowMask,
                                            descriptorProvider: GroundShadowMaskDescriptorProvider(),
                                            layers: [.groundShadowMask]))
            }
        }
        let worldLayers = Self.worldLayerOrder(layerPlan.filter(Self.isWorldLayer))
        var overlayLayers = layerPlan.filter(Self.isOverlayLayer)
        // The post-processing of the frame, or nil when it is off: the
        // world then goes straight into the target (`PostProcessingSystem`).
        let cache: PostProcessingSystem.Cache = cacheScene ? (overlayLayers.isEmpty ? .world : .worldAndOverlay) : .none
        let postProcessingPlan = postProcessing.plan(settings: settings.postProcessing,
                                                     drawSize: frameContext.drawSize,
                                                     pixelFormat: target.texture.pixelFormat,
                                                     pixelsPerPoint: frameContext.pixelsPerPoint,
                                                     scene: PostProcessingScene(frameContext),
                                                     cache: cache)

        nodes.append(RenderPassNode(name: .world,
                                    descriptorProvider: WorldDescriptorProvider(clearColor: clearColor,
                                                                                depthTexture: depthTexture,
                                                                                sceneDepthTexture: sceneDepthTexture,
                                                                                postProcessingInput: postProcessingPlan?.input,
                                                                                usesMultisampleResolve: attachments.sampleCount > 1),
                                    layers: worldLayers))
        for pass in postProcessingPlan?.passes ?? [] {
            nodes.append(RenderPassNode(name: .postProcessing,
                                        descriptorProvider: PostProcessingDescriptorProvider(pass: pass),
                                        layers: [],
                                        draw: { encoder in
                // Names the pass in a GPU capture: the passes share an encoder label.
                encoder.pushDebugGroup(pass.label)
                pass.draw(encoder)
                encoder.popDebugGroup()
            }))
        }
        // The overlay always keeps its own pass over its own cleared depth:
        // the labels draw fill and halo in one pass and use that depth to
        // keep a later glyph's halo off an earlier glyph's fill
        // (TextShader.metal), which the world pass's depth, full of the
        // ground's layer ranks and the buildings, cannot host.
        //
        // Normally the output starts this pass in place of loading the
        // target. For a cached animation, draw labels and pins separately
        // so they stay above it without retaining any frame-slot buffers.
        if let overlay = postProcessingPlan?.overlay {
            nodes.append(RenderPassNode(name: .overlay,
                                        descriptorProvider: OverlayDescriptorProvider(loadsColor: false, overlay: overlay),
                                        layers: overlayLayers))
            overlayLayers = []
        }
        if overlayLayers.isEmpty == false || postProcessingPlan != nil {
            var draw: ((MTLRenderCommandEncoder) -> Void)?
            if let drawOutput = postProcessingPlan?.drawOutput {
                let tick = PostProcessingTick(time: frameContext.time, settings: settings.postProcessing)
                draw = { encoder in
                    encoder.pushDebugGroup("postProcessingOutput")
                    drawOutput(tick, encoder)
                    encoder.popDebugGroup()
                }
            }
            nodes.append(RenderPassNode(name: postProcessingPlan?.overlay == nil ? .overlay : .postProcessing,
                                        descriptorProvider: OverlayDescriptorProvider(loadsColor: postProcessingPlan == nil),
                                        layers: overlayLayers,
                                        draw: draw))
        }
        return (nodes, postProcessingPlan)
    }
}
