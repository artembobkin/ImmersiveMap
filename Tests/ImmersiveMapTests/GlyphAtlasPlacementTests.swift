// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import XCTest
@testable import ImmersiveMap
@testable import ImmersiveMapBakedText

final class GlyphAtlasPlacementTests: XCTestCase {
    /// An atlas of the test's own: every glyph it knows has a place, and
    /// it counts what is held.
    private final class RecordingAtlas: GlyphAtlas, @unchecked Sendable {
        var origins: [GlyphKey: SIMD2<Float>] = [:]
        private(set) var holds: [GlyphKey: Int] = [:]

        func texture(for weight: LabelFontWeight) -> MTLTexture {
            fatalError("The placement never asks for the texture")
        }

        func hold(_ keys: [GlyphKey]) -> [SIMD2<Float>?] {
            undrawn.subtract(keys)
            return keys.map { key in
                guard let origin = origins[key] else { return nil }
                holds[key, default: 0] += 1
                return origin
            }
        }

        /// The glyphs of `origins` the atlas has yet to draw.
        var undrawn: Set<GlyphKey> = []

        func holdIfPresent(_ keys: [GlyphKey]) -> [SIMD2<Float>?]? {
            keys.contains(where: undrawn.contains) ? nil : hold(keys)
        }

        func release(_ keys: [GlyphKey]) {
            for key in keys {
                holds[key, default: 0] -= 1
            }
        }
    }

    private func quad(_ key: GlyphKey, size: SIMD2<Float>) -> [LabelVertex] {
        [SIMD2<Float>(0, size.y), SIMD2(size.x, size.y), SIMD2(0, 0),
         SIMD2(size.x, size.y), SIMD2(size.x, 0), SIMD2(0, 0)].map {
            LabelVertex(position: .zero, uv: $0, labelIndex: 0, glyph: key.rawValue)
        }
    }

    private func place(_ vertices: inout [LabelVertex],
                       faces: [TileGlyphFace]? = nil,
                       in atlas: RecordingAtlas) -> GlyphLease? {
        vertices.withUnsafeMutableBufferPointer { span in
            GlyphAtlasPlacement.place([span], faces: faces, in: atlas)
        }
    }

    func testAVertexMovesFromItsPicturesTexelsToTheAtlass() {
        let atlas = RecordingAtlas()
        let key = GlyphKey(face: 3, glyph: 65)
        atlas.origins[key] = SIMD2(100, 40)
        var vertices = quad(key, size: SIMD2(12, 20))

        let lease = place(&vertices, in: atlas)

        XCTAssertNotNil(lease)
        XCTAssertEqual(vertices[0].uv, SIMD2(100, 60))
        XCTAssertEqual(vertices[1].uv, SIMD2(112, 60))
        XCTAssertEqual(vertices[2].uv, SIMD2(100, 40))
        XCTAssertEqual(vertices[4].uv, SIMD2(112, 40))
    }

    func testAGlyphIsHeldOnceHoweverManyQuadsNameIt() {
        let atlas = RecordingAtlas()
        let a = GlyphKey(face: 0, glyph: 65)
        let b = GlyphKey(face: 0, glyph: 66)
        atlas.origins[a] = SIMD2(8, 8)
        atlas.origins[b] = SIMD2(40, 8)
        var vertices = quad(a, size: SIMD2(4, 4)) + quad(b, size: SIMD2(4, 4)) + quad(a, size: SIMD2(4, 4))

        let lease = place(&vertices, in: atlas)

        XCTAssertEqual(atlas.holds[a], 1)
        XCTAssertEqual(atlas.holds[b], 1)
        XCTAssertEqual(vertices[12].uv, SIMD2(8, 12))
        withExtendedLifetime(lease) {}
    }

    func testTheLeaseGivesTheGlyphsBackWhenItGoes() {
        let atlas = RecordingAtlas()
        let key = GlyphKey(face: 0, glyph: 65)
        atlas.origins[key] = SIMD2(8, 8)
        var vertices = quad(key, size: SIMD2(4, 4))

        var lease = place(&vertices, in: atlas)
        XCTAssertEqual(atlas.holds[key], 1)
        XCTAssertNotNil(lease)
        lease = nil

        XCTAssertEqual(atlas.holds[key], 0)
    }

    func testAGlyphTheAtlasCannotShowIsDrawnFromTheEmptyTexel() {
        let atlas = RecordingAtlas()
        let shown = GlyphKey(face: 0, glyph: 65)
        let missing = GlyphKey(face: 0, glyph: 0x5317)
        atlas.origins[shown] = SIMD2(8, 8)
        var vertices = quad(missing, size: SIMD2(30, 30)) + quad(shown, size: SIMD2(4, 4))

        let lease = place(&vertices, in: atlas)

        for vertex in vertices[0..<6] {
            XCTAssertEqual(vertex.uv, GlyphAtlasEmptyTexel.uv)
        }
        XCTAssertEqual(vertices[6].uv, SIMD2(8, 12))
        XCTAssertNil(atlas.holds[missing])
        withExtendedLifetime(lease) {}
    }

