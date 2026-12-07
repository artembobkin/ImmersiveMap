// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import simd

struct TextSize {
    let width: simd_float1
    let height: simd_float1
}

struct TextMetrics {
    let size: TextSize
    let vertices: [LabelVertex]
    /// The unit of its line each glyph quad belongs to
    /// (`ShapedGlyph.unit`), one per six vertices. The quads of one unit
    /// follow one another.
    let glyphUnits: [Int32]

    init(size: TextSize, vertices: [LabelVertex], glyphUnits: [Int32] = []) {
        self.size = size
        self.vertices = vertices
        self.glyphUnits = glyphUnits
    }
}

enum LabelTextAlignment {
    case left
    case center
    case right
}

struct LabelWrapOptions {
    let maxWidth: Float
    let maxLines: Int
    let alignment: LabelTextAlignment

    init(maxWidth: Float,
         maxLines: Int,
         alignment: LabelTextAlignment = .left) {
        self.maxWidth = maxWidth
        self.maxLines = maxLines
        self.alignment = alignment
    }
}

/// A vertex of a glyph's quad as the layout leaves it and as the atlas
/// completes it. The layout knows a glyph's picture by its size alone, so
/// it writes `uv` in texels from the picture's top left corner and names
/// the glyph in `glyph`. Whoever draws the vertices has the atlas place
/// the glyph and moves `uv` to the picture's place (`GlyphAtlasPlacement`),
/// after which `uv` is in texels from the atlas's top left corner, which
/// the fragment stages divide by the texture's size.
protocol GlyphQuadVertex {
    var uv: SIMD2<Float> { get set }
    /// `GlyphKey.rawValue`.
    var glyph: UInt32 { get set }
}

struct TextVertex: GlyphQuadVertex {
    var position: SIMD4<Float> // x, y, z=0, w=1
    var uv: SIMD2<Float>
    var glyph: UInt32 = 0
}

/// The vertex of the labels' draws: a glyph's (`GlyphQuadVertex`), an
/// icon's or a route sign plate's. `glyph` lies in what was padding
/// before `spriteUV`, so the stride is what it was, and no shader reads
/// it.
struct LabelVertex: GlyphQuadVertex {
    var position: SIMD2<Float>
    var uv: SIMD2<Float>
    var labelIndex: simd_int1
    var glyph: UInt32
    var spriteUV: SIMD2<Float>

    init(position: SIMD2<Float>,
         uv: SIMD2<Float>,
         labelIndex: simd_int1,
         glyph: UInt32 = 0,
         spriteUV: SIMD2<Float> = .zero) {
        self.position = position
        self.uv = uv
        self.labelIndex = labelIndex
        self.glyph = glyph
        self.spriteUV = spriteUV
    }
}

struct TextEntry {
    let text: String
    let position: SIMD2<Float>
    let scale: Float
    
    init(text: String, position: SIMD2<Float>, scale: Float = 1.0) {
        self.text = text
        self.position = position
        self.scale = scale
    }
}

/// The `Text` folder: text atlas decoding, glyph metrics, label text layout
/// (measure, wrap, align), the vertex data shared with the draws, the
/// glyph-atlas textures and the pipeline of plain text. Text data and
/// geometry only: no schema-specific name or language rules, no runtime
/// label caches, collision state or fade policy, no tile loading. The text
/// shader sits beside it in `Text/Shaders`. The pipelines the labels draw
/// by are the labels' own (`LabelPipelines`).
///
/// The layout of text: a string in, glyph quads and their size out,
/// measured, wrapped and aligned from the glyphs a source sets the string
/// as (`GlyphSource`). Arithmetic alone, with no GPU and no state that
/// changes, so the tile parse calls it from its own threads.
final class TextLayout: Sendable {
    // 7: glyph quads are baked in layout points rather than device pixels.
    // 8: a glyph's vertices name the glyph and carry its picture's size
    // (`GlyphQuadVertex`), where they carried a place in a baked atlas.
    static let preparedTileTextRevisionValue: UInt32 = 8

    private struct LabelLineLayout {
        let vertices: [LabelVertex]
        let units: [Int32]
        let minX: Float
        let minY: Float
        let maxX: Float
        let maxY: Float

        var width: Float {
            max(0.0, maxX - minX)
        }

        var height: Float {
            max(0.0, maxY - minY)
        }
    }

