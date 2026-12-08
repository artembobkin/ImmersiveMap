// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import XCTest
@testable import ImmersiveMap

final class CoreTextGlyphSourceTests: XCTestCase {
    private let source = CoreTextGlyphSource()

    private func shape(_ text: String,
                       weight: LabelFontWeight = .bold,
                       letterSpacing: Float = 0) -> [ShapedGlyph] {
        var glyphs: [ShapedGlyph] = []
        source.shape(text, weight: weight, letterSpacing: letterSpacing, into: &glyphs)
        return glyphs
    }

    /// A glyph's field, drawn on the GPU, so the test is skipped where
    /// there is none to read back from. Call it outside `XCTUnwrap`, which
    /// takes a skip thrown inside it for a failure.
    private func bitmap(of key: GlyphKey, from source: CoreTextGlyphSource) throws -> GlyphBitmap? {
        let device = try MetalTestEnvironment.requireDevice(needsReadback: true)
        let builder = try XCTUnwrap(GlyphDistanceFieldBuilder(device: device,
                                                              range: Float(CoreTextGlyphSource.distanceRange)))
        return try XCTUnwrap(source.bitmaps(of: [key], builder: builder))[0]
    }

    func testALatinNameIsSetLetterByLetterFromTheLeft() {
        let glyphs = shape("Beijing")

        XCTAssertEqual(glyphs.count, 7)
        XCTAssertEqual(glyphs.first?.position.x, 0)
        for (previous, next) in zip(glyphs, glyphs.dropFirst()) {
            XCTAssertGreaterThan(next.position.x, previous.position.x)
            XCTAssertNotEqual(next.unit, previous.unit, "Each letter moves on its own")
        }
        XCTAssertTrue(glyphs.allSatisfy { $0.picture != nil })
        XCTAssertTrue(glyphs.allSatisfy { $0.advance > 0.1 && $0.advance < 1.2 }, "The measures are in ems")
        XCTAssertEqual(Set(glyphs.map(\.key.face)).count, 1)
    }

    /// The reason for the source: a name in a script the system face has
    /// no letters for is drawn from the face the system falls back to.
    func testAChineseNameIsDrawnFromAFallbackFace() throws {
        let latin = try XCTUnwrap(shape("B").first)
        let glyphs = shape("北京")

        XCTAssertEqual(glyphs.count, 2)
        XCTAssertTrue(glyphs.allSatisfy { $0.picture != nil }, "Both characters have ink")
        XCTAssertNotEqual(glyphs[0].key.face, latin.key.face)
        XCTAssertNotEqual(glyphs[0].key.glyph, glyphs[1].key.glyph)
        let face = try XCTUnwrap(GlyphFaceRegistry.shared.face(numbered: glyphs[0].key.face))
        XCTAssertEqual(face.sample, 0x5317, "The face is remembered by the character it was chosen for")
        XCTAssertTrue(source.glyphCoverage.canRender("北京"))
        XCTAssertTrue(source.glyphCoverage.canRender("القاهرة"))
    }

    func testAWordOfAScriptThatJoinsIsOneUnit() {
        let arabic = shape("القاهرة")
        XCTAssertGreaterThan(arabic.count, 3)
        XCTAssertEqual(Set(arabic.map(\.unit)).count, 1)
        for (previous, next) in zip(arabic, arabic.dropFirst()) {
            XCTAssertGreaterThanOrEqual(next.position.x, previous.position.x, "The glyphs come from the left of the line")
        }

        let twoWords = shape("مدينة نصر")
        XCTAssertEqual(Set(twoWords.filter { $0.picture != nil }.map(\.unit)).count, 2)

        let hindi = shape("दिल्ली")
        XCTAssertEqual(Set(hindi.map(\.unit)).count, 1)
    }

    func testAMarkSharesItsLettersUnit() {
        let glyphs = shape("e\u{0301}a")

        XCTAssertEqual(Set(glyphs.map(\.unit)).count, 2)
        XCTAssertEqual(glyphs.last?.unit, 1)
    }

    func testLetterSpacingMovesTheLettersApartButNotAJoinedWord() throws {
        let plain = shape("OCEAN")
        let spaced = shape("OCEAN", letterSpacing: 0.5)
        XCTAssertEqual(try XCTUnwrap(spaced.last).position.x,
                       try XCTUnwrap(plain.last).position.x + 0.5 * 4,
                       accuracy: 0.02)

        let arabic = shape("القاهرة")
        let spacedArabic = shape("القاهرة", letterSpacing: 0.5)
        XCTAssertEqual(spacedArabic.map(\.position.x), arabic.map(\.position.x))
    }

    func testALineBreakInTheTextIsNoGlyph() {
        XCTAssertEqual(shape("ab\ncd").count, 4)
        XCTAssertTrue(shape("").isEmpty)
    }

    func testATextWithoutSpacesBreaksBetweenItsWords() {
        XCTAssertEqual(source.extraLineBreaks(in: "New York City"), [])

        let breaks = source.extraLineBreaks(in: "北京市朝阳区建国门外大街")
        XCTAssertFalse(breaks.isEmpty)
        XCTAssertTrue(breaks.allSatisfy { $0 > 0 && $0 < 12 })
        XCTAssertEqual(breaks, breaks.sorted())
    }

