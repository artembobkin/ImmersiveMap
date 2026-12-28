// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import simd

/// Encodes the ground shadow mask pass of the flat presentation: a fullscreen
/// triangle that samples the shadow cascades once per pixel on the ground
/// plane. Runs only when the shadow pass ran this frame (same gate, so the
/// mask and the map can never disagree); the ground layers then read the
/// mask instead of sampling the cascades in every blended layer.
///
/// The ground shade is the mask's second value, the light the roofs around
/// a place leave it (`GroundShadeWindow`). Its coverage is made here of the
/// heights the casters drew, in the pass before the mask's, and the mask
/// reads it. A frame without the shade reads nothing of it.
final class GroundShadowMaskRenderSubsystem: RenderSubsystem {
    let name: String = "GroundShadowMask"

    private let pipeline: GroundShadowMaskPipeline
    private let depthDisabledState: MTLDepthStencilState
    private let shadowMapTextureProvider: () -> MTLTexture?
    private let shadeHeightsTextureProvider: () -> MTLTexture?
    private let shadeCoverageTextureProvider: () -> MTLTexture?
    /// Bound in the coverage's place in a frame without the shade: the
    /// shader reads it only by a strength the frame has not got, but the
    /// binding itself is mandatory.
    private let shadeFallbackTexture: MTLTexture

    init(pipeline: GroundShadowMaskPipeline,
         depthDisabledState: MTLDepthStencilState,
         shadowMapTextureProvider: @escaping () -> MTLTexture?,
         shadeHeightsTextureProvider: @escaping () -> MTLTexture?,
         shadeCoverageTextureProvider: @escaping () -> MTLTexture?,
         shadeFallbackTexture: MTLTexture) {
        self.pipeline = pipeline
        self.depthDisabledState = depthDisabledState
        self.shadowMapTextureProvider = shadowMapTextureProvider
        self.shadeHeightsTextureProvider = shadeHeightsTextureProvider
        self.shadeCoverageTextureProvider = shadeCoverageTextureProvider
        self.shadeFallbackTexture = shadeFallbackTexture
    }

    func encode(layer: RenderLayer, encoder: MTLRenderCommandEncoder, frameContext: FrameContext) {
        if layer == .groundShadeCoverage {
            encodeShadeCoverage(encoder: encoder)
            return
        }
        guard layer == .groundShadowMask,
              frameContext.renderSurfaceMode == .flat,
              let shadowState = ShadowPassGateResolver.resolve(frameContext: frameContext),
              let shadowMapTexture = shadowMapTextureProvider() else {
            return
        }

        pipeline.select(renderEncoder: encoder)
        encoder.setDepthStencilState(depthDisabledState)
        encoder.setCullMode(.none)
        // The pass rasterizes at the mask's own size; the shader maps its
        // pixel back through that size, so the rays land on the same ground
        // points the drawable's pixels would.
        let maskSize = GroundShadowMaskPipeline.maskSize(for: frameContext.drawSize)
        // The shade is read only with its coverage in hand.
        let shadeCoverage = shadowState.groundShade == nil ? nil : shadeCoverageTextureProvider()
        var maskUniform = GroundShadowMaskUniform(
            projectionView: frameContext.cameraMatrices.projectionView,
            viewportSize: SIMD2<Float>(Float(maskSize.width), Float(maskSize.height)),
            unitsPerMeter: shadowState.unitsPerMeter,
            // The soft shadow is the plane's: a ground the relief raises is not on it.
            softness: (frameContext.services.groundRelief?.isActive ?? false) ? 0 : shadowState.groundSoftness,
            groundShade: shadeCoverage == nil ? nil : shadowState.groundShade
        )
        var shadowUniform = shadowState.shadowUniform
        encoder.setFragmentBytes(&maskUniform, length: MemoryLayout<GroundShadowMaskUniform>.stride, index: 0)
        encoder.setFragmentBytes(&shadowUniform, length: MemoryLayout<ShadowUniform>.stride, index: 1)
        encoder.setFragmentTexture(shadowMapTexture, index: 0)
        encoder.setFragmentTexture(shadeCoverage ?? shadeFallbackTexture, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

    /// The first level of the coverage, of the heights drawn in the pass
    /// before this one.
    private func encodeShadeCoverage(encoder: MTLRenderCommandEncoder) {
        guard let heights = shadeHeightsTextureProvider() else { return }
        pipeline.selectShadeFilter(renderEncoder: encoder)
        encoder.setDepthStencilState(depthDisabledState)
        encoder.setCullMode(.none)
        var uniform = GroundShadeFilterUniform()
        encoder.setFragmentBytes(&uniform, length: MemoryLayout<GroundShadeFilterUniform>.stride, index: 0)
        encoder.setFragmentTexture(heights, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

}