    private enum LabelWrapSegment {
        case text(String)
        case forcedBreak
    }

    let source: any GlyphSource

    init(source: any GlyphSource) {
        self.source = source
    }

    /// What tells the prepared tiles of this layout apart: the revision
    /// of the layout itself and the source it sets text with
    /// (`GlyphSource.preparedTileIdentity`), folded into one number.
    var preparedTileTextRevision: UInt32 {
        var hash: UInt32 = 2_166_136_261
        for byte in "\(Self.preparedTileTextRevisionValue)/\(source.preparedTileIdentity)".utf8 {
            hash = (hash ^ UInt32(byte)) &* 16_777_619
        }
        return hash
    }

    func collectMultiTextVertices(for entries: [TextEntry]) -> [TextVertex] {
        var allVertices: [TextVertex] = []
        collectMultiTextVertices(into: &allVertices, for: entries)
        return allVertices
    }

    func collectMultiTextVertices(into vertices: inout [TextVertex], for entries: [TextEntry]) {
        vertices.removeAll(keepingCapacity: true)
        vertices.reserveCapacity(Self.estimatedVertexCapacity(for: entries))

        for entry in entries {
            collectTextVertices(into: &vertices,
                                for: entry.text,
                                at: entry.position,
                                scale: entry.scale)
        }
    }
    
    /// - Parameter letterSpacing: extra room after every character, in ems:
    ///   the tracking a spaced-out name is set with.
    func collectLabelVertices(for text: String,
                              labelIndex: simd_int1,
                              scale: Float,
                              wrap: LabelWrapOptions? = nil,
                              normalizeY: Bool = true,
                              weight: LabelFontWeight = .bold,
                              letterSpacing: Float = 0) -> TextMetrics {
        if let wrap,
           wrap.maxLines > 1,
           wrap.maxWidth > 0 {
            let wrapped = collectWrappedLabelVertices(for: text,
                                                      labelIndex: labelIndex,
                                                      scale: scale,
                                                      wrap: wrap,
                                                      normalizeY: normalizeY,
                                                      weight: weight,
                                                      letterSpacing: letterSpacing)
            if wrapped.vertices.isEmpty == false {
                return wrapped
            }
        }

        return collectSingleLineLabelVertices(for: text,
                                              labelIndex: labelIndex,
                                              scale: scale,
                                              normalizeY: normalizeY,
                                              weight: weight,
                                              letterSpacing: letterSpacing)
    }

    private func collectSingleLineLabelVertices(for text: String,
                                                labelIndex: simd_int1,
                                                scale: Float,
                                                normalizeY: Bool,
                                                weight: LabelFontWeight,
                                                letterSpacing: Float) -> TextMetrics {
        guard let layout = makeLineLayout(for: text,
                                          labelIndex: labelIndex,
                                          scale: scale,
                                          baselineY: 0.0,
                                          weight: weight,
                                          letterSpacing: letterSpacing) else {
            return TextMetrics(size: TextSize(width: 0.0, height: 0.0), vertices: [])
        }

        return normalizedTextMetrics(vertices: layout.vertices,
                                     units: layout.units,
                                     minX: layout.minX,
                                     minY: layout.minY,
                                     maxX: layout.maxX,
                                     maxY: layout.maxY,
                                     normalizeY: normalizeY)
    }

    func collectTextVertices(for text: String, at position: SIMD2<Float>, scale: Float = 1.0) -> [TextVertex] {
        var vertices: [TextVertex] = []
        collectTextVertices(into: &vertices, for: text, at: position, scale: scale)
        return vertices
    }

