// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal

/// The placement prepass pipelines (`PlacementStencilRenderSubsystem`):
/// the raster tile's grid through the raster tile's vertex functions
/// (TileRaster.metal), on the plane and on the relief, on the resting
/// sphere and in the morph, with no fragment function and every color
/// attachment's write mask empty, so the draws touch nothing but the
/// stencil, where they write the planner's marks before the ground draws.
final class PlacementStencilPipeline {
    let flatPipelineState: MTLRenderPipelineState
    /// The grid raised by the terrain bound at vertex texture 0 and buffer
    /// 9, as the raster tile's relief draw binds it.
    let flatReliefPipelineState: MTLRenderPipelineState
    let spherePurePipelineState: MTLRenderPipelineState
    let sphereMorphPipelineState: MTLRenderPipelineState
    /// The screen at the far plane, depth only: puts the depth the
    /// relief's marks were tested against back to the cleared far plane
    /// before the ground draws (`placementDepthResetVertexShader`).
    let depthResetPipelineState: MTLRenderPipelineState

    init(metalDevice: MTLDevice,
         pixelFormat: MTLPixelFormat,
         library: MTLLibrary,
         sampleCount: Int = 1) throws {
        func state(label: String, vertex: String, relief: Bool = false) throws -> MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = label
            let values = MTLFunctionConstantValues()
            var reliefValue = relief
            values.setConstantValue(&reliefValue, type: .bool, index: 0)
            descriptor.vertexFunction = try library.makeFunction(name: vertex, constantValues: values)
            descriptor.fragmentFunction = nil
            descriptor.rasterSampleCount = sampleCount
            descriptor.colorAttachments[0].pixelFormat = pixelFormat
            descriptor.colorAttachments[0].writeMask = []
            descriptor.depthAttachmentPixelFormat = .mapDepthStencil
            descriptor.stencilAttachmentPixelFormat = .mapDepthStencil
            return try metalDevice.makeRenderPipelineState(descriptor: descriptor)
        }
        flatPipelineState = try state(label: "PlacementStencilFlat", vertex: "tileRasterFlatVertexShader")
        flatReliefPipelineState = try state(label: "PlacementStencilFlatRelief", vertex: "tileRasterFlatVertexShader", relief: true)
        spherePurePipelineState = try state(label: "PlacementStencilSpherePure", vertex: "tileRasterSpherePureVertexShader")
        sphereMorphPipelineState = try state(label: "PlacementStencilSphereMorph", vertex: "tileRasterSphereMorphVertexShader")
        depthResetPipelineState = try state(label: "PlacementDepthReset", vertex: "placementDepthResetVertexShader")
    }
}
