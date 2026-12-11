// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import XCTest
@testable import ImmersiveMap

/// A road is lined with the units of its name (`ShapedGlyph.unit`): a
/// letter moves along the road on its own, a word of a script that joins
/// its letters as one piece.
final class RoadLabelUnitTests: XCTestCase {
    private let tile = Tile(x: 9904, y: 5121, z: 14)

    private func roadLabels(named text: String) -> PreparedTileCPU.RoadLabels {
        let style = LabelTextStyle(fillColor: .testColor, strokeColor: .testColor, haloEm: 0.1, sizePoints: 12, weight: .bold)
        let label = ParsedRoadTextLabel(text: text,
                                        path: [SIMD2(100, 2000), SIMD2(2000, 2000), SIMD2(3900, 2100)],
                                        tile: tile,
                                        featureId: 7,
                                        hasFeatureId: true,
                                        layerName: "roads",
                                        textStyle: style)
        return TileRoadLabelsBuilder(textLayout: TextLayout(source: CoreTextGlyphSource()))
            .build(roadTextLabels: [label], tile: tile)
    }

    func testALatinNameIsPlacedLetterByLetter() throws {
        let labels = roadLabels(named: "Main St")

        let range = try XCTUnwrap(labels.glyphBoundRanges.first)
        XCTAssertEqual(range.count, 6, "Six letters, and a space that draws nothing")
        let bounds = labels.glyphBounds[range.start..<(range.start + range.count)]
        for (previous, next) in zip(bounds, bounds.dropFirst()) {
            XCTAssertGreaterThan(next.x, previous.x, "The letters follow one another along the name")
        }
    }

    func testAnArabicNameIsPlacedWordByWord() throws {
        let labels = roadLabels(named: "شارع الملك فهد")

        let range = try XCTUnwrap(labels.glyphBoundRanges.first)
        XCTAssertEqual(range.count, 3)
        let bounds = labels.glyphBounds[range.start..<(range.start + range.count)]
        for (previous, next) in zip(bounds, bounds.dropFirst()) {
            // A word's box reaches past its ink by the distance field's
            // margin, so two boxes may meet over the space between them.
            XCTAssertGreaterThan(next.x, previous.x, "The words follow one another along the name")
            XCTAssertGreaterThan(next.y, previous.y)
        }
        // Every quad of a word is placed by that word's index.
        let anchorCount = try XCTUnwrap(labels.anchorRanges.first).count
        XCTAssertGreaterThan(anchorCount, 0)
        let firstCopy = labels.localGlyphVertices.prefix(labels.localGlyphVertices.count / anchorCount)
        XCTAssertEqual(Set(firstCopy.map(\.labelIndex)), [0, 1, 2])
        XCTAssertGreaterThan(firstCopy.count, 3 * 6, "A word is more than one glyph")
    }

    func testALetterAndItsMarkArePlacedTogether() throws {
        let decomposed = roadLabels(named: "Rue E\u{0301}cole")

        XCTAssertEqual(try XCTUnwrap(decomposed.glyphBoundRanges.first).count, 8)
    }

    func testQuadsWithNoUnitsAreAUnitEach() {
        let vertices = [LabelVertex](repeating: LabelVertex(position: .zero, uv: .zero, labelIndex: 0), count: 18)
        let metrics = TextMetrics(size: TextSize(width: 1, height: 1), vertices: vertices)

        XCTAssertEqual(TileRoadLabelsBuilder.unitVertexRanges(of: metrics), [0..<6, 6..<12, 12..<18])
        XCTAssertEqual(TileRoadLabelsBuilder.unitVertexRanges(
            of: TextMetrics(size: TextSize(width: 1, height: 1), vertices: vertices, glyphUnits: [0, 0, 1])
        ), [0..<12, 12..<18])
    }
}
