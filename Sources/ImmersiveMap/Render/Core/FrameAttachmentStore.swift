// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import CoreGraphics
import Metal

final class FrameAttachmentStore {
    private let metalDevice: MTLDevice
    private let renderSampleCount: Int
    // MSAA color and the depth attachments live only within their render pass
    // (load .clear, store .dontCare/.multisampleResolve), so on Apple TBDR GPUs
    // they need no memory outside tile memory. The one exception is the world
    // depth on a frame whose road names the buildings paint over: with one
    // sample it is stored for the label pass to read (`keptForLabels`).
    private let transientStorageMode: MTLStorageMode
    private var colorTexture: MTLTexture?
    private var postProcessingInputTexture: MTLTexture?
    private var depthTexture: MTLTexture?
    /// The multisampled world depth resolved to one sample for the label
    /// pass to read, on frames that keep it.
    private var sceneDepthResolveTexture: MTLTexture?
    private var overlayDepthTexture: MTLTexture?
    /// The glow's small textures, held only while the glow is on.
    private var bloomTextures: BloomTextures?
    private var shadowMapTexture: MTLTexture?
    private var groundShadowMaskTexture: MTLTexture?
    private var groundShadeHeightsTexture: MTLTexture?
    private var groundShadeCoverageTexture: MTLTexture?

    init(metalDevice: MTLDevice,
         renderSampleCount: Int) {
        self.metalDevice = metalDevice
        self.renderSampleCount = max(1, renderSampleCount)
        // Memoryless keeps these pass-transient attachments entirely in tile
        // memory on Apple-family GPUs; Intel Macs fail the family check and the
        // simulator lacks support, both fall back to .private. Verified on
        // Apple Silicon macOS with the offscreen pixel-comparison suites (an
        // older comment claimed an empty render there; it no longer reproduces).
        #if targetEnvironment(simulator)
        self.transientStorageMode = .private
        #else
        self.transientStorageMode = metalDevice.supportsFamily(.apple1) ? .memoryless : .private
        #endif
    }

    var currentShadowMapTexture: MTLTexture? {
        shadowMapTexture
    }

    var currentGroundShadowMaskTexture: MTLTexture? {
        groundShadowMaskTexture
    }

    var currentPostProcessingInputTexture: MTLTexture? {
        postProcessingInputTexture
    }

    var currentBloomTextures: BloomTextures? {
        bloomTextures
    }

    var sampleCount: Int {
        renderSampleCount
    }

    /// Whether the world depth can be kept for the label pass: always with
    /// one sample, and with several where the GPU resolves depth.
    var supportsSceneDepth: Bool {
        renderSampleCount == 1
            || metalDevice.supportsFamily(.apple3)
            || metalDevice.supportsFamily(.mac2)
    }

