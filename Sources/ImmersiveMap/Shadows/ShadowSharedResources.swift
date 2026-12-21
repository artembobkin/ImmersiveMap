// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal

/// What the shadows' receivers share: the pipeline of the ground shadow
/// mask (`GroundShadowMaskRenderSubsystem`) and the textures bound in the
/// shadows' slots on a frame without them.
struct ShadowSharedResources: SharedGPUResources {
    let regionClear: ShadowRegionClear
    let groundMaskPipeline: GroundShadowMaskPipeline
    /// Bound at the shadow-map slot when the shadow pass is skipped: receiver
    /// shaders reference the texture statically and Metal validation requires a
    /// bound depth texture even though strength = 0 skips the sampling branch.
    /// One texel per cascade slice, cleared to 1.0 ("lit everywhere")
    /// (`FallbackDepthTexture`).
    let shadowFallbackTexture: MTLTexture
    /// Bound at the ground shadow mask slot of the flat ground pipeline when
    /// the mask pass did not run this frame: the shader guards the read with
    /// the disabled uniform's zero strength, but the binding itself is
    /// mandatory. A 1x1 "lit" texel, filled from the CPU.
    let groundMaskFallbackTexture: MTLTexture

    static func make(_ build: SharedGPUResourceBuild) -> ShadowSharedResources {
        ShadowSharedResources(
            regionClear: ShadowRegionClear(build),
            groundMaskPipeline: GroundShadowMaskPipeline(metalDevice: build.device, library: build.library),
            shadowFallbackTexture: FallbackDepthTexture.make(device: build.device,
                                                             pixelFormat: ShadowCascadeAtlas.depthPixelFormat,
                                                             arrayLength: ShadowCascadeAtlas.sliceCount,
                                                             label: "ShadowFallbackTexture"),
            groundMaskFallbackTexture: makeGroundMaskFallbackTexture(device: build.device))
    }

    /// One lit texel for the ground pipeline's mask slot on frames without
    /// the mask pass. A color texture, so it can be filled from the CPU.
    private static func makeGroundMaskFallbackTexture(device: MTLDevice) -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: GroundShadowMaskPipeline.pixelFormat,
                                                                  width: 1,
                                                                  height: 1,
                                                                  mipmapped: false)
        descriptor.usage = [.shaderRead]
        #if os(macOS)
        descriptor.storageMode = .managed
        #else
        descriptor.storageMode = .shared
        #endif
        let texture = device.makeTexture(descriptor: descriptor)!
        texture.label = "GroundShadowMaskFallbackTexture"
        var lit: UInt8 = 255
        texture.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &lit, bytesPerRow: 1)
        return texture
    }
}

/// The first encoder of both caster layers. A partial pass loads the old
/// slice, resets depth inside one scissor, then leaves that scissor in
/// place for every caster so no neighbouring texel can change.
final class ShadowRegionClear: RenderSubsystem {
    let name = "ShadowRegionClear"
    private let pipeline: MTLRenderPipelineState
    private let depth: MTLDepthStencilState

    init(_ build: SharedGPUResourceBuild) {
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = build.library.makeFunction(name: "shadowRegionClearVertexShader")
        descriptor.depthAttachmentPixelFormat = ShadowCascadeAtlas.depthPixelFormat
        pipeline = try! build.device.makeRenderPipelineState(descriptor: descriptor)

        let state = MTLDepthStencilDescriptor()
        state.depthCompareFunction = .always
        state.isDepthWriteEnabled = true
        depth = build.device.makeDepthStencilState(descriptor: state)!
    }

    func encode(layer: RenderLayer, encoder: MTLRenderCommandEncoder, frameContext: FrameContext) {
        guard let slot = ShadowCascadeSlot(casterLayer: layer),
              let region = frameContext.state[ShadowRenderFrameState.self].regions[slot] else { return }
        encoder.setScissorRect(region.scissor)
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depth)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }
}
