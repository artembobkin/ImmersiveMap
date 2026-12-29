// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import CoreGraphics
import Metal

/// The post-processing: what is done to the finished world before the
/// overlay (the labels, the tile grid, the pins) is drawn over it.
///
/// The frame draws the world, and then this system carries it through its
/// effects into the frame's target:
///
///     world pass -> input -> [effects] -> frame's target -> overlay
///
/// The renderer calls `plan` for each new scene. When only an effect moves,
/// it calls the plan's `drawOutput` again with the new scene time.
/// The plan (`PostProcessingFramePlan`) has three parts:
/// - the way in is `input`, the texture the world pass draws into in place
///   of the frame's target,
/// - the way out is `drawOutput`, the draws that write the frame's target,
///   the first of the overlay pass,
/// - between the two are `passes`, the system's own render passes.
///
/// The call returns nil when the system is off: the master switch is off
/// (`PostProcessingSettings.isEnabled`) or no effect is on. The world pass
/// then draws straight into the frame's target, and the system holds no
/// texture and runs no pass.
///
/// Boundary: this folder owns everything of the post-processing, the
/// effects (`Effects/`), their pipelines and shaders, and every texture
/// they draw into. Nothing outside names an effect: `RenderPassGraph` turns
/// the plan into passes, and `FrameAttachmentStore` holds no texture of it.
/// An effect knows nothing of the pass plan or of another effect. The
/// effects of the engine are listed in `standardEffects`, and that list is
/// the one place a new effect is added (`PostProcessingEffect`).
final class PostProcessingSystem {
    private let metalDevice: MTLDevice
    private let effects: [any PostProcessingEffect]
    private let carryPipeline: PostProcessingCarryPipeline
    /// The finished world, held only while the system is on.
    private var inputTexture: MTLTexture?
    /// What one rewrite draws and the next reads, held only in a frame
    /// with more than one rewrite: one texture for two rewrites, two to
    /// draw by turns for more.
    private var intermediateTextures: [MTLTexture] = []
    /// Only needed if an animated effect shares a frame with static effects.
    /// Otherwise the input itself is the background of the animation.
    private var backgroundTexture: MTLTexture?
    /// The layers above a moving effect, drawn once on transparent black
    /// when the scene comes to rest. A frame with no overlay needs none.
    private var overlayTexture: MTLTexture?

    init(metalDevice: MTLDevice,
         effects: [any PostProcessingEffect],
         carryPipeline: PostProcessingCarryPipeline) {
        self.metalDevice = metalDevice
        self.effects = effects
        self.carryPipeline = carryPipeline
    }

    /// The system of a renderer, with the engine's effects.
    convenience init(metalDevice: MTLDevice, shared: SharedRenderResources) {
        self.init(metalDevice: metalDevice,
                  effects: Self.standardEffects(metalDevice: metalDevice, shared: shared),
                  carryPipeline: shared.get(PostProcessingCarryPipeline.self))
    }

    /// The engine's effects, in the order they run. A new effect is added
    /// here, and nowhere else outside its own files.
    static func standardEffects(metalDevice: MTLDevice,
                                shared: SharedRenderResources) -> [any PostProcessingEffect] {
        [
            FXAAEffect(pipeline: shared.get(FXAAPipeline.self)),
            BloomEffect(metalDevice: metalDevice, pipeline: shared.get(BloomPipeline.self)),
            CloudEffect(pipeline: shared.get(CloudPipeline.self)),
            WeatherEffect(pipeline: shared.get(WeatherPipeline.self))
        ]
    }

    /// What can stand still while the effects move. An export or a moving
    /// camera takes the direct path through the overlay pass.
    enum Cache {
        case none
        case world
        case worldAndOverlay
    }

