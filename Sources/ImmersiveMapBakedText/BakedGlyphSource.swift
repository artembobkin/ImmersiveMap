// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import ImmersiveMap
import Metal
import simd

struct AtlasData: Codable {
    let atlas: AtlasInfo
    let metrics: Metrics
    let glyphs: [Glyph]
}

struct AtlasInfo: Codable {
    let type: String
    let distanceRange: CGFloat
    let distanceRangeMiddle: CGFloat
    let size: CGFloat
    let width: Int
    let height: Int
    let yOrigin: String
}

struct Metrics: Codable {
    let emSize: CGFloat
    let lineHeight: CGFloat
    let ascender: CGFloat
    let descender: CGFloat
    let underlineY: CGFloat
    let underlineThickness: CGFloat
}

struct Glyph: Codable {
    let unicode: UInt32
    let advance: CGFloat
    var planeBounds: Bounds?
    var atlasBounds: Bounds?
    
    enum CodingKeys: String, CodingKey {
        case unicode, advance, planeBounds = "planeBounds", atlasBounds = "atlasBounds"
    }
}

struct Bounds: Codable {
    let left: CGFloat
    let bottom: CGFloat
    let right: CGFloat
    let top: CGFloat
}

/// The glyphs of the two baked text atlases, the bold and the thin: what
/// the atlas JSON states about each glyph, set one glyph to a character
/// in the order of the text. Data alone, read from the resource bundle
/// with no GPU, so the text layout (`TextLayout`) works wherever a tile is
/// parsed or a test runs. The pixels the metrics describe are
/// `BakedGlyphAtlas`'s.
final class BakedGlyphSource: GlyphSource {
    static let boldAtlasName = "atlas"
    static let thinAtlasName = "atlas_thin"
    static let faceName = "ImmersiveMap.baked"

    let bold: AtlasData
    let thin: AtlasData
    private let bundle: Bundle
    private let boldGlyphs: [UInt32: BakedGlyph]
    private let thinGlyphs: [UInt32: BakedGlyph]
    private let boldFace: UInt32
    private let thinFace: UInt32

    /// A glyph as an atlas states it: its advance, its picture, and where
    /// the picture starts in the atlas, in texels from the top left.
    struct BakedGlyph {
        var advance: Float
        var picture: GlyphPicture?
        var origin: SIMD2<Float>
    }

    /// `bundle` holds the atlases (`BakedTextResourceBundle`). A missing
    /// bold atlas leaves an empty one, a missing thin atlas the bold one.
    init(bundle: Bundle) {
        let bold = Self.load(named: Self.boldAtlasName, bundle: bundle) ?? Self.makeFallbackAtlasData()
        let thin = Self.load(named: Self.thinAtlasName, bundle: bundle) ?? bold
        self.bundle = bundle
        self.bold = bold
        self.thin = thin
        self.boldGlyphs = Self.makeGlyphs(of: bold)
        self.thinGlyphs = Self.makeGlyphs(of: thin)
        self.boldFace = GlyphFaceRegistry.shared.number(of: GlyphFace(name: Self.faceName, weight: .bold)) ?? 0
        self.thinFace = GlyphFaceRegistry.shared.number(of: GlyphFace(name: Self.faceName, weight: .thin)) ?? 0
    }

    func atlasData(for weight: LabelFontWeight) -> AtlasData {
        switch weight {
        case .bold:
            return bold
        case .thin:
            return thin
        }
    }

    /// Where the picture of a glyph starts in its atlas, nil for a glyph
    /// the atlases do not hold.
    func origin(of key: GlyphKey) -> SIMD2<Float>? {
        let table: [UInt32: BakedGlyph]
        if key.face == boldFace {
            table = boldGlyphs
        } else if key.face == thinFace {
            table = thinGlyphs
        } else {
            return nil
        }
        guard let glyph = table[key.glyph], glyph.picture != nil else {
            return nil
        }
        return glyph.origin
    }

    // MARK: - GlyphSource

