// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import Metal
import simd

/// A font face a glyph is drawn from, by what a source can find it again
/// with: the tiles kept on disk name their faces by this, and a later
/// process asks the source for the same face.
package struct GlyphFace: Hashable, Sendable {
    /// The face's name as its source knows it (a font's PostScript name).
    package var name: String
    package var weight: LabelFontWeight
    /// A character the face was chosen for, 0 for a source's own face. A
    /// face the system keeps under a private name cannot be asked for by
    /// that name, only by asking again which face draws this character.
    package var sample: UInt32

    package init(name: String, weight: LabelFontWeight, sample: UInt32 = 0) {
        self.name = name
        self.weight = weight
        self.sample = sample
    }

    package static func == (lhs: GlyphFace, rhs: GlyphFace) -> Bool {
        lhs.name == rhs.name && lhs.weight == rhs.weight
    }

    package func hash(into hasher: inout Hasher) {
        hasher.combine(name)
        hasher.combine(weight)
    }
}

/// One glyph of one face, in the 32 bits a glyph's vertices carry it in
/// (`LabelVertex.glyph`): the face's number in the process
/// (`GlyphFaceRegistry`) over the glyph's number in the face.
package struct GlyphKey: Hashable, Sendable {
    package static let glyphBits: UInt32 = 21
    package static let glyphMask: UInt32 = (1 << glyphBits) - 1
    /// The faces a process can number.
    package static let maximumFaceCount = 1 << (32 - Int(glyphBits))

    package var rawValue: UInt32

    package init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    package init(face: UInt32, glyph: UInt32) {
        rawValue = face << Self.glyphBits | glyph & Self.glyphMask
    }

    package var face: UInt32 { rawValue >> Self.glyphBits }
    package var glyph: UInt32 { rawValue & Self.glyphMask }
}

/// The faces of the process by number. A number means something only
/// within the process that gave it, so a tile written to disk keeps its
/// faces beside their numbers (`TileGlyphFace`), and the process that
/// reads it numbers them again.
package final class GlyphFaceRegistry: @unchecked Sendable {
    package static let shared = GlyphFaceRegistry()

    private let lock = NSLock()
    private var faces: [GlyphFace] = []
    private var numbers: [GlyphFace: UInt32] = [:]

    /// The face's number, given on first sight. Nil once the process has
    /// numbered `GlyphKey.maximumFaceCount` faces.
    package func number(of face: GlyphFace) -> UInt32? {
        lock.lock()
        defer { lock.unlock() }
        if let number = numbers[face] {
            return number
        }
        guard faces.count < GlyphKey.maximumFaceCount else {
            return nil
        }
        let number = UInt32(faces.count)
        faces.append(face)
        numbers[face] = number
        return number
    }

    package func face(numbered number: UInt32) -> GlyphFace? {
        lock.lock()
        defer { lock.unlock() }
        return Int(number) < faces.count ? faces[Int(number)] : nil
    }
}

/// Where a glyph's picture lies on the line and how large the atlas keeps
/// it.
package struct GlyphPicture: Sendable {
    /// The picture's box from the glyph's place on the baseline, in ems:
    /// left, bottom, right, top.
    package var plane: SIMD4<Float>
    /// The picture's size in the atlas, in texels.
    package var texels: SIMD2<Float>

    package init(plane: SIMD4<Float>, texels: SIMD2<Float>) {
        self.plane = plane
        self.texels = texels
    }
}

/// One glyph of a line of text as its source set it.
package struct ShapedGlyph: Sendable {
    package var key: GlyphKey
    /// The glyph's place on the line, in ems: x from the line's start, y
    /// up from the baseline.
    package var position: SIMD2<Float>
    /// How far the pen moves past the glyph, in ems.
    package var advance: Float
    /// Nil for a glyph that draws nothing and only moves the pen: a
    /// space, or a character the source has no glyph for.
    package var picture: GlyphPicture?
    /// The unit of the line the glyph belongs to, counted along the line
    /// from 0. The glyphs of one unit are never moved apart: a road name
    /// bends between its units and not inside one. A unit is a letter
    /// with its marks, or a whole word of a script whose letters join.
    package var unit: Int32

    package init(key: GlyphKey,
                 position: SIMD2<Float>,
                 advance: Float,
                 picture: GlyphPicture?,
                 unit: Int32) {
        self.key = key
        self.position = position
        self.advance = advance
        self.picture = picture
        self.unit = unit
    }
}