    /// The post-processing of one frame, or nil when it is off, see the
    /// type's comment. `pixelFormat` is the frame's target's, which the
    /// input and the textures between the rewrites share.
    func plan(settings: ImmersiveMapSettings.PostProcessingSettings,
              drawSize: CGSize,
              pixelFormat: MTLPixelFormat,
              pixelsPerPoint: CGFloat = 1,
              scene: PostProcessingScene? = nil,
              cache: Cache = .none) -> PostProcessingFramePlan? {
        var enabledEffects: [(any PostProcessingEffect, Float)] = []
        for effect in effects {
            guard settings.isEnabled, effect.isEnabled(in: settings) else {
                effect.releaseResources()
                continue
            }
            // Crossing a zoom threshold can hide an effect temporarily.
            // Keep its loaded assets, but skip its draws and animation.
            let visibility = effect.visibility(in: scene)
            if visibility > 0 {
                enabledEffects.append((effect, visibility))
            }
        }
        guard enabledEffects.isEmpty == false,
              let input = ensureInputTexture(drawSize: drawSize, pixelFormat: pixelFormat) else {
            releaseTextures()
            return nil
        }

        typealias Rewrite = (name: String,
                             draw: (MTLTexture, PostProcessingDestination, MTLRenderCommandEncoder) -> Void)
        var rewrites: [Rewrite] = []
        var additions: [(MTLRenderCommandEncoder) -> Void] = []
        var animations: [(PostProcessingTick, MTLRenderCommandEncoder) -> Void] = []
        // The additions are made of the world as it came in, so their
        // passes come first, before anything is rewritten.
        var passes: [PostProcessingPass] = []
        for (effect, visibility) in enabledEffects {
            let frame = PostProcessingFrame(world: input, drawSize: drawSize, pixelsPerPoint: pixelsPerPoint,
                                            settings: settings, scene: scene, visibility: visibility)
            switch effect.plan(frame: frame) {
            case .rewrite(let draw):
                rewrites.append((effect.name, draw))
            case .addition(let additionPasses, let draw):
                passes.append(contentsOf: additionPasses)
                additions.append(draw)
            case .animation(let draw):
                animations.append(draw)
            case nil:
                effect.releaseResources()
            }
        }
        guard !rewrites.isEmpty || !additions.isEmpty || !animations.isEmpty else {
            releaseTextures()
            return nil
        }

        // Every rewrite but the last draws into a texture the next reads.
        // The last one writes the frame's target.
        var source = input
        let intermediateCount = min(max(rewrites.count - 1, 0), 2)
        if ensureIntermediateTextures(count: intermediateCount, like: input) {
            for (index, rewrite) in rewrites.dropLast().enumerated() {
                let target = intermediateTextures[index % intermediateTextures.count]
                let draw = rewrite.draw
                passes.append(PostProcessingPass(label: rewrite.name, target: target) { [source] encoder in
                    draw(source, .texture, encoder)
                })
                source = target
            }
        } else if let last = rewrites.last {
            // Metal refused a texture between the rewrites: the last one
            // alone still carries the world across.
            rewrites = [last]
        }

        let lastRewrite = rewrites.last?.draw
        let carryPipeline = carryPipeline
        let drawBackground: (MTLRenderCommandEncoder) -> Void = { [source] encoder in
            if let lastRewrite {
                lastRewrite(source, .output, encoder)
            } else {
                // No effect rewrites the picture, and the world still has
                // to reach the frame's target for the additions to lie on.
                carryPipeline.draw(source: source, encoder: encoder)
            }
            for addition in additions {
                addition(encoder)
            }
        }

        let isAnimated = !animations.isEmpty
        overlayTexture = isAnimated && cache == .worldAndOverlay
            ? texture(overlayTexture, like: input, label: "PostProcessingOverlay") : nil
        let canReplay = isAnimated && cache != .none && (cache != .worldAndOverlay || overlayTexture != nil)
        // Keep the final rewrite and additions out of subsequent ticks.
        // If the allocation fails, repeating just these draws still saves
        // the entire world pass and the effects' preparatory passes.
        backgroundTexture = canReplay && (lastRewrite != nil || !additions.isEmpty)
            ? texture(backgroundTexture, like: input, label: "PostProcessingBackground") : nil
        if let backgroundTexture {
            passes.append(PostProcessingPass(label: "Static effects", target: backgroundTexture,
                                             destination: .output, draw: drawBackground))
        }
        let background = backgroundTexture
        let overlay = overlayTexture
        return PostProcessingFramePlan(input: input, passes: passes, isAnimated: isAnimated,
                                       canReplay: canReplay, overlay: overlay) { tick, encoder in
            if let background {
                carryPipeline.draw(source: background, encoder: encoder)
            } else {
                drawBackground(encoder)
            }
            for animation in animations {
                animation(tick, encoder)
            }
            if let overlay {
                carryPipeline.draw(source: overlay, asOverlay: true, encoder: encoder)
            }
        }
    }

