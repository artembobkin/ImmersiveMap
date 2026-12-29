// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import CoreGraphics
import Metal

/// The glow around the bright parts of the world
/// (`PostProcessingSettings.bloomEnabled`): an addition. It is made of the
/// world as it came in, in five passes over small textures of its own
/// (`BloomStep`), and added over the finished picture.
final class BloomEffect: PostProcessingEffect {
    let name = "Bloom"

    private let metalDevice: MTLDevice
    private let pipeline: BloomPipeline
    /// Held only while the glow is on.
    private var textures: BloomTextures?

    init(metalDevice: MTLDevice, pipeline: BloomPipeline) {
        self.metalDevice = metalDevice
        self.pipeline = pipeline
    }

    func isEnabled(in settings: ImmersiveMapSettings.PostProcessingSettings) -> Bool {
        // A glow of no intensity adds nothing, so its passes are not run.
        settings.bloomEnabled && settings.bloomIntensity > 0
    }

    func plan(frame: PostProcessingFrame) -> PostProcessingEffectPlan? {
        guard let textures = ensureTextures(drawSize: frame.drawSize) else {
            return nil
        }
        let pipeline = pipeline
        let world = frame.world
        let settings = frame.settings
        let passes = BloomStep.allCases.map { step in
            PostProcessingPass(label: "\(name) \(step)", target: step.target(in: textures)) { encoder in
                pipeline.draw(step: step,
                              renderEncoder: encoder,
                              worldTexture: world,
                              textures: textures,
                              settings: settings)
            }
        }
        return .addition(passes: passes) { encoder in
            pipeline.drawAdd(renderEncoder: encoder, textures: textures, settings: settings)
        }
    }

    func releaseResources() {
        textures = nil
    }

    /// The glow's textures for a frame of `drawSize`: three that halve from
    /// a quarter of the frame down, and two for the mixes on the way back.
    /// Written by one pass and read by the next, so `.private`.
    private func ensureTextures(drawSize: CGSize) -> BloomTextures? {
        var width = (Int(drawSize.width) + BloomTextures.firstDivisor - 1) / BloomTextures.firstDivisor
        var height = (Int(drawSize.height) + BloomTextures.firstDivisor - 1) / BloomTextures.firstDivisor
        guard width > 0, height > 0 else { return nil }

        if let textures,
           textures.downs[0].width == width,
           textures.downs[0].height == height {
            return textures
        }
        textures = nil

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
        let made = BloomTextures(downs: downs, ups: ups)
        textures = made
        return made
    }
}
