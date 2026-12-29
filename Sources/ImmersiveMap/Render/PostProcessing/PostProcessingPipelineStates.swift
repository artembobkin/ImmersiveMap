// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal

/// The pipeline of one fullscreen draw of the post-processing, built for
/// both places such a draw can land (`PostProcessingDestination`): the
/// vertex stage is the post-processing's own triangle
/// (`postProcessingVertexShader`), the fragment stage is the effect's.
struct PostProcessingPipelineStates {
    private let texture: MTLRenderPipelineState
    private let output: MTLRenderPipelineState

    /// `pixelFormat` is the frame's target's, which the input and the
    /// textures between the rewrites share.
    init(fragment: String, build: SharedGPUResourceBuild) throws {
        texture = try Self.makeState(fragment: fragment,
                                     pixelFormat: build.pixelFormat,
                                     destination: .texture,
                                     build: build)
        output = try Self.makeState(fragment: fragment,
                                    pixelFormat: build.pixelFormat,
                                    destination: .output,
                                    build: build)
    }

    func state(for destination: PostProcessingDestination) -> MTLRenderPipelineState {
        switch destination {
        case .texture: texture
        case .output: output
        }
    }

    enum Blend {
        case replace
        case add
        /// Premultiplied colour over the map, masked by its coverage.
        case overMap
        /// An overlay already drawn on a transparent background.
        case premultiplied
    }

    /// One pipeline, for an effect that draws into one kind of place only.
    static func makeState(fragment: String,
                          vertex: String = "postProcessingVertexShader",
                          pixelFormat: MTLPixelFormat,
                          destination: PostProcessingDestination,
                          blend: Blend = .replace,
                          build: SharedGPUResourceBuild) throws -> MTLRenderPipelineState {
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = fragment
        descriptor.vertexFunction = build.library.makeFunction(name: vertex)
        descriptor.fragmentFunction = build.library.makeFunction(name: fragment)
        let attachment = descriptor.colorAttachments[0]!
        attachment.pixelFormat = pixelFormat
        if destination == .output {
            // The overlay pass's depth, which the draw neither tests nor
            // writes (`RenderPassGraph`).
            descriptor.depthAttachmentPixelFormat = .mapDepthStencil
            descriptor.stencilAttachmentPixelFormat = .mapDepthStencil
        }
        switch blend {
        case .replace:
            break
        case .add, .overMap:
            // With transparent space the target alpha is the map's
            // coverage. Neither the glow nor precipitation changes it.
            attachment.isBlendingEnabled = true
            attachment.sourceRGBBlendFactor = blend == .add ? .one : .destinationAlpha
            attachment.destinationRGBBlendFactor = blend == .add ? .one : .oneMinusSourceAlpha
            attachment.sourceAlphaBlendFactor = .zero
            attachment.destinationAlphaBlendFactor = .one
        case .premultiplied:
            attachment.setAlphaBlending()
            attachment.sourceRGBBlendFactor = .one
        }
        return try build.device.makeRenderPipelineState(descriptor: descriptor)
    }
}

/// Carries a picture into the frame's target as it is: the system's own
/// draw for a frame in which no effect rewrites the picture
/// (`PostProcessingSystem.plan`).
final class PostProcessingCarryPipeline {
    private let state: MTLRenderPipelineState
    private let overlayState: MTLRenderPipelineState

    init(build: SharedGPUResourceBuild) throws {
        state = try PostProcessingPipelineStates.makeState(fragment: "postProcessingCarryFragmentShader",
                                                           pixelFormat: build.pixelFormat,
                                                           destination: .output,
                                                           build: build)
        overlayState = try PostProcessingPipelineStates.makeState(fragment: "postProcessingCarryFragmentShader",
                                                                  pixelFormat: build.pixelFormat,
                                                                  destination: .output,
                                                                  blend: .premultiplied,
                                                                  build: build)
    }

    func draw(source: MTLTexture, asOverlay: Bool = false, encoder: MTLRenderCommandEncoder) {
        encoder.setRenderPipelineState(asOverlay ? overlayState : state)
        encoder.setFragmentTexture(source, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }
}

/// Shared by every renderer of the process (`SharedRenderResources`).
extension PostProcessingCarryPipeline: SharedGPUResources {
    static func make(_ build: SharedGPUResourceBuild) throws -> PostProcessingCarryPipeline {
        try PostProcessingCarryPipeline(build: build)
    }
}