    /// Lets go of every texture of the post-processing, the effects' own
    /// included: the renderer frees its memory. The next frame that needs
    /// them makes them again.
    func releaseResources() {
        releaseTextures()
        for effect in effects {
            effect.releaseResources()
        }
    }

    private func releaseTextures() {
        inputTexture = nil
        intermediateTextures = []
        backgroundTexture = nil
        overlayTexture = nil
    }

    private func texture(_ current: MTLTexture?, like input: MTLTexture, label: String) -> MTLTexture? {
        if let current, current.width == input.width, current.height == input.height,
           current.pixelFormat == input.pixelFormat {
            return current
        }
        let texture = makeTexture(width: input.width, height: input.height, pixelFormat: input.pixelFormat)
        texture?.label = label
        return texture
    }

    private func ensureInputTexture(drawSize: CGSize, pixelFormat: MTLPixelFormat) -> MTLTexture? {
        let width = Int(drawSize.width)
        let height = Int(drawSize.height)
        guard width > 0, height > 0 else { return nil }

        if let inputTexture,
           inputTexture.width == width,
           inputTexture.height == height,
           inputTexture.pixelFormat == pixelFormat {
            return inputTexture
        }
        let texture = makeTexture(width: width, height: height, pixelFormat: pixelFormat)
        texture?.label = RenderResourceName.postProcessingInputTexture.rawValue
        inputTexture = texture
        return texture
    }

    /// False when Metal refused one of them. Then none is held.
    private func ensureIntermediateTextures(count: Int, like input: MTLTexture) -> Bool {
        if intermediateTextures.count == count,
           intermediateTextures.allSatisfy({ $0.width == input.width
               && $0.height == input.height
               && $0.pixelFormat == input.pixelFormat }) {
            return true
        }
        intermediateTextures = []
        for index in 0..<count {
            guard let texture = makeTexture(width: input.width,
                                            height: input.height,
                                            pixelFormat: input.pixelFormat) else {
                intermediateTextures = []
                return false
            }
            texture.label = "PostProcessingIntermediateTexture\(index)"
            intermediateTextures.append(texture)
        }
        return true
    }

    /// Written by one pass and read by the next, so `.private`.
    private func makeTexture(width: Int, height: Int, pixelFormat: MTLPixelFormat) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: pixelFormat,
                                                                  width: width,
                                                                  height: height,
                                                                  mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        return metalDevice.makeTexture(descriptor: descriptor)
    }
}

/// The post-processing of one frame, as the pass plan takes it
/// (`RenderPassGraph`): the way in, the passes between, the way out.
struct PostProcessingFramePlan {
    /// The way in: the world pass draws the finished world into it, in
    /// place of the frame's target.
    let input: MTLTexture
    /// The render passes between the world pass and the overlay pass, in
    /// the order they run.
    let passes: [PostProcessingPass]
    /// Keeps the display link awake while an effect moves on its own.
    let isAnimated: Bool
    /// False if the overlay could not be cached. Draw it live in that case.
    let canReplay: Bool
    /// If present, draw the overlay layers here before calling `drawOutput`.
    let overlay: MTLTexture?
    /// The way out: draws the processed picture into the frame's target,
    /// every pixel of it, as the first draws of the overlay pass.
    let drawOutput: (PostProcessingTick, MTLRenderCommandEncoder) -> Void
}