    private func collectWrappedLabelVertices(for text: String,
                                             labelIndex: simd_int1,
                                             scale: Float,
                                             wrap: LabelWrapOptions,
                                             normalizeY: Bool,
                                             weight: LabelFontWeight,
                                             letterSpacing: Float) -> TextMetrics {
        let lines = wrappedLines(for: text,
                                 scale: scale,
                                 weight: weight,
                                 letterSpacing: letterSpacing,
                                 wrap: wrap)
        guard lines.isEmpty == false else {
            return TextMetrics(size: TextSize(width: 0.0, height: 0.0), vertices: [])
        }

        let lineAdvance = max(source.lineMetrics(for: weight).lineHeight * scale, scale)
        var lineLayouts: [LabelLineLayout] = []
        lineLayouts.reserveCapacity(lines.count)

        for (index, line) in lines.enumerated() {
            guard let layout = makeLineLayout(for: line,
                                              labelIndex: labelIndex,
                                              scale: scale,
                                              baselineY: -Float(index) * lineAdvance,
                                              weight: weight,
                                              letterSpacing: letterSpacing) else {
                continue
            }
            lineLayouts.append(layout)
        }

        guard lineLayouts.isEmpty == false else {
            return TextMetrics(size: TextSize(width: 0.0, height: 0.0), vertices: [])
        }

        let totalWidth = lineLayouts.map(\.width).max() ?? 0.0
        let totalVertexCount = lineLayouts.reduce(0) { $0 + $1.vertices.count }
        var vertices: [LabelVertex] = []
        vertices.reserveCapacity(totalVertexCount)
        // A unit is counted along its own line: the lines' units are told
        // apart by where the line before them ended.
        var units: [Int32] = []
        var unitBase: Int32 = 0
        var minX = Float.greatestFiniteMagnitude
        var minY = Float.greatestFiniteMagnitude
        var maxX = -Float.greatestFiniteMagnitude
        var maxY = -Float.greatestFiniteMagnitude

        for layout in lineLayouts {
            let lineWidth = layout.width
            let alignedOriginX: Float
            switch wrap.alignment {
            case .left:
                alignedOriginX = 0.0
            case .center:
                alignedOriginX = (totalWidth - lineWidth) * 0.5
            case .right:
                alignedOriginX = totalWidth - lineWidth
            }
            let offsetX = alignedOriginX - layout.minX

            for var vertex in layout.vertices {
                vertex.position.x += offsetX
                vertices.append(vertex)
            }
            units.append(contentsOf: layout.units.map { $0 + unitBase })
            unitBase += (layout.units.max() ?? -1) + 1

            let shiftedMinX = layout.minX + offsetX
            let shiftedMaxX = layout.maxX + offsetX
            minX = min(minX, shiftedMinX)
            minY = min(minY, layout.minY)
            maxX = max(maxX, shiftedMaxX)
            maxY = max(maxY, layout.maxY)
        }

        return normalizedTextMetrics(vertices: vertices,
                                     units: units,
                                     minX: minX,
                                     minY: minY,
                                     maxX: maxX,
                                     maxY: maxY,
                                     normalizeY: normalizeY)
    }

    private func makeLineLayout(for text: String,
                                labelIndex: simd_int1,
                                scale: Float,
                                baselineY: Float,
                                weight: LabelFontWeight,
                                letterSpacing: Float) -> LabelLineLayout? {
        var glyphs: [ShapedGlyph] = []
        source.shape(text, weight: weight, letterSpacing: letterSpacing, into: &glyphs)
        var vertices: [LabelVertex] = []
        var units: [Int32] = []
        var minX = Float.greatestFiniteMagnitude
        var minY = Float.greatestFiniteMagnitude
        var maxX = -Float.greatestFiniteMagnitude
        var maxY = -Float.greatestFiniteMagnitude
        vertices.reserveCapacity(glyphs.count * 6)
        units.reserveCapacity(glyphs.count)

        for glyph in glyphs {
            guard let picture = glyph.picture else {
                continue
            }

            let left = (glyph.position.x + picture.plane.x) * scale
            let bottom = baselineY + (glyph.position.y + picture.plane.y) * scale
            let right = left + (picture.plane.z - picture.plane.x) * scale
            let top = bottom + (picture.plane.w - picture.plane.y) * scale
            // The picture's corners in its own texels, rows from the top.
            let size = picture.texels
            let key = glyph.key.rawValue
            func vertex(_ x: Float, _ y: Float, _ u: Float, _ v: Float) -> LabelVertex {
                LabelVertex(position: SIMD2<Float>(x, y), uv: SIMD2<Float>(u, v), labelIndex: labelIndex, glyph: key)
            }

            vertices.append(vertex(left, bottom, 0, size.y))
            vertices.append(vertex(right, bottom, size.x, size.y))
            vertices.append(vertex(left, top, 0, 0))
            vertices.append(vertex(right, bottom, size.x, size.y))
            vertices.append(vertex(right, top, size.x, 0))
            vertices.append(vertex(left, top, 0, 0))
            units.append(glyph.unit)

            minX = min(minX, left)
            minY = min(minY, bottom)
            maxX = max(maxX, right)
            maxY = max(maxY, top)
        }

        guard vertices.isEmpty == false,
              minX.isFinite, minY.isFinite, maxX.isFinite, maxY.isFinite else {
            return nil
        }

        return LabelLineLayout(vertices: vertices,
                               units: units,
                               minX: minX,
                               minY: minY,
                               maxX: maxX,
                               maxY: maxY)
    }