    func ensureColorTexture(drawSize: CGSize,
                            pixelFormat: MTLPixelFormat) -> MTLTexture? {
        guard renderSampleCount > 1 else { return nil }

        let width = Int(drawSize.width)
        let height = Int(drawSize.height)
        guard width > 0, height > 0 else { return nil }

        if let colorTexture,
           colorTexture.width == width,
           colorTexture.height == height,
           colorTexture.pixelFormat == pixelFormat,
           colorTexture.sampleCount == renderSampleCount {
            return colorTexture
        }

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: pixelFormat,
                                                                  width: width,
                                                                  height: height,
                                                                  mipmapped: false)
        descriptor.textureType = .type2DMultisample
        descriptor.sampleCount = renderSampleCount
        descriptor.usage = [.renderTarget]
        descriptor.storageMode = transientStorageMode
        let newTexture = metalDevice.makeTexture(descriptor: descriptor)
        newTexture?.label = RenderResourceName.colorTexture.rawValue
        colorTexture = newTexture
        return newTexture
    }

    func ensurePostProcessingInputTexture(drawSize: CGSize,
                                          pixelFormat: MTLPixelFormat) -> MTLTexture? {
        let width = Int(drawSize.width)
        let height = Int(drawSize.height)
        guard width > 0, height > 0 else { return nil }

        if let postProcessingInputTexture,
           postProcessingInputTexture.width == width,
           postProcessingInputTexture.height == height,
           postProcessingInputTexture.pixelFormat == pixelFormat {
            return postProcessingInputTexture
        }

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: pixelFormat,
                                                                  width: width,
                                                                  height: height,
                                                                  mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        let newTexture = metalDevice.makeTexture(descriptor: descriptor)
        newTexture?.label = RenderResourceName.postProcessingInputTexture.rawValue
        postProcessingInputTexture = newTexture
        return newTexture
    }

    /// The glow's textures for a frame of `drawSize`: three that halve from
    /// a quarter of the frame down, and two for the mixes on the way back.
    /// Written by one pass and read by the next, so `.private`.
    func ensureBloomTextures(drawSize: CGSize) -> BloomTextures? {
        var width = (Int(drawSize.width) + BloomTextures.firstDivisor - 1) / BloomTextures.firstDivisor
        var height = (Int(drawSize.height) + BloomTextures.firstDivisor - 1) / BloomTextures.firstDivisor
        guard width > 0, height > 0 else { return nil }

        if let bloomTextures,
           bloomTextures.downs[0].width == width,
           bloomTextures.downs[0].height == height {
            return bloomTextures
        }

        var downs: [MTLTexture] = []
        var ups: [MTLTexture] = []
        let levelCount = 3
        for level in 0..<levelCount {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: BloomTextures.pixelFormat,
                                                                      width: width,
                                                                      height: height,
                                                                      mipmapped: false)
            descriptor.usage = [.renderTarget, .shaderRead]
            descriptor.storageMode = .private
            guard let down = metalDevice.makeTexture(descriptor: descriptor) else { return nil }
            down.label = "BloomDownTexture\(level)"
            downs.append(down)
            // The widest is mixed into the level above it and has no mix of its own.
            if level < levelCount - 1 {
                guard let up = metalDevice.makeTexture(descriptor: descriptor) else { return nil }
                up.label = "BloomUpTexture\(level)"
                ups.append(up)
            }
            width = max(1, (width + 1) / 2)
            height = max(1, (height + 1) / 2)
        }
        let textures = BloomTextures(downs: downs, ups: ups)
        bloomTextures = textures
        return textures
    }

    /// Lets the glow's textures go: the glow is off.
    func releaseBloomTextures() {
        bloomTextures = nil
    }

    /// The world pass's depth. `keptForLabels` on a single-sampled frame
    /// makes it a stored, shader-readable texture the label pass reads
    /// (`sceneDepthTexture`); otherwise it lives in tile memory alone. A
    /// multisampled depth stays transient either way and is resolved into
    /// `ensureSceneDepthResolveTexture` instead.
    func ensureDepthTexture(drawSize: CGSize, keptForLabels: Bool = false) -> MTLTexture? {
        let width = Int(drawSize.width)
        let height = Int(drawSize.height)
        guard width > 0, height > 0 else { return nil }

        let isReadable = keptForLabels && renderSampleCount == 1
        let storageMode = isReadable ? MTLStorageMode.private : transientStorageMode
        if let depthTexture,
           depthTexture.width == width,
           depthTexture.height == height,
           depthTexture.sampleCount == renderSampleCount,
           depthTexture.storageMode == storageMode,
           depthTexture.usage.contains(.shaderRead) == isReadable {
            return depthTexture
        }

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .mapDepthStencil,
                                                                  width: width,
                                                                  height: height,
                                                                  mipmapped: false)
        if renderSampleCount > 1 {
            descriptor.textureType = .type2DMultisample
            descriptor.sampleCount = renderSampleCount
        }
        descriptor.usage = isReadable ? [.renderTarget, .shaderRead] : [.renderTarget]
        descriptor.storageMode = storageMode
        let newTexture = metalDevice.makeTexture(descriptor: descriptor)
        newTexture?.label = RenderResourceName.depthTexture.rawValue
        depthTexture = newTexture
        return newTexture
    }

    /// One sample of the multisampled world depth, resolved at the end of
    /// the world pass for the label pass to read.
    func ensureSceneDepthResolveTexture(drawSize: CGSize) -> MTLTexture? {
        let width = Int(drawSize.width)
        let height = Int(drawSize.height)
        guard width > 0, height > 0 else { return nil }

        if let sceneDepthResolveTexture,
           sceneDepthResolveTexture.width == width,
           sceneDepthResolveTexture.height == height {
            return sceneDepthResolveTexture
        }

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .mapDepthStencil,
                                                                  width: width,
                                                                  height: height,
                                                                  mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        let newTexture = metalDevice.makeTexture(descriptor: descriptor)
        newTexture?.label = "SceneDepthResolveTexture"
        sceneDepthResolveTexture = newTexture
        return newTexture
    }

    func ensureOverlayDepthTexture(drawSize: CGSize) -> MTLTexture? {
        let width = Int(drawSize.width)
        let height = Int(drawSize.height)
        guard width > 0, height > 0 else { return nil }

        if let overlayDepthTexture,
           overlayDepthTexture.width == width,
           overlayDepthTexture.height == height {
            return overlayDepthTexture
        }

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .mapDepthStencil,
                                                                  width: width,
                                                                  height: height,
                                                                  mipmapped: false)
        descriptor.usage = [.renderTarget]
        descriptor.storageMode = transientStorageMode
        let newTexture = metalDevice.makeTexture(descriptor: descriptor)
        newTexture?.label = RenderResourceName.overlayDepthTexture.rawValue
        overlayDepthTexture = newTexture
        return newTexture
    }

    /// Depth of the directional-light passes, a texture array with one
    /// square slice per window (`ShadowCascadeSlot`, near then far), each
    /// slice the attachment of its own plain pass, sampled later by the
    /// world pass: unlike the transient depth attachments it must survive
    /// its pass (`.store`) and be readable, so it is always `.private` with
    /// `.shaderRead`, never memoryless.
    func ensureShadowMapTexture(resolution: Int) -> MTLTexture? {
        guard resolution > 0 else { return nil }

        if let shadowMapTexture,
           shadowMapTexture.width == resolution,
           shadowMapTexture.height == resolution,
           shadowMapTexture.arrayLength == ShadowCascadeAtlas.sliceCount {
            return shadowMapTexture
        }

        let descriptor = MTLTextureDescriptor()
        descriptor.textureType = .type2DArray
        descriptor.arrayLength = ShadowCascadeAtlas.sliceCount
        descriptor.pixelFormat = ShadowCascadeAtlas.depthPixelFormat
        descriptor.width = resolution
        descriptor.height = resolution
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        let newTexture = metalDevice.makeTexture(descriptor: descriptor)
        newTexture?.label = RenderResourceName.shadowMapTexture.rawValue
        shadowMapTexture = newTexture
        return newTexture
    }

    /// The ground shadow mask: the sun's factor and the ground shade's
    /// light, 8 bits each, per mask pixel (a part of the
    /// drawable's resolution, see `GroundShadowMaskPipeline.resolutionScale`),
    /// written by the mask pass and sampled by the flat ground layers of the
    /// world pass. Single-sample and readable, so `.private` (never
    /// memoryless).
    func ensureGroundShadowMaskTexture(drawSize: CGSize) -> MTLTexture? {
        let maskSize = GroundShadowMaskPipeline.maskSize(for: drawSize)
        let width = Int(maskSize.width)
        let height = Int(maskSize.height)
        guard width > 0, height > 0 else { return nil }

        if let groundShadowMaskTexture,
           groundShadowMaskTexture.width == width,
           groundShadowMaskTexture.height == height {
            return groundShadowMaskTexture
        }

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: GroundShadowMaskPipeline.pixelFormat,
                                                                  width: width,
                                                                  height: height,
                                                                  mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        let newTexture = metalDevice.makeTexture(descriptor: descriptor)
        newTexture?.label = RenderResourceName.groundShadowMaskTexture.rawValue
        groundShadowMaskTexture = newTexture
        return newTexture
    }

    /// The ground shade's coverage as the mask pass reads it, nil in a
    /// frame without the shade.
    var currentGroundShadeCoverageTexture: MTLTexture? {
        groundShadeCoverageTexture
    }

    /// The ground shade's heights as its coverage pass reads them.
    var currentGroundShadeHeightsTexture: MTLTexture? {
        groundShadeHeightsTexture
    }

    /// The ground shade's two textures (`GroundShadeWindow`): the heights,
    /// the roofs' depth from straight above, in the shadow map's format so
    /// the casters draw by the pipelines they cast with, and the coverage
    /// made of them, at half the side with its levels. Both are kept
    /// between frames, since the heights are drawn again only when they
    /// change, and both go with `releaseGroundShade` when the shade is off.
    func ensureGroundShadeTextures(resolution: Int) -> (heights: MTLTexture, coverage: MTLTexture)? {
        guard resolution >= 2 else { return nil }
        if let groundShadeHeightsTexture, let groundShadeCoverageTexture,
           groundShadeHeightsTexture.width == resolution {
            return (groundShadeHeightsTexture, groundShadeCoverageTexture)
        }

        let heightsDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: ShadowCascadeAtlas.depthPixelFormat,
                                                                         width: resolution,
                                                                         height: resolution,
                                                                         mipmapped: false)
        heightsDescriptor.usage = [.renderTarget, .shaderRead]
        heightsDescriptor.storageMode = .private
        let coverageSize = GroundShadeWindow.coverageSize(resolution: resolution)
        let coverageDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: GroundShadowMaskPipeline.shadeCoveragePixelFormat,
                                                                          width: coverageSize.side,
                                                                          height: coverageSize.side,
                                                                          mipmapped: false)
        coverageDescriptor.mipmapLevelCount = coverageSize.levels
        coverageDescriptor.usage = [.renderTarget, .shaderRead]
        coverageDescriptor.storageMode = .private
        guard let heights = metalDevice.makeTexture(descriptor: heightsDescriptor),
              let coverage = metalDevice.makeTexture(descriptor: coverageDescriptor) else {
            releaseGroundShade()
            return nil
        }
        heights.label = RenderResourceName.groundShadeHeightsTexture.rawValue
        coverage.label = RenderResourceName.groundShadeCoverageTexture.rawValue
        groundShadeHeightsTexture = heights
        groundShadeCoverageTexture = coverage
        return (heights, coverage)
    }

    /// Lets the ground shade's textures go: a map without the shade holds
    /// none of them.
    func releaseGroundShade() {
        groundShadeHeightsTexture = nil
        groundShadeCoverageTexture = nil
    }

    func reset() {
        colorTexture = nil
        postProcessingInputTexture = nil
        depthTexture = nil
        overlayDepthTexture = nil
        bloomTextures = nil
        shadowMapTexture = nil
        groundShadowMaskTexture = nil
        groundShadeHeightsTexture = nil
        groundShadeCoverageTexture = nil
    }
}
