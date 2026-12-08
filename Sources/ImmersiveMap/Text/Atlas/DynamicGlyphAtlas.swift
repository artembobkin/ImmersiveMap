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
/// of one channel for every face and weight, of one side from its first
/// glyph to its last, so the memory it takes never changes.
///
/// A glyph nothing holds any more stays where it is, so a tile that comes
/// back finds it. Its cell is given up only when the atlas is full: then
/// every glyph nothing holds goes at once. A glyph there is still no room
/// for is not shown (`hold` answers nil for it).
///
/// The texture reads as the baked atlases do: its one channel answers for
/// all four (the swizzle), so the fragment stages that take the fill from
/// the colour channels and the halo from the alpha draw from it unchanged.
///
/// The glyphs are held and released from many threads, the frame's among
/// them, so the lock guards the bookkeeping alone, the cells and the
/// holds, and is never held while a glyph is drawn: a release never waits
/// for a picture. Two threads that ask for one glyph draw it once, the
/// second waiting for the first.
package final class DynamicGlyphAtlas: GlyphAtlas, @unchecked Sendable {
    private struct Entry {
        var cell: GlyphAtlasAllocator.Cell
        var holds: Int
    }

    private let texture: MTLTexture
    private let rasterize: @Sendable ([GlyphKey]) -> [GlyphBitmap?]?
    /// The lock of everything below, and the signal that the glyphs a
    /// thread was drawing are in.
    private let state = NSCondition()
    private var allocator: GlyphAtlasAllocator
    private var entries: [GlyphKey: Entry] = [:]
    /// The glyphs nothing holds, which a full atlas gives up.
    private var idle: Set<GlyphKey> = []
    /// The glyphs their source draws nothing for.
    private var blank: Set<GlyphKey> = []
    /// The glyphs a thread is drawing now.
    private var drawing: Set<GlyphKey> = []

    /// - Parameter rasterize: draws the pictures of glyphs, in their
    ///   order, nil for a glyph with nothing to draw, and nil in place of
    ///   them all when they cannot be drawn now. Called from the thread
    ///   that holds the glyphs, outside the atlas's lock, from several
    ///   threads at once.
    package init(device: MTLDevice,
                 side: Int,
                 rasterize: @escaping @Sendable ([GlyphKey]) -> [GlyphBitmap?]?) {
        self.rasterize = rasterize
        let allocator = GlyphAtlasAllocator(side: side)
        self.allocator = allocator
        self.texture = Self.makeTexture(device: device, side: allocator.side)
    }

    package func texture(for weight: LabelFontWeight) -> MTLTexture {
        texture
    }

    /// The side of the texture, in texels.
    package var side: Int {
        texture.width
    }

    package func hold(_ keys: [GlyphKey]) -> [SIMD2<Float>?] {
        holdIfDrawable(keys) ?? keys.map { _ in nil }
    }

    package func holdIfDrawable(_ keys: [GlyphKey]) -> [SIMD2<Float>?]? {
        state.lock()
        defer { state.unlock() }
        var origins = keys.map { holdLocked($0) }
        /// The glyphs drawn here that found no room: asked for once.
        var withoutRoom: Set<GlyphKey> = []
        // What is not in goes round until it is: drawn here, or by the
        // thread that was already drawing it.
        while true {
            var mine: [GlyphKey] = []
            var awaitsAnother = false
            for (index, key) in keys.enumerated() where origins[index] == nil {
                if let origin = holdLocked(key) {
                    origins[index] = origin
                } else if blank.contains(key) || withoutRoom.contains(key) {
                    continue
                } else if drawing.contains(key) {
                    // Another thread's, or this call's own a moment ago.
                    awaitsAnother = awaitsAnother || mine.contains(key) == false
                } else {
                    drawing.insert(key)
                    mine.append(key)
                }
            }
            if mine.isEmpty == false {
                state.unlock()
                let bitmaps = rasterize(mine)
                state.lock()
                guard let bitmaps else {
                    drawing.subtract(mine)
                    releaseLocked(zip(keys, origins).compactMap { $1 == nil ? nil : $0 })
                    state.broadcast()
                    return nil
                }
                for (key, bitmap) in zip(mine, bitmaps) {
                    drawing.remove(key)
                    guard place(bitmap, for: key) else {
                        withoutRoom.insert(key)
                        continue
                    }
                    // Held at once, before the next glyph's room is made
                    // out of the glyphs nothing holds.
                    for index in keys.indices where origins[index] == nil && keys[index] == key {
                        origins[index] = holdLocked(key)
                    }
                }
                state.broadcast()
            } else if awaitsAnother {
                state.wait()
            } else {
                break
            }
        }
        return origins
    }

    package func holdIfPresent(_ keys: [GlyphKey]) -> [SIMD2<Float>?]? {
        state.lock()
        defer { state.unlock() }
        guard keys.allSatisfy({ entries[$0] != nil || blank.contains($0) }) else {
            return nil
        }
        return keys.map { holdLocked($0) }
    }

    package func release(_ keys: [GlyphKey]) {
        state.lock()
        defer { state.unlock() }
        releaseLocked(keys)
    }

    private func releaseLocked(_ keys: [GlyphKey]) {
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

    /// One more hold of a glyph that is in, nil for one that is not.
    private func holdLocked(_ key: GlyphKey) -> SIMD2<Float>? {
        guard var entry = entries[key] else {
            return nil
        }
        entry.holds += 1
        entries[key] = entry
        idle.remove(key)
        return SIMD2<Float>(Float(entry.cell.x), Float(entry.cell.y))
    }

    /// Takes a picture just drawn in, held by nothing yet. A glyph with
    /// no picture is remembered as blank.
    /// - Returns: false for a picture the atlas has no room for now. It
    ///   is not blank: the next tile asks for it again, once something
    ///   was released.
    private func place(_ bitmap: GlyphBitmap?, for key: GlyphKey) -> Bool {
        guard entries[key] == nil else {
            return true
        }
        guard let bitmap, bitmap.width > 0, bitmap.height > 0,
              bitmap.pixels.count == bitmap.width * bitmap.height else {
            blank.insert(key)
            return true
        }
        guard let cell = makeRoom(width: bitmap.width, height: bitmap.height) else {
            return false
        }
        upload(bitmap, to: cell)
        entries[key] = Entry(cell: cell, holds: 0)
        idle.insert(key)
        return true
    }

    /// A cell for a picture: in the room the atlas has, then in the room
    /// of the glyphs nothing holds.
    private func makeRoom(width: Int, height: Int) -> GlyphAtlasAllocator.Cell? {
        if let cell = allocator.allocate(width: width, height: height) {
            return cell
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

    private func upload(_ bitmap: GlyphBitmap, to cell: GlyphAtlasAllocator.Cell) {
        bitmap.pixels.withUnsafeBytes { bytes in
            texture.replace(region: MTLRegionMake2D(cell.x, cell.y, bitmap.width, bitmap.height),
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
