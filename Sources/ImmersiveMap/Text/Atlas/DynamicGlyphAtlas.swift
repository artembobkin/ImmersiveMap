// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import Metal
import simd

/// A glyph's picture as a source draws it for the atlas: a distance field
/// of one channel, row major, top row first. A texel is 0.5 on the
/// glyph's edge, more inside and less outside, the whole range of the
/// byte spanning the atlas's distance range in texels.
package struct GlyphBitmap: Sendable {
    package var width: Int
    package var height: Int
    package var pixels: [UInt8]

    package init(width: Int, height: Int, pixels: [UInt8]) {
        self.width = width
        self.height = height
        self.pixels = pixels
    }
}

/// An atlas that draws a glyph when it is first held: one square texture
/// of one channel for every face and weight, which starts small and
/// doubles its side as the glyphs come, to `maximumSide`.
///
/// A glyph nothing holds any more stays where it is, so a tile that comes
/// back finds it. Its cell is given up only when the atlas is full at its
/// largest side: then every glyph nothing holds goes at once. A glyph
/// there is still no room for is not shown (`hold` answers nil for it).
///
/// The texture reads as the baked atlases do: its one channel answers for
/// all four (the swizzle), so the fragment stages that take the fill from
/// the colour channels and the halo from the alpha draw from it unchanged.
/// A glyph's vertices keep their place in texels, which growing does not
/// change, since the old square is the top left corner of the new one.
///
/// The tiles hold and release from their own threads, serialized by one
/// lock. The frame reads the texture under a lock of its own, never
/// waiting for a glyph to be drawn.
package final class DynamicGlyphAtlas: GlyphAtlas, @unchecked Sendable {
    private struct Entry {
        var cell: GlyphAtlasAllocator.Cell
        var holds: Int
    }

    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue?
    private let rasterize: @Sendable (GlyphKey) -> GlyphBitmap?
    private let lock = NSLock()
    private var allocator: GlyphAtlasAllocator
    private var entries: [GlyphKey: Entry] = [:]
    /// The glyphs nothing holds, which a full atlas gives up.
    private var idle: Set<GlyphKey> = []
    /// The glyphs their source draws nothing for.
    private var blank: Set<GlyphKey> = []
    private let textureLock = NSLock()
    private var currentTexture: MTLTexture

    /// - Parameter rasterize: draws a glyph's picture, nil for a glyph
    ///   with nothing to draw. Called under the atlas's lock, one glyph
    ///   at a time.
    package init(device: MTLDevice,
                 initialSide: Int,
                 maximumSide: Int,
                 rasterize: @escaping @Sendable (GlyphKey) -> GlyphBitmap?) {
        self.device = device
        self.commandQueue = device.makeCommandQueue()
        self.rasterize = rasterize
        let allocator = GlyphAtlasAllocator(side: initialSide, maximumSide: maximumSide)
        self.allocator = allocator
        self.currentTexture = Self.makeTexture(device: device, side: allocator.side)
    }

    package func texture(for weight: LabelFontWeight) -> MTLTexture {
        textureLock.lock()
        defer { textureLock.unlock() }
        return currentTexture
    }

    /// The side of the texture now, in texels.
    package var side: Int {
        lock.lock()
        defer { lock.unlock() }
        return allocator.side
    }

    package func hold(_ keys: [GlyphKey]) -> [SIMD2<Float>?] {
        lock.lock()
        defer { lock.unlock() }
        return keys.map { key in
            if var entry = entries[key] {
                entry.holds += 1
                entries[key] = entry
                idle.remove(key)
                return SIMD2<Float>(Float(entry.cell.x), Float(entry.cell.y))
            }
            guard blank.contains(key) == false else {
                return nil
            }
            guard let bitmap = rasterize(key),
                  bitmap.width > 0, bitmap.height > 0,
                  bitmap.pixels.count == bitmap.width * bitmap.height else {
                blank.insert(key)
                return nil
            }
            guard let cell = makeRoom(width: bitmap.width, height: bitmap.height) else {
                return nil
            }
            upload(bitmap, to: cell)
            entries[key] = Entry(cell: cell, holds: 1)
            return SIMD2<Float>(Float(cell.x), Float(cell.y))
        }
    }

    package func release(_ keys: [GlyphKey]) {
        lock.lock()
        defer { lock.unlock() }
        for key in keys {
            guard var entry = entries[key], entry.holds > 0 else {
                continue
            }
            entry.holds -= 1
            entries[key] = entry
            if entry.holds == 0 {
                idle.insert(key)
            }
        }
    }

    /// A cell for a picture: at the side the atlas has, then at each
    /// larger side, then in the room of the glyphs nothing holds.
    private func makeRoom(width: Int, height: Int) -> GlyphAtlasAllocator.Cell? {
        if let cell = allocator.allocate(width: width, height: height) {
            return cell
        }
        while grow() {
            if let cell = allocator.allocate(width: width, height: height) {
                return cell
            }
        }
        guard idle.isEmpty == false else {
            return nil
        }
        for key in idle {
            if let entry = entries.removeValue(forKey: key) {
                allocator.release(entry.cell)
            }
        }
        idle.removeAll(keepingCapacity: true)
        return allocator.allocate(width: width, height: height)
    }

    /// Doubles the texture: a new one with the old one copied into its
    /// top left corner. The frames draw from the old texture until the
    /// copy is done, and no tile whose glyphs are in the new part is
    /// handed over before that, since `hold` returns after it.
    private func grow() -> Bool {
        let oldSide = allocator.side
        guard let commandQueue,
              oldSide * 2 <= allocator.maximumSide,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let blit = commandBuffer.makeBlitCommandEncoder() else {
            return false
        }
        let old = currentTexture
        let grown = Self.makeTexture(device: device, side: oldSide * 2)
        blit.copy(from: old,
                  sourceSlice: 0,
                  sourceLevel: 0,
                  sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                  sourceSize: MTLSize(width: oldSide, height: oldSide, depth: 1),
                  to: grown,
                  destinationSlice: 0,
                  destinationLevel: 0,
                  destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
        blit.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        guard commandBuffer.status == .completed, allocator.grow() else {
            return false
        }
        textureLock.lock()
        currentTexture = grown
        textureLock.unlock()
        return true
    }

    private func upload(_ bitmap: GlyphBitmap, to cell: GlyphAtlasAllocator.Cell) {
        bitmap.pixels.withUnsafeBytes { bytes in
            currentTexture.replace(region: MTLRegionMake2D(cell.x, cell.y, bitmap.width, bitmap.height),
                                   mipmapLevel: 0,
                                   withBytes: bytes.baseAddress!,
                                   bytesPerRow: bitmap.width)
        }
    }

    private static func makeTexture(device: MTLDevice, side: Int) -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm,
                                                                  width: side,
                                                                  height: side,
                                                                  mipmapped: false)
        descriptor.usage = [.shaderRead]
        // The pictures are written from the CPU as the glyphs come.
        #if os(macOS)
        descriptor.storageMode = device.hasUnifiedMemory ? .shared : .managed
        #else
        descriptor.storageMode = .shared
        #endif
        descriptor.swizzle = MTLTextureSwizzleChannels(red: .red, green: .red, blue: .red, alpha: .red)
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            fatalError("The glyph atlas texture of \(side) texels could not be made")
        }
        texture.label = RenderResourceName.labelGlyphAtlas.rawValue
        // The corner a glyph the atlas cannot show is drawn from.
        let granule = GlyphAtlasAllocator.granule
        let empty = [UInt8](repeating: 0, count: granule * granule)
        texture.replace(region: MTLRegionMake2D(0, 0, granule, granule),
                        mipmapLevel: 0,
                        withBytes: empty,
                        bytesPerRow: granule)
        return texture
    }
}