    func testVerticesWithAGlyphStillToBeDrawnAreLeftAsTheyAre() {
        let atlas = RecordingAtlas()
        let drawn = GlyphKey(face: 0, glyph: 65)
        let undrawn = GlyphKey(face: 0, glyph: 66)
        atlas.origins = [drawn: SIMD2(100, 40), undrawn: SIMD2(200, 40)]
        atlas.undrawn = [undrawn]
        var vertices = quad(drawn, size: SIMD2(12, 20)) + quad(undrawn, size: SIMD2(12, 20))
        let untouched = vertices.map(\.uv)

        let waiting = vertices.withUnsafeMutableBufferPointer { span in
            GlyphAtlasPlacement.placeIfPresent([span], faces: nil, in: atlas)
        }

        guard case .awaitsDrawing = waiting else {
            return XCTFail("A glyph is still to be drawn")
        }
        XCTAssertEqual(vertices.map(\.uv), untouched)
        XCTAssertTrue(atlas.holds.isEmpty, "Nothing is held by a placement that did not happen")

        // Drawn on the caller's thread, the same vertices are placed.
        let lease = place(&vertices, in: atlas)
        XCTAssertNotNil(lease)
        XCTAssertEqual(vertices[0].uv, SIMD2(100, 60))
        XCTAssertEqual(vertices[6].uv, SIMD2(200, 60))
        let placed = vertices.withUnsafeMutableBufferPointer { span in
            GlyphAtlasPlacement.placeIfPresent([span], faces: nil, in: atlas)
        }
        guard case .placed = placed else {
            return XCTFail("Every glyph is in")
        }
    }

    func testATilesGlyphsAreReadyOnceTheirPlacementIsFinished() {
        let atlas = RecordingAtlas()
        let key = GlyphKey(face: 0, glyph: 65)
        let waiting = TileGlyphs()
        XCTAssertFalse(waiting.isReady)

        waiting.finish(lease: GlyphLease(atlas: atlas, keys: [key]))

        XCTAssertTrue(waiting.isReady)
        XCTAssertTrue(TileGlyphs(lease: nil).isReady, "A tile with no glyph to place is ready")
    }

    func testTheFacesOfATileFromDiskAreNumberedAgain() throws {
        let face = GlyphFace(name: "GlyphAtlasPlacementTests.face", weight: .thin, sample: 0x5317)
        let current = try XCTUnwrap(GlyphFaceRegistry.shared.number(of: face))
        // The process that wrote the tile knew the face under another number.
        let written = current + 7
        let atlas = RecordingAtlas()
        atlas.origins[GlyphKey(face: current, glyph: 90)] = SIMD2(64, 32)
        var vertices = quad(GlyphKey(face: written, glyph: 90), size: SIMD2(6, 6))

        let lease = place(&vertices, faces: [TileGlyphFace(number: written, face: face)], in: atlas)

        XCTAssertNotNil(lease)
        XCTAssertEqual(vertices[2].uv, SIMD2(64, 32))
        XCTAssertEqual(vertices[2].glyph, GlyphKey(face: current, glyph: 90).rawValue)
    }

    func testAFaceTheTileDoesNotListDrawsNothing() {
        let atlas = RecordingAtlas()
        var vertices = quad(GlyphKey(face: 900, glyph: 90), size: SIMD2(6, 6))

        let lease = place(&vertices, faces: [], in: atlas)

        XCTAssertNil(lease)
        XCTAssertEqual(vertices[0].uv, GlyphAtlasEmptyTexel.uv)
    }

    func testTheFacesOfATileAreCollectedFromItsVertices() throws {
        let face = GlyphFace(name: "GlyphAtlasPlacementTests.collected", weight: .bold)
        let number = try XCTUnwrap(GlyphFaceRegistry.shared.number(of: face))
        let vertices = quad(GlyphKey(face: number, glyph: 1), size: SIMD2(2, 2))
            + quad(GlyphKey(face: number, glyph: 2), size: SIMD2(2, 2))

        let faces = TileGlyphFace.collect(from: [vertices, []])

        XCTAssertEqual(faces.count, 1)
        XCTAssertEqual(faces.first?.number, number)
        XCTAssertEqual(faces.first?.face, face)
    }

    func testTheLayoutNamesEachGlyphAndCarriesItsPicturesSize() throws {
        let source = try BakedGlyphSource(bundle: XCTUnwrap(BakedTextResourceBundle.bundle()))
        let layout = TextLayout(source: source)

        let metrics = layout.collectLabelVertices(for: "Ab", labelIndex: 0, scale: 16)

        XCTAssertEqual(metrics.vertices.count, 12)
        let first = metrics.vertices[0]
        XCTAssertEqual(GlyphKey(rawValue: first.glyph).glyph, 65)
        XCTAssertEqual(GlyphKey(rawValue: metrics.vertices[6].glyph).glyph, 98)
        // Bottom left, bottom right, top left: the picture's own texels,
        // rows from the top.
        XCTAssertEqual(first.uv.x, 0)
        XCTAssertGreaterThan(first.uv.y, 0)
        XCTAssertEqual(metrics.vertices[1].uv, SIMD2(metrics.vertices[1].uv.x, first.uv.y))
        XCTAssertGreaterThan(metrics.vertices[1].uv.x, 0)
        XCTAssertEqual(metrics.vertices[2].uv, .zero)
        XCTAssertNotNil(source.origin(of: GlyphKey(rawValue: first.glyph)))
    }
}
