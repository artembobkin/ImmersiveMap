// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import ImmersiveMap
import Metal
import simd

/// The two baked atlases on the GPU, the bold and the thin: every glyph
/// is there from the start, so holding one is a look into the table and
/// releasing one is nothing.
final class BakedGlyphAtlas: GlyphAtlas, @unchecked Sendable {
    private let source: BakedGlyphSource
    private let boldTexture: MTLTexture
    private let thinTexture: MTLTexture

    /// `bundle` holds the atlases' pixels beside their JSON.
    init(device: MTLDevice, source: BakedGlyphSource, bundle: Bundle) {
        self.source = source
        // The JSON first: it carries the dimensions the raw pixel file has
        // no header for.
        let texture = Self.loadTexture(named: BakedGlyphSource.boldAtlasName,
                                       atlas: source.bold.atlas,
                                       device: device,
                                       bundle: bundle) ?? Self.makeFallbackTexture(device: device)
        texture.label = "LabelGlyphAtlas"
        self.boldTexture = texture
        self.thinTexture = Self.loadTexture(named: BakedGlyphSource.thinAtlasName,
                                            atlas: source.thin.atlas,
                                            device: device,
                                            bundle: bundle) ?? texture
    }

    func texture(for weight: LabelFontWeight) -> MTLTexture {
        weight == .thin ? thinTexture : boldTexture
    }

    func hold(_ keys: [GlyphKey]) -> [SIMD2<Float>?] {
        keys.map { source.origin(of: $0) }
    }

    /// Every glyph is baked: there is never one to draw.
    func holdIfPresent(_ keys: [GlyphKey]) -> [SIMD2<Float>?]? {
        hold(keys)
    }

    func release(_ keys: [GlyphKey]) {}

    private static func makeFallbackTexture(device: MTLDevice) -> MTLTexture {
        let descriptor = MTLTextureDescriptor()
        descriptor.textureType = .type2D
        descriptor.pixelFormat = .bgra8Unorm
        descriptor.width = 1
        descriptor.height = 1
        descriptor.usage = [.shaderRead]
        return device.makeTexture(descriptor: descriptor)!
    }

    /// The atlas pixels ship raw (`<name>.bgra`: BGRA8, the byte order of
    /// `bgra8Unorm`, row major, top row first, `width * height * 4` bytes,
    /// no header), the bytes the image decoder used to produce, written
    /// once by `Tools/TextAtlas/png_to_rgba.swift`. Loading is then a copy into a
    /// staging buffer and a blit into the private texture: no PNG inflate
    /// and unfilter, which was the largest single item of the engine's
    /// creation on the main thread.
    private static func loadTexture(named name: String,
                                    atlas: AtlasInfo,
                                    device: MTLDevice,
                                    bundle: Bundle) -> MTLTexture? {
        guard let url = bundle.url(forResource: name, withExtension: "bgra") else {
            #if DEBUG
            print("Could not find atlas pixels in bundle: \(name).bgra")
            #endif
            return nil
        }
        let width = atlas.width
        let height = atlas.height
        let bytesPerRow = width * 4
        guard width > 0, height > 0,
              let pixels = try? Data(contentsOf: url, options: .mappedIfSafe),
              pixels.count == bytesPerRow * height else {
            #if DEBUG
            print("Atlas pixels \(name).bgra do not match the \(width)x\(height) atlas in \(name).json")
            #endif
            return nil
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm,
                                                                  width: width,
                                                                  height: height,
                                                                  mipmapped: false)
        descriptor.usage = [.shaderRead]
        // .private: the atlas is static, no CPU access is needed after the
        // upload, and a shared texture would keep a CPU copy for its whole
        // lifetime (2 x 16 MB).
        descriptor.storageMode = .private
        guard let texture = device.makeTexture(descriptor: descriptor),
              let staging = pixels.withUnsafeBytes({ bytes in
                  device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count, options: .storageModeShared)
              }),
              let queue = device.makeCommandQueue(),
              let commandBuffer = queue.makeCommandBuffer(),
              let blit = commandBuffer.makeBlitCommandEncoder() else {
            return nil
        }
        blit.copy(from: staging,
                  sourceOffset: 0,
                  sourceBytesPerRow: bytesPerRow,
                  sourceBytesPerImage: bytesPerRow * height,
                  sourceSize: MTLSize(width: width, height: height, depth: 1),
                  to: texture,
                  destinationSlice: 0,
                  destinationLevel: 0,
                  destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
        blit.endEncoding()
        commandBuffer.commit()
        // The render queues that sample the atlas are not ordered against
        // this one; waiting here is what makes the texture whole for them.
        commandBuffer.waitUntilCompleted()
        return texture
    }
}
