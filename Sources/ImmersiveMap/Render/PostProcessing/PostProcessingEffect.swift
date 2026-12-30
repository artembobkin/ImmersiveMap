// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import CoreGraphics
import Metal
import simd

/// One effect of the post-processing (`PostProcessingSystem`): FXAA, the
/// glow, and whatever is added after them.
///
/// To add an effect, write a type of this protocol in `Effects/`, with its
/// pipelines as a shared set of its own (`SharedGPUResources`, listed in
/// `RenderGraphFactory.sharedResourceTypes`) and its shaders in `Shaders/`,
/// and name it in `PostProcessingSystem.standardEffects`. Nothing else of
/// the renderer changes: the pass plan, the attachments and the other
/// effects do not know it.
///
/// An effect holds the textures it draws into itself, makes them when a
/// frame first needs them, and lets them go in `releaseResources`.
protocol PostProcessingEffect: AnyObject {
    /// Names the effect's passes in a GPU capture.
    var name: String { get }

    /// Whether the effect runs by these settings. The system asks only when
    /// the post-processing as a whole is on
    /// (`PostProcessingSettings.isEnabled`).
    func isEnabled(in settings: ImmersiveMapSettings.PostProcessingSettings) -> Bool

    /// Visibility at this camera. At zero the effect needs no world
    /// texture, no draw and no animation tick.
    func visibility(in scene: PostProcessingScene?) -> Float

    /// The effect's part of the frame, or nil when it cannot draw in it (a
    /// texture Metal refused): the frame then goes on without it.
    func plan(frame: PostProcessingFrame) -> PostProcessingEffectPlan?

    /// Lets go of the textures the effect holds: it is off, or the renderer
    /// frees its memory.
    func releaseResources()
}

extension PostProcessingEffect {
    func visibility(in scene: PostProcessingScene?) -> Float { 1 }
    func releaseResources() {}
}

/// Projection data for effects tied to the camera. Cached draws never
/// retain the frame context, its command buffer or the scene resources.
struct PostProcessingScene {
    let surface: ViewMode
    let globe: GlobeUniform
    let flat: FlatRenderState
    let eye: SIMD3<Float>
    let projectionView: matrix_float4x4
    let light: ImmersiveMapSettings.GlobeLightSettings
    let zoom: Double
    let presentation: ImmersiveMapSettings.PresentationSettings

    /// The world origin is on the front of the globe, one radius from
    /// its center. Used only while the surface is spherical.
    var eyeInGlobeRadii: SIMD3<Float> {
        eye / globe.radius + SIMD3<Float>(0, 0, 1)
    }

    init(_ frame: FrameContext) {
        surface = frame.renderSurfaceMode
        globe = frame.globeRenderUniform
        flat = frame.flatRenderState
        eye = frame.cameraEye
        projectionView = frame.cameraMatrices.projectionView
        light = frame.services.settings.scene.globeLight
        zoom = frame.zoom
        presentation = frame.services.settings.presentation
    }
}

/// One frame as an effect sees it.
struct PostProcessingFrame {
    /// The finished world, as the world pass drew it: the system's input.
    let world: MTLTexture
    /// The size of the frame's target and of `world`, in pixels.
    let drawSize: CGSize
    /// Screen-space effects move in points at every display scale.
    let pixelsPerPoint: CGFloat
    let settings: ImmersiveMapSettings.PostProcessingSettings
    let scene: PostProcessingScene?
    let visibility: Float
}

/// What can change between two draws of the same scene. An animated
/// effect reads its live controls here, even while the camera is still.
struct PostProcessingTick {
    let time: TimeInterval
    let settings: ImmersiveMapSettings.PostProcessingSettings
}

extension ImmersiveMapSettings.PostProcessingSettings {
    var hasClouds: Bool {
        cloudsEnabled && cloudCoverage.isFinite && cloudCoverage > 0
    }

    var hasPrecipitation: Bool {
        weather != .clear && weatherIntensity.isFinite && weatherIntensity > 0
    }

    /// The cached scene can follow slider changes while the same draws
    /// remain active. Adding or removing a draw needs a new frame plan.
    func canUpdateAnimation(to next: Self) -> Bool {
        guard isEnabled, hasClouds || hasPrecipitation,
              hasClouds == next.hasClouds, hasPrecipitation == next.hasPrecipitation else { return false }
        var updated = self
        updated.cloudCoverage = next.cloudCoverage
        updated.weather = next.weather
        updated.weatherIntensity = next.weatherIntensity
        updated.weatherWind = next.weatherWind
        return updated == next
    }
}

/// Where a draw of the post-processing lands. A pipeline is built for one
/// of the two (`PostProcessingPipelineStates`), since the attachments differ.
enum PostProcessingDestination {
    /// A texture of the post-processing's own, in a pass with no depth.
    case texture
    /// The frame's target, in the overlay pass, over that pass's depth,
    /// which the draw neither tests nor writes.
    case output
}

/// What an effect does to a frame.
enum PostProcessingEffectPlan {
    /// The effect rewrites the picture: it reads the picture so far and
    /// writes every pixel of the next one. The rewrites run in the order of
    /// the effects, the first reading the world and the last writing the
    /// frame's target. `draw` is called once, with the texture to read and
    /// the kind of place it draws into.
    case rewrite(draw: (_ source: MTLTexture,
                        _ destination: PostProcessingDestination,
                        _ encoder: MTLRenderCommandEncoder) -> Void)

    /// The effect adds something over the finished picture. It makes it of
    /// the world as it came in, in `passes` of its own, each into a texture
    /// it owns, and `draw` blends the result over the frame's target after
    /// the last rewrite (a pipeline for `PostProcessingDestination.output`).
    case addition(passes: [PostProcessingPass],
                  draw: (_ encoder: MTLRenderCommandEncoder) -> Void)

    /// An addition that moves even while the world stands still. These
    /// draws run after all static additions so that only the animation
    /// needs a new time, and its background can be kept.
    case animation(draw: (_ tick: PostProcessingTick, _ encoder: MTLRenderCommandEncoder) -> Void)
}

/// A render pass of the post-processing between the world pass and the
/// overlay pass. It writes every texel of its target.
struct PostProcessingPass {
    /// Names the pass in a GPU capture.
    let label: String
    let target: MTLTexture
    /// A cached composite uses the output pipelines, which expect the
    /// overlay's depth and stencil attachments.
    var destination: PostProcessingDestination = .texture
    let draw: (MTLRenderCommandEncoder) -> Void
}
