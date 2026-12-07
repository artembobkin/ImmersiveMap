// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import XCTest
@testable import ImmersiveMap

final class DynamicGlyphAtlasTests: XCTestCase {
    /// Counts the glyphs drawn, each a square of its number's value.
    private final class Rasterizer: @unchecked Sendable {
        private let lock = NSLock()
        private var drawnKeys: [GlyphKey] = []
        let side: Int

        init(side: Int) {
            self.side = side
        }

        var drawn: [GlyphKey] {
            lock.lock()
            defer { lock.unlock() }
            return drawnKeys
        }

        func draw(_ key: GlyphKey) -> GlyphBitmap? {
            lock.lock()
            drawnKeys.append(key)
            lock.unlock()
            guard key.glyph != 0 else {
                return nil
            }
            return GlyphBitmap(width: side,
                               height: side,
                               pixels: [UInt8](repeating: UInt8(truncatingIfNeeded: key.glyph), count: side * side))
        }
    }

    private func makeAtlas(side: Int, maximumSide: Int, glyphSide: Int) throws -> (DynamicGlyphAtlas, Rasterizer) {
        let device = try MetalTestEnvironment.requireDevice(needsReadback: true)
        let rasterizer = Rasterizer(side: glyphSide)
        let atlas = DynamicGlyphAtlas(device: device,
                                      initialSide: side,
                                      maximumSide: maximumSide,
                                      rasterize: { rasterizer.draw($0) })
        return (atlas, rasterizer)
    }

    private func texel(of atlas: DynamicGlyphAtlas, at point: SIMD2<Float>) -> UInt8 {
        var value: UInt8 = 0
        atlas.texture(for: .bold).getBytes(&value,
                                           bytesPerRow: 1,
                                           from: MTLRegionMake2D(Int(point.x), Int(point.y), 1, 1),
                                           mipmapLevel: 0)
        return value
    }

    func testAGlyphIsDrawnOnceAndKeepsItsPlace() throws {
        let (atlas, rasterizer) = try makeAtlas(side: 64, maximumSide: 64, glyphSide: 10)
        let key = GlyphKey(face: 0, glyph: 200)

        let first = try XCTUnwrap(atlas.hold([key])[0])
        let second = try XCTUnwrap(atlas.hold([key])[0])

        XCTAssertEqual(first, second)
        XCTAssertEqual(rasterizer.drawn, [key])
        XCTAssertEqual(texel(of: atlas, at: first), 200)
        XCTAssertEqual(texel(of: atlas, at: first + SIMD2(9, 9)), 200)
    }

    func testTheCornerForAMissingGlyphIsEmpty() throws {
        let (atlas, _) = try makeAtlas(side: 64, maximumSide: 64, glyphSide: 10)
        _ = atlas.hold([GlyphKey(face: 0, glyph: 255)])

        XCTAssertEqual(texel(of: atlas, at: .zero), 0)
    }

    func testAGlyphWithNothingToDrawIsAskedForOnce() throws {
        let (atlas, rasterizer) = try makeAtlas(side: 64, maximumSide: 64, glyphSide: 10)
        let blank = GlyphKey(face: 0, glyph: 0)

        XCTAssertNil(atlas.hold([blank])[0])
        XCTAssertNil(atlas.hold([blank])[0])

        XCTAssertEqual(rasterizer.drawn, [blank])
    }

    func testTheAtlasGrowsAndWhatWasPlacedStaysWhereItWas() throws {
        let (atlas, _) = try makeAtlas(side: 32, maximumSide: 128, glyphSide: 10)
        let keys = (1...30).map { GlyphKey(face: 0, glyph: UInt32($0)) }

        let origins = atlas.hold(keys)

        XCTAssertGreaterThan(atlas.side, 32)
        XCTAssertEqual(atlas.texture(for: .bold).width, atlas.side)
        for (key, origin) in zip(keys, origins) {
            let origin = try XCTUnwrap(origin)
            XCTAssertEqual(texel(of: atlas, at: origin), UInt8(key.glyph), "Glyph \(key.glyph) after the atlas grew")
        }
        XCTAssertEqual(texel(of: atlas, at: .zero), 0)
    }

    func testAFullAtlasGivesUpOnlyTheGlyphsNothingHolds() throws {
        let (atlas, rasterizer) = try makeAtlas(side: 32, maximumSide: 32, glyphSide: 10)
        var held: [GlyphKey] = []
        var number: UInt32 = 1
        while true {
            let key = GlyphKey(face: 0, glyph: number)
            guard atlas.hold([key])[0] != nil else { break }
            held.append(key)
            number += 1
        }
        let full = GlyphKey(face: 0, glyph: number)
        XCTAssertGreaterThan(held.count, 1)
        XCTAssertNil(atlas.hold([full])[0], "Every glyph is held: there is no room")

        let released = held.removeFirst()
        atlas.release([released])
        XCTAssertNotNil(atlas.hold([full])[0], "The released glyph's cell is taken")

        // The glyphs still held kept their pictures, and the one given up
        // is drawn again when it is asked for.
        let drawnBefore = rasterizer.drawn.count
        _ = atlas.hold(held)
        XCTAssertEqual(rasterizer.drawn.count, drawnBefore)
        XCTAssertNil(atlas.hold([released])[0])
    }
}
