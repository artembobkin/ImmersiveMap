// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import XCTest
@testable import ImmersiveMap
@testable import ImmersiveMapBakedText

final class TextShaderStrokeClampTests: XCTestCase {
    /// The range is the atlas's own, handed over with the style: an atlas
    /// of another source has another range, so the shader states none.
    func testShaderTakesTheAtlasRangeFromTheStyle() throws {
        let source = try textShaderSource()

        XCTAssertFalse(source.contains("const float distanceRange"))
        XCTAssertTrue(source.contains("computeTextDistance(in, atlasTexture, style.distanceRange)"))
        XCTAssertTrue(source.contains("float2(distanceRange)"))
    }

    /// And the range the baked atlases were made with is what the style is
    /// given for them.
    func testTheBakedAtlasesStateTheirRange() throws {
        let source = try BakedGlyphSource(bundle: XCTUnwrap(BakedTextResourceBundle.bundle()))

        XCTAssertEqual(source.atlasGeometry(for: .bold).distanceRange, 24)
        XCTAssertEqual(source.atlasGeometry(for: .thin).distanceRange, 24)
    }

    func testShaderUsesMtsdfAlphaForStrokeDistance() throws {
        let source = try textShaderSource()

        XCTAssertTrue(source.contains("atlasSample.a"))
        XCTAssertTrue(source.contains("sdfPxDist"))
        // The halo ends where it always did and fades in over its softness's
        // share of its width (LabelTextStyle.haloSoftness).
        XCTAssertTrue(source.contains("float fadePx = strokeWidthPx * style.haloSoftness;"))
        XCTAssertTrue(source.contains("half outer = half(smoothstep(-strokeWidthPx - 0.5, -strokeWidthPx + 0.5 + fadePx, distance.sdfPxDist));"))
    }

    /// A class that asks for no halo (the POIs) must get none: fill and outer
    /// edge come from two different distance fields, so their difference at
    /// zero width is not reliably zero.
    func testAZeroWidthStrokeIsSkippedRatherThanDifferenced() throws {
        let source = try textShaderSource()

        XCTAssertTrue(source.contains("half stroke = strokeWidthPx > 0.0 ? clamp(outer - fill, 0.0h, 1.0h) : 0.0h;"))
    }

    func testBaseTextFragmentCapsStrokeBeforeItFillsGlyphQuad() throws {
        let source = try textShaderSource()
        let baseFragmentSource = try XCTUnwrap(source.components(separatedBy: "fragment TextFragmentOut roadTextFragment").first)

        XCTAssertFalse(baseFragmentSource.contains("max(distance.screenPxRange - 0.75, 0.75)"))
        XCTAssertTrue(baseFragmentSource.contains("max(0.5 * distance.screenPxRange - 0.5, 0.0)"))
    }

    private func textShaderSource() throws -> String {
        try shaderSource("Text/Shaders/TextShader.metal")
    }

    private func shaderSource(_ relativePath: String) throws -> String {
        let testFileURL = URL(fileURLWithPath: #filePath)
        let packageRootURL = testFileURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let shaderURL = packageRootURL.appendingPathComponent("Sources/ImmersiveMap/" + relativePath)
        return try String(contentsOf: shaderURL, encoding: .utf8)
    }

    /// A hidden label (lost its collision, a duplicate, faded out, beyond
    /// the horizon) leaves the clip volume in the vertex stage, so the
    /// rasterizer drops it whole: alpha 0 alone would still shade every
    /// fragment of its quads.
    func testHiddenLabelsLeaveTheClipVolumeInsteadOfDrawingTransparent() throws {
        let common = try shaderSource("Labels/Shaders/Shared/LabelTextCommon.h")
        XCTAssertTrue(common.contains("static inline float4 hiddenLabelClipPosition()"))
        XCTAssertTrue(common.contains("return float4(-2.0, -2.0, 0.0, 1.0);"),
                      "Outside the volume on one side: a whole quad there is trivially rejected")
        for path in ["Labels/Shaders/Base/LabelTextVertex.metal",
                     "Labels/Shaders/Road/RoadLabelTextVertex.metal",
                     "Labels/Shaders/POI/PoiSprite.metal"] {
            let source = try shaderSource(path)
            XCTAssertTrue(source.contains("if (!isVisible) {\n        out.position = hiddenLabelClipPosition();"),
                          "\(path) must move a hidden label out of the clip volume")
            XCTAssertTrue(source.contains("fadeAlpha > 0.0"),
                          "\(path): a label faded to nothing is hidden too")
        }
    }

    /// One text pass: the fragment writes a depth that orders fill over
    /// halo across neighbouring glyph quads, both just short of the far
    /// plane the labels rasterize at.
    func testTextFragmentsOrderFillOverHaloThroughDepth() throws {
        let source = try textShaderSource()
        XCTAssertTrue(source.contains("float depth [[depth(less)]];"))
        XCTAssertTrue(source.contains("constant float kLabelFillDepth = 0.99999976;"))
        XCTAssertTrue(source.contains("constant float kLabelHaloDepth = 0.99999988;"))
        XCTAssertTrue(source.contains("out.depth = fill > 0.0h ? kLabelFillDepth : (stroke > 0.0h ? kLabelHaloDepth : 1.0);"))
        XCTAssertTrue(source.contains("fragment TextFragmentOut textFragment("))
        XCTAssertTrue(source.contains("fragment TextFragmentOut roadTextFragment("))
        let fill = Float(0.99999976), halo = Float(0.99999988)
        XCTAssertLessThan(fill, halo, "The fill is nearer, so a later halo fails lessEqual against it")
        XCTAssertLessThan(halo, 1.0, "and a later fill still passes over a halo and over the far plane")
        XCTAssertNotEqual(fill, halo, "Distinct in Float32")
    }
}