    func testALongChineseNameWrapsWhereTheBakedLayoutWouldNot() {
        let layout = TextLayout(source: source)
        let text = "北京市朝阳区建国门外大街甲六号"
        let single = layout.collectLabelVertices(for: text, labelIndex: 0, scale: 16)
        let wrapped = layout.collectLabelVertices(for: text,
                                                  labelIndex: 0,
                                                  scale: 16,
                                                  wrap: LabelWrapOptions(maxWidth: 16 * 6, maxLines: 3))

        XCTAssertEqual(single.vertices.count, 15 * 6)
        XCTAssertEqual(wrapped.vertices.count, 15 * 6, "Every character is still drawn")
        XCTAssertLessThan(wrapped.size.width, single.size.width)
        XCTAssertGreaterThan(wrapped.size.height, single.size.height * 1.5)
    }

    func testAGlyphsBitmapIsItsPicturesSizeAndADistanceField() throws {
        let glyph = try XCTUnwrap(shape("京").first)
        let picture = try XCTUnwrap(glyph.picture)

        let drawn = try bitmap(of: glyph.key, from: source)
        let bitmap = try XCTUnwrap(drawn)

        XCTAssertEqual(Float(bitmap.width), picture.texels.x)
        XCTAssertEqual(Float(bitmap.height), picture.texels.y)
        XCTAssertEqual(bitmap.pixels.count, bitmap.width * bitmap.height)
        XCTAssertGreaterThan(try XCTUnwrap(bitmap.pixels.max()), 140, "Inside the strokes the field is past its middle")
        XCTAssertEqual(bitmap.pixels[0], 0, accuracy: 40, "The corner lies outside the glyph, at the far end of the range")
        // The picture reaches past the ink by the outer half of the range.
        XCTAssertGreaterThan(picture.plane.z - picture.plane.x, 0.8)
        XCTAssertLessThan(picture.plane.x, 0)
    }

    /// A tile from disk names a fallback face a new process has never
    /// shaped with: the source finds the font again by the character the
    /// face was chosen for.
    func testAnotherSourceFindsAFallbackFaceByItsNumber() throws {
        let glyph = try XCTUnwrap(shape("京").first)

        let fresh = CoreTextGlyphSource()
        let drawn = try bitmap(of: glyph.key, from: fresh)
        let bitmap = try XCTUnwrap(drawn)

        XCTAssertEqual(Float(bitmap.width), try XCTUnwrap(glyph.picture).texels.x)
    }

    func testASpaceMovesThePenAndDrawsNothing() throws {
        let glyphs = shape("a b")

        XCTAssertEqual(glyphs.count, 3)
        XCTAssertNil(glyphs[1].picture)
        XCTAssertGreaterThan(glyphs[2].position.x, glyphs[0].position.x + glyphs[0].advance)
    }

    func testThePreparedTilesAreToldApartBySystemVersion() {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        XCTAssertTrue(source.preparedTileIdentity.contains("\(version.majorVersion).\(version.minorVersion)"))
        XCTAssertGreaterThan(source.lineMetrics(for: .bold).lineHeight, 1)
        XCTAssertLessThan(source.lineMetrics(for: .bold).lineHeight, 1.6)
    }
}

final class GlyphDistanceFieldBuilderTests: XCTestCase {
    func testTheFieldIsItsMiddleOnTheEdgeAndFallsOffByTheRange() throws {
        // A filled square of 8 texels in a bitmap of 24.
        let side = 24
        var coverage = [UInt8](repeating: 0, count: side * side)
        for y in 8..<16 {
            for x in 8..<16 {
                coverage[y * side + x] = 255
            }
        }

        let device = try MetalTestEnvironment.requireDevice(needsReadback: true)
        let builder = try XCTUnwrap(GlyphDistanceFieldBuilder(device: device, range: 8, scale: 1))
        let glyph = GlyphCoverage(width: side, height: side, pixels: coverage)
        let field = try XCTUnwrap(builder.fields(of: [glyph]))[0].pixels
        func value(_ x: Int, _ y: Int) -> Int { Int(field[y * side + x]) }

        // Half a texel inside the edge and half a texel outside it.
        XCTAssertEqual(value(8, 12), 128 + 16, accuracy: 3)
        XCTAssertEqual(value(7, 12), 128 - 16, accuracy: 3)
        // The middle of the square is 4 texels from its edge: the top of
        // the range.
        XCTAssertEqual(value(12, 12), 232, accuracy: 24)
        // Four texels out and beyond is the bottom of the range.
        XCTAssertEqual(value(3, 12), 0, accuracy: 16)
        XCTAssertEqual(value(0, 0), 0)
        // The field falls off steadily across the edge.
        for x in 4..<11 {
            XCTAssertLessThanOrEqual(value(x, 12), value(x + 1, 12))
        }
    }
}