    private func normalizedTextMetrics(vertices: [LabelVertex],
                                       units: [Int32],
                                       minX: Float,
                                       minY: Float,
                                       maxX: Float,
                                       maxY: Float,
                                       normalizeY: Bool) -> TextMetrics {
        guard vertices.isEmpty == false,
              minX.isFinite, minY.isFinite, maxX.isFinite, maxY.isFinite else {
            return TextMetrics(size: TextSize(width: 0.0, height: 0.0), vertices: [])
        }

        let width = max(0.0, maxX - minX)
        let height = max(0.0, maxY - minY)
        let shiftX = minX
        let shiftY = normalizeY ? minY : 0.0
        var shiftedVertices = vertices
        if shiftX != 0.0 || shiftY != 0.0 {
            for index in shiftedVertices.indices {
                shiftedVertices[index].position.x -= shiftX
                shiftedVertices[index].position.y -= shiftY
            }
        }

        return TextMetrics(size: TextSize(width: width, height: height),
                           vertices: shiftedVertices,
                           glyphUnits: units)
    }

    private func wrappedLines(for text: String,
                              scale: Float,
                              weight: LabelFontWeight,
                              letterSpacing: Float,
                              wrap: LabelWrapOptions) -> [String] {
        let maxLines = max(1, wrap.maxLines)
        let segments = makeWrapSegments(from: text)
        guard segments.isEmpty == false else {
            return text.isEmpty ? [] : [text]
        }

        var lines: [String] = []
        lines.reserveCapacity(maxLines)
        var currentLine = ""
        var needsCollapsedBreakSeparator = false

        for segment in segments {
            switch segment {
            case .forcedBreak:
                if lines.count >= maxLines - 1 {
                    needsCollapsedBreakSeparator = currentLine.isEmpty == false
                    continue
                }
                let normalized = trimTrailingWhitespace(in: currentLine)
                if normalized.isEmpty == false {
                    lines.append(normalized)
                }
                currentLine = ""
                needsCollapsedBreakSeparator = false

            case .text(let rawSegment):
                var segmentText = currentLine.isEmpty ? trimLeadingWhitespace(in: rawSegment) : rawSegment
                if segmentText.isEmpty {
                    continue
                }

                if lines.count >= maxLines - 1 {
                    if needsCollapsedBreakSeparator,
                       currentLine.isEmpty == false,
                       currentLine.hasSuffix("-") == false,
                       startsWithWhitespace(segmentText) == false {
                        currentLine.append(" ")
                    }
                    if currentLine.isEmpty {
                        segmentText = trimLeadingWhitespace(in: segmentText)
                    }
                    currentLine.append(segmentText)
                    needsCollapsedBreakSeparator = false
                    continue
                }

                if currentLine.isEmpty {
                    currentLine = segmentText
                    continue
                }

                let candidate = currentLine + segmentText
                if measureTextWidth(for: candidate,
                                    scale: scale,
                                    weight: weight,
                                    letterSpacing: letterSpacing) <= wrap.maxWidth {
                    currentLine = candidate
                } else {
                    let normalized = trimTrailingWhitespace(in: currentLine)
                    if normalized.isEmpty == false {
                        lines.append(normalized)
                    }
                    currentLine = trimLeadingWhitespace(in: segmentText)
                }
            }
        }

        let normalized = trimTrailingWhitespace(in: currentLine)
        if normalized.isEmpty == false {
            lines.append(normalized)
        }

        if lines.isEmpty, text.isEmpty == false {
            return [trimTrailingWhitespace(in: trimLeadingWhitespace(in: text))]
        }

        return Array(lines.prefix(maxLines))
    }

    private func measureTextWidth(for text: String,
                                  scale: Float,
                                  weight: LabelFontWeight,
                                  letterSpacing: Float) -> Float {
        guard let bounds = measureTextBounds(for: text,
                                             scale: scale,
                                             weight: weight,
                                             letterSpacing: letterSpacing) else {
            return 0.0
        }
        return max(0.0, bounds.maxX - bounds.minX)
    }

