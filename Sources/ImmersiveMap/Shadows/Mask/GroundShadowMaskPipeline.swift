// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import CoreGraphics
import Metal

/// The fullscreen pass that writes the ground shadow mask: per screen pixel
/// the sun's shadow factor in red and the light the ground shade leaves in
/// green, 8 bits each, read by every flat ground layer in the world pass
/// (see GroundShadowMask.metal). Single-sample: the mask is a smooth
/// function of the pixel, not geometry with edges, and the MSAA world pass
/// reads it once per pixel.
final class GroundShadowMaskPipeline {
    static let pixelFormat: MTLPixelFormat = .rg8Unorm
    /// Mask pixels per drawable pixel. Half resolution: the shadow edge is
    /// already a two-texel ramp of a cascade whose texel spans several
    /// screen pixels at street zoom, so a bilinear upsample of a half-size
    /// mask is indistinguishable from a full-size one and the pass costs a
    /// quarter of the fragments. Mirrored by `kGroundShadowMaskScale` in
    /// Tile.metal, where the ground turns its pixel position into mask UV.
    static let resolutionScale: CGFloat = 0.4

    /// The mask size for a drawable, rounded up so the mask always covers it.
    static func maskSize(for drawSize: CGSize) -> CGSize {
        CGSize(width: (drawSize.width * resolutionScale).rounded(.up),
               height: (drawSize.height * resolutionScale).rounded(.up))
    }

    let pipelineState: MTLRenderPipelineState
    private let metalDevice: MTLDevice
    private let library: MTLLibrary
    /// The pass that makes the ground shade's coverage of its heights
    /// (GroundShadeFilter.metal), made when a frame first has the shade:
    /// a map without it compiles nothing of it.
    private var shadeFilterPipelineState: MTLRenderPipelineState?

    init(metalDevice: MTLDevice, library: MTLLibrary) throws {
        self.metalDevice = metalDevice
        self.library = library
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "groundShadowMaskVertexShader")
        descriptor.fragmentFunction = library.makeFunction(name: "groundShadowMaskFragmentShader")
        descriptor.rasterSampleCount = 1
        descriptor.colorAttachments[0].pixelFormat = Self.pixelFormat
        self.pipelineState = try metalDevice.makeRenderPipelineState(descriptor: descriptor)
    }

    func select(renderEncoder: MTLRenderCommandEncoder) {
        renderEncoder.setRenderPipelineState(pipelineState)
    }

    /// The format of the ground shade's coverage: the sky the roofs block
    /// nearby in red and farther away in green.
    static let shadeCoveragePixelFormat: MTLPixelFormat = .rg8Unorm

    func selectShadeFilter(renderEncoder: MTLRenderCommandEncoder) {
        if shadeFilterPipelineState == nil {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "groundShadeFilterVertexShader")
            descriptor.fragmentFunction = library.makeFunction(name: "groundShadeFilterFragmentShader")
            descriptor.rasterSampleCount = 1
            descriptor.colorAttachments[0].pixelFormat = Self.shadeCoveragePixelFormat
            shadeFilterPipelineState = try! metalDevice.makeRenderPipelineState(descriptor: descriptor)
        }
        if let shadeFilterPipelineState {
            renderEncoder.setRenderPipelineState(shadeFilterPipelineState)
        }
    }
}

/// The input of the ground shade's coverage pass. The layout mirrors
/// `GroundShadeFilterUniform` in GroundShadeFilter.metal.
struct GroundShadeFilterUniform {
    /// The height a depth of 0 stands for, in metres.
    var topMeters = Float(GroundShadeWindow.topMeters)
    /// The metres between the depths of 0 and 1.
    var spanMeters = Float(GroundShadeWindow.topMeters + GroundShadeWindow.floorMeters)
}
