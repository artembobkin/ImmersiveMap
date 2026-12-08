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

    private func makeAtlas(side: Int, glyphSide: Int) throws -> (DynamicGlyphAtlas, Rasterizer) {
        let device = try MetalTestEnvironment.requireDevice(needsReadback: true)
        let rasterizer = Rasterizer(side: glyphSide)
        let atlas = DynamicGlyphAtlas(device: device,
                                      side: side,
                                      rasterize: { $0.map(rasterizer.draw) })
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
        let (atlas, rasterizer) = try makeAtlas(side: 64, glyphSide: 10)
        let key = GlyphKey(face: 0, glyph: 200)

        let first = try XCTUnwrap(atlas.hold([key])[0])
        let second = try XCTUnwrap(atlas.hold([key])[0])

        XCTAssertEqual(first, second)
        XCTAssertEqual(rasterizer.drawn, [key])
        XCTAssertEqual(texel(of: atlas, at: first), 200)
        XCTAssertEqual(texel(of: atlas, at: first + SIMD2(9, 9)), 200)
    }

    func testTheCornerForAMissingGlyphIsEmpty() throws {
        let (atlas, _) = try makeAtlas(side: 64, glyphSide: 10)
        _ = atlas.hold([GlyphKey(face: 0, glyph: 255)])

        XCTAssertEqual(texel(of: atlas, at: .zero), 0)
    }

    func testAGlyphWithNothingToDrawIsAskedForOnce() throws {
        let (atlas, rasterizer) = try makeAtlas(side: 64, glyphSide: 10)
        let blank = GlyphKey(face: 0, glyph: 0)

        XCTAssertNil(atlas.hold([blank])[0])
        XCTAssertNil(atlas.hold([blank])[0])

        XCTAssertEqual(rasterizer.drawn, [blank])
    }

    func testTheTextureKeepsItsSideHoweverManyGlyphsCome() throws {
        let (atlas, _) = try makeAtlas(side: 32, glyphSide: 10)
        let texture = atlas.texture(for: .bold)

        let origins = atlas.hold((1...30).map { GlyphKey(face: 0, glyph: UInt32($0)) })

        XCTAssertTrue(atlas.texture(for: .bold) === texture)
        XCTAssertEqual(atlas.side, 32)
        XCTAssertTrue(origins.contains { $0 == nil }, "What does not fit is not shown")
        XCTAssertNotNil(origins[0])
    }

    func testOnlyGlyphsAlreadyDrawnAreHeldWithoutDrawing() throws {
        let (atlas, rasterizer) = try makeAtlas(side: 64, glyphSide: 10)
        let drawn = GlyphKey(face: 0, glyph: 7)
        let blank = GlyphKey(face: 0, glyph: 0)
        let new = GlyphKey(face: 0, glyph: 8)
        let origin = atlas.hold([drawn, blank])[0]

        XCTAssertNil(atlas.holdIfPresent([drawn, new]), "One glyph is still to be drawn")
        XCTAssertEqual(rasterizer.drawn, [drawn, blank], "Asking drew nothing")
        XCTAssertEqual(atlas.holdIfPresent([drawn, blank]), [origin, nil])
    }

    /// The frame releases a tile's glyphs while another tile's are being
    /// drawn: it must not wait for the picture.
    func testAReleaseDoesNotWaitForAGlyphBeingDrawn() throws {
        let device = try MetalTestEnvironment.requireDevice(needsReadback: true)
        let drawingStarted = DispatchSemaphore(value: 0)
        let mayFinishDrawing = DispatchSemaphore(value: 0)
        let slow = GlyphKey(face: 0, glyph: 9)
        let atlas = DynamicGlyphAtlas(device: device, side: 64, rasterize: { keys in
            if keys.contains(slow) {
                drawingStarted.signal()
                mayFinishDrawing.wait()
            }
            return keys.map { _ in
                GlyphBitmap(width: 10, height: 10, pixels: [UInt8](repeating: 1, count: 100))
            }
        })
        let held = GlyphKey(face: 0, glyph: 1)
        _ = atlas.hold([held])

        let drawn = expectation(description: "The slow glyph is in")
        DispatchQueue.global().async {
            XCTAssertNotNil(atlas.hold([slow])[0])
            drawn.fulfill()
        }
        drawingStarted.wait()
        // The slow glyph is being drawn now, and these return.
        atlas.release([held])
        XCTAssertNotNil(atlas.holdIfPresent([held]))
        XCTAssertNil(atlas.holdIfPresent([slow]))
        mayFinishDrawing.signal()
        wait(for: [drawn], timeout: 30)
        XCTAssertNotNil(atlas.holdIfPresent([slow]))
    }

    func testTwoThreadsThatAskForOneGlyphDrawItOnce() throws {
        let (atlas, rasterizer) = try makeAtlas(side: 64, glyphSide: 10)
        let keys = (1...12).map { GlyphKey(face: 0, glyph: UInt32($0)) }
        let origins = OriginsBox()

        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            origins.append(atlas.hold(keys))
        }

        XCTAssertEqual(Set(origins.values).count, 1, "Every thread was told the same places")
        XCTAssertEqual(rasterizer.drawn.count, keys.count)
        XCTAssertEqual(Set(rasterizer.drawn), Set(keys))
    }

    private final class OriginsBox: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [[SIMD2<Float>?]] = []

        func append(_ origins: [SIMD2<Float>?]) {
            lock.lock()
            all.append(origins)
            lock.unlock()
        }

        var values: [[SIMD2<Float>?]] {
            lock.lock()
            defer { lock.unlock() }
            return all
        }
    }

    /// A GPU that refuses the work (an app in the background) leaves
    /// nothing held and nothing blank: the glyph is drawn when asked again.
    func testAGlyphThatCouldNotBeDrawnIsAskedForAgain() throws {
        let device = try MetalTestEnvironment.requireDevice(needsReadback: true)
        // Made at zero: a semaphore that goes below the value it was made
        // with traps when it is freed.
        let refusals = DispatchSemaphore(value: 0)
        refusals.signal()
        let atlas = DynamicGlyphAtlas(device: device, side: 64, rasterize: { keys in
            guard refusals.wait(timeout: .now()) == .timedOut else {
                return nil
            }
            return keys.map { _ in
                GlyphBitmap(width: 10, height: 10, pixels: [UInt8](repeating: 1, count: 100))
            }
        })
        let key = GlyphKey(face: 0, glyph: 1)

        XCTAssertNil(atlas.holdIfDrawable([key]))
        XCTAssertNil(atlas.holdIfPresent([key]), "It is still to be drawn")
        XCTAssertNotNil(atlas.holdIfDrawable([key])?[0])
    }

    func testAFullAtlasGivesUpOnlyTheGlyphsNothingHolds() throws {
        let (atlas, rasterizer) = try makeAtlas(side: 32, glyphSide: 10)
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