    private func measureTextBounds(for text: String,
                                   scale: Float,
                                   weight: LabelFontWeight,
                                   letterSpacing: Float) -> (minX: Float, maxX: Float)? {
        var glyphs: [ShapedGlyph] = []
        source.shape(text, weight: weight, letterSpacing: letterSpacing, into: &glyphs)
        var minX = Float.greatestFiniteMagnitude
        var maxX = -Float.greatestFiniteMagnitude

        for glyph in glyphs {
            if let picture = glyph.picture {
                minX = min(minX, (glyph.position.x + picture.plane.x) * scale)
                maxX = max(maxX, (glyph.position.x + picture.plane.z) * scale)
            }
        }

        guard minX.isFinite, maxX.isFinite else {
            return nil
        }

        return (minX, maxX)
    }

    private func makeWrapSegments(from text: String) -> [LabelWrapSegment] {
        var segments: [LabelWrapSegment] = []
        segments.reserveCapacity(text.count)
        var current = ""
        // Where the source lets a line break besides the spaces and the
        // hyphens: between the characters of a script written without
        // spaces.
        let extraBreaks = Set(source.extraLineBreaks(in: text))

        for (offset, scalar) in text.unicodeScalars.enumerated() {
            if extraBreaks.contains(offset), current.isEmpty == false {
                segments.append(.text(current))
                current.removeAll(keepingCapacity: true)
            }
            if scalar == "\n" {
                if current.isEmpty == false {
                    segments.append(.text(current))
                    current.removeAll(keepingCapacity: true)
                }
                segments.append(.forcedBreak)
                continue
            }

            current.unicodeScalars.append(scalar)
            if CharacterSet.whitespaces.contains(scalar) || scalar == "-" {
                segments.append(.text(current))
                current.removeAll(keepingCapacity: true)
            }
        }

        if current.isEmpty == false {
            segments.append(.text(current))
        }

        return segments
    }

    private func trimLeadingWhitespace(in text: String) -> String {
        let scalars = text.unicodeScalars.drop(while: { CharacterSet.whitespacesAndNewlines.contains($0) })
        return String(String.UnicodeScalarView(scalars))
    }

    private func trimTrailingWhitespace(in text: String) -> String {
        let scalars = Array(text.unicodeScalars)
        var end = scalars.count
        while end > 0 && CharacterSet.whitespacesAndNewlines.contains(scalars[end - 1]) {
            end -= 1
        }
        return String(String.UnicodeScalarView(scalars[..<end]))
    }

    private func startsWithWhitespace(_ text: String) -> Bool {
        guard let scalar = text.unicodeScalars.first else {
            return false
        }
        return CharacterSet.whitespacesAndNewlines.contains(scalar)
    }

    private func collectTextVertices(into vertices: inout [TextVertex],
                                     for text: String,
                                     at position: SIMD2<Float>,
                                     scale: Float) {
        var glyphs: [ShapedGlyph] = []
        source.shape(text, weight: .bold, letterSpacing: 0, into: &glyphs)
        let y = position.y  // Baseline at position.y
        vertices.reserveCapacity(vertices.count + glyphs.count * 6)

        for glyph in glyphs {
            guard let picture = glyph.picture else {
                continue
            }

            let left = position.x + (glyph.position.x + picture.plane.x) * scale
            let bottom = y + (glyph.position.y + picture.plane.y) * scale
            let right = left + (picture.plane.z - picture.plane.x) * scale
            let top = bottom + (picture.plane.w - picture.plane.y) * scale
            let size = picture.texels
            let key = glyph.key.rawValue
            func vertex(_ x: Float, _ y: Float, _ u: Float, _ v: Float) -> TextVertex {
                TextVertex(position: SIMD4<Float>(x, y, 0, 1), uv: SIMD2<Float>(u, v), glyph: key)
            }

            vertices.append(vertex(left, bottom, 0, size.y))
            vertices.append(vertex(right, bottom, size.x, size.y))
            vertices.append(vertex(left, top, 0, 0))
            vertices.append(vertex(right, bottom, size.x, size.y))
            vertices.append(vertex(right, top, size.x, 0))
            vertices.append(vertex(left, top, 0, 0))
        }
    }

    static func estimatedVertexCapacity(for entries: [TextEntry]) -> Int {
        entries.reduce(into: 0) { partialResult, entry in
            partialResult += entry.text.unicodeScalars.count * 6
        }
    }
}