/// The line measures of a weight, in ems.
package struct GlyphLineMetrics: Sendable {
    package var emSize: Float
    package var lineHeight: Float

    package init(emSize: Float, lineHeight: Float) {
        self.emSize = emSize
        self.lineHeight = lineHeight
    }
}

/// What the shaders need to know of the atlas a weight's glyphs are in.
package struct GlyphAtlasGeometry: Sendable {
    /// Atlas texels per em: what a width stated in ems spans in the
    /// distance field.
    package var emTexels: Float
    /// The width of the distance field's range, in atlas texels.
    package var distanceRange: Float

    package init(emTexels: Float, distanceRange: Float) {
        self.emTexels = emTexels
        self.distanceRange = distanceRange
    }
}

/// Where the glyphs of the map's text come from: what a string is set
/// as, and the atlas that holds the glyphs' pictures. The layout
/// (`TextLayout`) measures, wraps, aligns and builds vertices from what a
/// source sets, and knows nothing of fonts or atlases, so a new source of
/// glyphs is a conformance and no change to the layout or to what reads
/// it.
///
/// Setting text is arithmetic over state that does not change: the tile
/// parse calls it from its own threads.
package protocol GlyphSource: Sendable {
    /// Sets one line of `text` in `weight`, appending its glyphs to
    /// `glyphs` from the left of the line to its right, whichever way the
    /// text reads. A line break in the text is no glyph: the layout
    /// breaks the lines.
    /// - Parameter letterSpacing: extra room after every letter, in ems.
    func shape(_ text: String,
               weight: LabelFontWeight,
               letterSpacing: Float,
               into glyphs: inout [ShapedGlyph])

    /// Where a line of `text` may be broken besides its spaces and
    /// hyphens, which the layout breaks at by itself: the offsets, in
    /// unicode scalars, a new line may start at.
    func extraLineBreaks(in text: String) -> [Int]

    func lineMetrics(for weight: LabelFontWeight) -> GlyphLineMetrics

    func atlasGeometry(for weight: LabelFontWeight) -> GlyphAtlasGeometry

    /// Which names the source can draw, for the choice of a name the map
    /// can show (`TileLabelDecisions`).
    var glyphCoverage: VectorTileLabelGlyphCoverage { get }

    /// What tells the tiles prepared with this source apart from another
    /// source's, and from the same source's where its glyphs differ (a
    /// system's fonts change with the system). Part of the prepared
    /// tiles' cache identity.
    var preparedTileIdentity: String { get }

    /// The atlas the source's glyphs are drawn from on `device`.
    func makeAtlas(device: MTLDevice) -> any GlyphAtlas
}

extension GlyphSource {
    package func extraLineBreaks(in text: String) -> [Int] { [] }
}

/// The pictures of a source's glyphs on the GPU. A glyph is in the atlas
/// while something holds it: a tile holds its glyphs from its upload to
/// its release (`GlyphLease`), so an atlas that draws glyphs on demand
/// knows which it may give up.
package protocol GlyphAtlas: AnyObject, Sendable {
    /// The texture the glyphs of `weight` are sampled from.
    func texture(for weight: LabelFontWeight) -> MTLTexture

    /// Holds every glyph of `keys` once and tells where each one's
    /// picture starts, in texels from the atlas's top left corner. Nil
    /// for a glyph the atlas cannot show, which is not held. An atlas
    /// that draws on demand draws the missing glyphs here, on the
    /// caller's thread, so the frame's thread calls it only for the few
    /// glyphs of its own text.
    func hold(_ keys: [GlyphKey]) -> [SIMD2<Float>?]

    /// `hold`, but nil, holding nothing, when the missing glyphs could not
    /// be drawn now and can be later: what a tile asks, so it asks again
    /// instead of showing its names with letters missing.
    func holdIfDrawable(_ keys: [GlyphKey]) -> [SIMD2<Float>?]?

    /// `hold` when it has nothing to draw. Nil, holding nothing, when a
    /// glyph of `keys` is still to be drawn: what a tile asks first, so
    /// its upload never waits for a picture (`TileGlyphs`).
    func holdIfPresent(_ keys: [GlyphKey]) -> [SIMD2<Float>?]?

    /// Gives back one hold of every glyph of `keys`.
    func release(_ keys: [GlyphKey])
}

extension GlyphAtlas {
    package func holdIfDrawable(_ keys: [GlyphKey]) -> [SIMD2<Float>?]? {
        hold(keys)
    }
}

/// The texel a glyph the atlas cannot show is drawn from: the atlas keeps
/// its top left corner empty, so the glyph draws nothing.
package enum GlyphAtlasEmptyTexel {
    package static let uv = SIMD2<Float>(0.5, 0.5)
}