    func shape(_ text: String,
               weight: LabelFontWeight,
               letterSpacing: Float,
               into glyphs: inout [ShapedGlyph]) {
        let table = weight == .bold ? boldGlyphs : thinGlyphs
        let face = weight == .bold ? boldFace : thinFace
        // A character the atlas has no glyph for leaves a quarter of an em.
        let missingAdvance = Float(atlasData(for: weight).metrics.emSize) * 0.25
        var x: Float = 0
        var unit: Int32 = 0
        for scalar in text.unicodeScalars where scalar != "\n" {
            let glyph = table[scalar.value]
            let advance = glyph?.advance ?? missingAdvance
            glyphs.append(ShapedGlyph(key: GlyphKey(face: face, glyph: scalar.value),
                                      position: SIMD2<Float>(x, 0),
                                      advance: advance,
                                      picture: glyph?.picture,
                                      unit: unit))
            x += advance + letterSpacing
            unit += 1
        }
    }

    func lineMetrics(for weight: LabelFontWeight) -> GlyphLineMetrics {
        let metrics = atlasData(for: weight).metrics
        return GlyphLineMetrics(emSize: Float(metrics.emSize), lineHeight: Float(metrics.lineHeight))
    }

    func atlasGeometry(for weight: LabelFontWeight) -> GlyphAtlasGeometry {
        let atlas = atlasData(for: weight).atlas
        return GlyphAtlasGeometry(emTexels: Float(atlas.size), distanceRange: Float(atlas.distanceRange))
    }

    var glyphCoverage: VectorTileLabelGlyphCoverage {
        VectorTileLabelGlyphCoverage(atlasData: bold, thinAtlasData: thin)
    }

    var preparedTileIdentity: String { "baked" }

    func makeAtlas(device: MTLDevice) -> any GlyphAtlas {
        BakedGlyphAtlas(device: device, source: self, bundle: bundle)
    }

    /// Every glyph of an atlas as the layout takes it.
    private static func makeGlyphs(of data: AtlasData) -> [UInt32: BakedGlyph] {
        var glyphs: [UInt32: BakedGlyph] = [:]
        glyphs.reserveCapacity(data.glyphs.count)
        let height = Float(data.atlas.height)
        for glyph in data.glyphs {
            var picture: GlyphPicture?
            var origin = SIMD2<Float>.zero
            if let atlasBounds = glyph.atlasBounds {
                let planeLeft = Float(glyph.planeBounds?.left ?? 0)
                let planeBottom = Float(glyph.planeBounds?.bottom ?? 0)
                let planeRight = Float(glyph.planeBounds?.right ?? CGFloat(planeLeft))
                let planeTop = Float(glyph.planeBounds?.top ?? CGFloat(planeBottom))
                // The atlas JSON counts rows from the bottom, the texture
                // from the top.
                origin = SIMD2(Float(atlasBounds.left), height - Float(atlasBounds.top))
                picture = GlyphPicture(plane: SIMD4(planeLeft, planeBottom, planeRight, planeTop),
                                       texels: SIMD2(Float(atlasBounds.right - atlasBounds.left),
                                                     Float(atlasBounds.top - atlasBounds.bottom)))
            }
            glyphs[glyph.unicode] = BakedGlyph(advance: Float(glyph.advance), picture: picture, origin: origin)
        }
        return glyphs
    }

    private static func load(named name: String, bundle: Bundle) -> AtlasData? {
        guard let url = bundle.url(forResource: name, withExtension: "json") else {
            #if DEBUG
            print("Could not find atlas JSON in bundle: \(name).json")
            #endif
            return nil
        }
        do {
            let data = try Data(contentsOf: url)
            let atlas = try JSONDecoder().decode(AtlasData.self, from: data)
            return atlas
        } catch {
            #if DEBUG
            print("Failed to decode atlas JSON \(name).json: \(error)")
            #endif
            return nil
        }
    }

    private static func makeFallbackAtlasData() -> AtlasData {
        return AtlasData(
            atlas: AtlasInfo(type: "fallback",
                             distanceRange: 0,
                             distanceRangeMiddle: 0,
                             size: 1,
                             width: 1,
                             height: 1,
                             yOrigin: "bottom"),
            metrics: Metrics(emSize: 1,
                             lineHeight: 1,
                             ascender: 0,
                             descender: 0,
                             underlineY: 0,
                             underlineThickness: 0),
            glyphs: []
        )
    }
}

extension VectorTileLabelGlyphCoverage {
    /// The characters two atlases hold between them.
    init(atlasData: AtlasData, thinAtlasData: AtlasData) {
        self.init(supportedScalars: Set((atlasData.glyphs + thinAtlasData.glyphs).map(\.unicode)))
    }
}
