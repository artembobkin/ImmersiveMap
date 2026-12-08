// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import CoreGraphics
import CoreText
import Foundation
import Metal
import simd

/// The glyphs of the system's fonts, set by Core Text: the map's text in
/// the system's own face, in every script the system has a font for.
///
/// A string is shaped as the system shapes it (`CTLine`): the letters of
/// a script that joins are joined, the marks sit on their letters, a
/// script written from the right runs from the right, and a character the
/// system face lacks is drawn from the face the system falls back to. So
/// a glyph here is a glyph of a font, not a character, and its key names
/// the font's face and the glyph's number in it.
///
/// Nothing is baked: a glyph's picture is drawn when a tile first shows
/// it, as a distance field of one channel made on the GPU
/// (`GlyphDistanceFieldBuilder`), into an atlas of one size
/// (`DynamicGlyphAtlas`). The fonts are set at the size
/// of the atlas's em, so a texel of the atlas is a point of the font, and
/// every measure is divided by that size on its way to the layout.
///
/// Shaping runs on the tile parse's threads. The fonts are immutable, and
/// the tables of faces and pictures are behind a lock.
package final class CoreTextGlyphSource: GlyphSource, @unchecked Sendable {
    /// Atlas texels per em: the size the fonts are set at.
    package static let emTexels: CGFloat = 48
    /// The width of the distance field's range in texels. Half of it lies
    /// outside a glyph, which is how wide a halo can be drawn: a third of
    /// the text's size.
    package static let distanceRange: CGFloat = 16
    /// The side of the atlas's texture, in texels: 16 MB of one channel,
    /// made once and never resized, so the text's memory is the same
    /// from the first glyph to the last. About three thousand pictures
    /// of an ideograph fit, more of smaller letters.
    package static let atlasSide = 4096
    /// The texels a picture reaches past the glyph's ink on every side:
    /// the outer half of the range.
    private static let margin = distanceRange / 2

    private let boldFont: CTFont
    private let thinFont: CTFont
    private let lineHeights: [LabelFontWeight: Float]
    private let lock = NSLock()
    private var fonts: [UInt32: CTFont] = [:]
    private var faceNumbers: [FaceName: UInt32] = [:]
    private var pictures: [GlyphKey: GlyphPicture?] = [:]

    private struct FaceName: Hashable {
        var name: String
        var weight: LabelFontWeight
    }

    package init() {
        boldFont = Self.makeSystemFont(weight: Self.fontWeight(of: .bold))
        thinFont = Self.makeSystemFont(weight: Self.fontWeight(of: .thin))
        var lineHeights: [LabelFontWeight: Float] = [:]
        for (weight, font) in [(LabelFontWeight.bold, boldFont), (.thin, thinFont)] {
            let height = CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font)
            lineHeights[weight] = Float(height / Self.emTexels)
        }
        self.lineHeights = lineHeights
        _ = faceNumber(of: boldFont, weight: .bold, sample: 0)
        _ = faceNumber(of: thinFont, weight: .thin, sample: 0)
    }

    // MARK: - GlyphSource

    package func shape(_ text: String,
                       weight: LabelFontWeight,
                       letterSpacing: Float,
                       into glyphs: inout [ShapedGlyph]) {
        let string = text.contains("\n") ? text.replacingOccurrences(of: "\n", with: "") : text
        guard string.isEmpty == false else {
            return
        }
        let units = Self.units(of: string)
        var attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): baseFont(for: weight)
        ]
        // Room between the letters of a script that joins them would take
        // the word apart.
        if letterSpacing != 0, units.joins == false {
            attributes[NSAttributedString.Key(kCTKernAttributeName as String)] =
                CGFloat(letterSpacing) * Self.emTexels
        }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
        guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else {
            return
        }
        let utf16 = Array(string.utf16)
        let em = Float(Self.emTexels)

        let firstNew = glyphs.count
        var runGlyphs: [CGGlyph] = []
        var positions: [CGPoint] = []
        var advances: [CGSize] = []
        var indices: [CFIndex] = []
        for run in runs {
            let count = CTRunGetGlyphCount(run)
            guard count > 0,
                  let runFont = Self.font(of: run) else {
                continue
            }
            runGlyphs = [CGGlyph](repeating: 0, count: count)
            positions = [CGPoint](repeating: .zero, count: count)
            advances = [CGSize](repeating: .zero, count: count)
            indices = [CFIndex](repeating: 0, count: count)
            let whole = CFRange(location: 0, length: 0)
            CTRunGetGlyphs(run, whole, &runGlyphs)
            CTRunGetPositions(run, whole, &positions)
            CTRunGetAdvances(run, whole, &advances)
            CTRunGetStringIndices(run, whole, &indices)

            let sample = indices.first.map { Self.scalar(at: $0, in: utf16) } ?? 0
            let face = faceNumber(of: runFont, weight: weight, sample: sample)
            for index in 0..<count {
                let stringIndex = min(max(indices[index], 0), units.unitOfUTF16.count - 1)
                var picture: GlyphPicture?
                var key = GlyphKey(face: 0, glyph: 0)
                if let face {
                    key = GlyphKey(face: face, glyph: UInt32(runGlyphs[index]))
                    picture = self.picture(of: key, glyph: runGlyphs[index], font: runFont)
                }
                glyphs.append(ShapedGlyph(key: key,
                                          position: SIMD2<Float>(Float(positions[index].x) / em,
                                                                 Float(positions[index].y) / em),
                                          advance: Float(advances[index].width) / em,
                                          picture: picture,
                                          unit: units.unitOfUTF16[stringIndex]))
            }
        }
        // The runs come from the left of the line, but a run that reads
        // from the right keeps its glyphs in the order of the text.
        let isOrdered = zip(glyphs[firstNew...], glyphs[firstNew...].dropFirst())
            .allSatisfy { $0.position.x <= $1.position.x }
        if isOrdered == false {
            let ordered = glyphs[firstNew...].enumerated().sorted { lhs, rhs in
                lhs.element.position.x != rhs.element.position.x
                    ? lhs.element.position.x < rhs.element.position.x
                    : lhs.offset < rhs.offset
            }.map(\.element)
            glyphs.replaceSubrange(firstNew..., with: ordered)
        }
    }

    /// The starts of the words of a script written without spaces, as the
    /// system's tokenizer finds them.
    package func extraLineBreaks(in text: String) -> [Int] {
        guard text.unicodeScalars.contains(where: TextScripts.writesWithoutSpaces) else {
            return []
        }
        let string = text as CFString
        let tokenizer = CFStringTokenizerCreate(nil,
                                                string,
                                                CFRange(location: 0, length: CFStringGetLength(string)),
                                                kCFStringTokenizerUnitWordBoundary,
                                                nil)
        var utf16Starts: Set<Int> = []
        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            if range.location > 0 {
                utf16Starts.insert(range.location)
            }
        }
        guard utf16Starts.isEmpty == false else {
            return []
        }
        // The layout counts in scalars.
        var breaks: [Int] = []
        var utf16Offset = 0
        var previous: Unicode.Scalar?
        for (offset, scalar) in text.unicodeScalars.enumerated() {
            if utf16Starts.contains(utf16Offset),
               let previous,
               TextScripts.writesWithoutSpaces(previous) || TextScripts.writesWithoutSpaces(scalar) {
                breaks.append(offset)
            }
            utf16Offset += scalar.utf16.count
            previous = scalar
        }
        return breaks
    }

    package func lineMetrics(for weight: LabelFontWeight) -> GlyphLineMetrics {
        GlyphLineMetrics(emSize: 1, lineHeight: lineHeights[weight] ?? 1.2)
    }

    package func atlasGeometry(for weight: LabelFontWeight) -> GlyphAtlasGeometry {
        GlyphAtlasGeometry(emTexels: Float(Self.emTexels), distanceRange: Float(Self.distanceRange))
    }

    package var glyphCoverage: VectorTileLabelGlyphCoverage {
        .everything
    }

    /// The system's fonts change with the system, and with them the
    /// glyphs' numbers and measures.
    package var preparedTileIdentity: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "system-\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
            + "-\(Int(Self.emTexels))-\(Int(Self.distanceRange))"
    }

    package func makeAtlas(device: MTLDevice) -> any GlyphAtlas {
        guard let builder = GlyphDistanceFieldBuilder(device: device, range: Float(Self.distanceRange)) else {
            fatalError("The device does not run Metal Performance Shaders")
        }
        return DynamicGlyphAtlas(device: device,
                                 side: Self.atlasSide,
                                 rasterize: { [self] keys in bitmaps(of: keys, builder: builder) })
    }

    // MARK: - Pictures

    /// The glyphs' pictures as the atlas keeps them, nil for a glyph with
    /// nothing to draw: their coverage drawn by the fonts, turned into
    /// distance fields by the GPU, all together.
    /// - Returns: nil when the GPU did not do the work, as it does not
    ///   for an app in the background: the glyphs are asked for again.
    func bitmaps(of keys: [GlyphKey], builder: GlyphDistanceFieldBuilder) -> [GlyphBitmap?]? {
        let coverages = keys.map { coverage(of: $0, scale: GlyphDistanceFieldBuilder.scale) }
        guard let fields = builder.fields(of: coverages.compactMap { $0 }) else {
            return nil
        }
        var next = fields.makeIterator()
        return coverages.map { $0 == nil ? nil : next.next() }
    }

    /// A glyph drawn by its font, with the margin of its picture, at
    /// `scale` pixels to a texel of the atlas.
    private func coverage(of key: GlyphKey, scale: Int) -> GlyphCoverage? {
        guard let font = font(numbered: key.face),
              let box = Self.texelBox(of: CGGlyph(truncatingIfNeeded: key.glyph), font: font) else {
            return nil
        }
        let width = Int(box.width) * scale
        let height = Int(box.height) * scale
        var coverage = [UInt8](repeating: 0, count: width * height)
        let drawn = coverage.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress,
                                          width: width,
                                          height: height,
                                          bitsPerComponent: 8,
                                          bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
                return false
            }
            context.setAllowsAntialiasing(true)
            context.setShouldAntialias(true)
            context.setShouldSmoothFonts(false)
            context.setFillColor(gray: 1, alpha: 1)
            context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            var glyph = CGGlyph(truncatingIfNeeded: key.glyph)
            // The box's corner goes to the bitmap's.
            var origin = CGPoint(x: -box.minX, y: -box.minY)
            CTFontDrawGlyphs(font, &glyph, &origin, 1, context)
            return true
        }
        guard drawn else {
            return nil
        }
        return GlyphCoverage(width: width, height: height, pixels: coverage)
    }

    private func picture(of key: GlyphKey, glyph: CGGlyph, font: CTFont) -> GlyphPicture? {
        lock.lock()
        if let known = pictures[key] {
            lock.unlock()
            return known
        }
        lock.unlock()
        var picture: GlyphPicture?
        if let box = Self.texelBox(of: glyph, font: font) {
            let em = Float(Self.emTexels)
            picture = GlyphPicture(plane: SIMD4<Float>(Float(box.minX) / em,
                                                       Float(box.minY) / em,
                                                       Float(box.maxX) / em,
                                                       Float(box.maxY) / em),
                                   texels: SIMD2<Float>(Float(box.width), Float(box.height)))
        }
        lock.lock()
        pictures[key] = picture
        lock.unlock()
        return picture
    }

    /// The whole texels a glyph's picture covers, from the glyph's place
    /// on the baseline: its ink and the margin around it. Nil for a glyph
    /// with no ink, and for one a distance field cannot draw: a glyph of
    /// colour, or the box the system draws for a character it has no font
    /// for.
    private static func texelBox(of glyph: CGGlyph, font: CTFont) -> CGRect? {
        guard CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs) == false,
              (CTFontCopyPostScriptName(font) as String) != "LastResort" else {
            return nil
        }
        var glyph = glyph
        var ink = CGRect.zero
        CTFontGetBoundingRectsForGlyphs(font, .default, &glyph, &ink, 1)
        guard ink.width > 0, ink.height > 0,
              ink.width < emTexels * 8, ink.height < emTexels * 8 else {
            return nil
        }
        let left = (ink.minX - margin).rounded(.down)
        let bottom = (ink.minY - margin).rounded(.down)
        let right = (ink.maxX + margin).rounded(.up)
        let top = (ink.maxY + margin).rounded(.up)
        return CGRect(x: left, y: bottom, width: right - left, height: top - bottom)
    }

    // MARK: - Faces

    private func baseFont(for weight: LabelFontWeight) -> CTFont {
        weight == .bold ? boldFont : thinFont
    }

    /// The number of the face a run was set in, registering the font on
    /// first sight.
    private func faceNumber(of font: CTFont, weight: LabelFontWeight, sample: UInt32) -> UInt32? {
        let name = FaceName(name: CTFontCopyPostScriptName(font) as String, weight: weight)
        lock.lock()
        defer { lock.unlock() }
        if let number = faceNumbers[name] {
            return number
        }
        let isBase = CFEqual(font, baseFont(for: weight))
        guard let number = GlyphFaceRegistry.shared.number(of: GlyphFace(name: name.name,
                                                                         weight: weight,
                                                                         sample: isBase ? 0 : sample)) else {
            return nil
        }
        faceNumbers[name] = number
        fonts[number] = font
        return number
    }

    /// The font of a face by its number: one this process has shaped
    /// with, or one a tile from disk names, found again by asking the
    /// system which face draws the character it was chosen for.
    private func font(numbered number: UInt32) -> CTFont? {
        lock.lock()
        if let font = fonts[number] {
            lock.unlock()
            return font
        }
        lock.unlock()
        guard let face = GlyphFaceRegistry.shared.face(numbered: number) else {
            return nil
        }
        let base = baseFont(for: face.weight)
        var found: CTFont?
        if (CTFontCopyPostScriptName(base) as String) == face.name {
            found = base
        } else if let sample = Unicode.Scalar(face.sample), face.sample != 0 {
            let string = String(Character(sample)) as CFString
            let fallback = CTFontCreateForString(base, string, CFRange(location: 0, length: CFStringGetLength(string)))
            if (CTFontCopyPostScriptName(fallback) as String) == face.name {
                found = fallback
            }
        }
        if found == nil, face.name.hasPrefix(".") == false {
            let named = CTFontCreateWithName(face.name as CFString, Self.emTexels, nil)
            if (CTFontCopyPostScriptName(named) as String) == face.name {
                found = named
            }
        }
        guard let found else {
            return nil
        }
        lock.lock()
        fonts[number] = found
        faceNumbers[FaceName(name: face.name, weight: face.weight)] = number
        lock.unlock()
        return found
    }

    private static func font(of run: CTRun) -> CTFont? {
        let attributes = CTRunGetAttributes(run) as NSDictionary
        guard let value = attributes[kCTFontAttributeName as String] else {
            return nil
        }
        // The attribute of a run Core Text made is always a font.
        return (value as! CTFont)
    }

    private static func fontWeight(of weight: LabelFontWeight) -> CGFloat {
        switch weight {
        case .bold:
            return 0.3   // Semibold.
        case .thin:
            return 0     // Regular.
        }
    }

    /// The system's face at the atlas's em, in a weight of the font
    /// weight trait's scale (0 regular, 0.3 semibold, 0.4 bold), drawn as
    /// for text of a label's size and not for a headline's.
    private static func makeSystemFont(weight: CGFloat) -> CTFont {
        let system = CTFontCreateUIFontForLanguage(.system, emTexels, nil)
            ?? CTFontCreateWithName("Helvetica Neue" as CFString, emTexels, nil)
        let traits: [CFString: Any] = [kCTFontWeightTrait: weight]
        let attributes: [CFString: Any] = [
            kCTFontTraitsAttribute: traits,
            kCTFontOpticalSizeAttribute: 17
        ]
        let descriptor = CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(system),
                                                                  attributes as CFDictionary)
        return CTFontCreateWithFontDescriptor(descriptor, emTexels, nil)
    }

    // MARK: - Units

    /// The unit of the line every UTF-16 offset of `string` belongs to
    /// (`ShapedGlyph.unit`): a character with its marks, or the whole run
    /// of characters of a script that joins its letters.
    private static func units(of string: String) -> (unitOfUTF16: [Int32], joins: Bool) {
        var unitOfUTF16: [Int32] = []
        unitOfUTF16.reserveCapacity(string.utf16.count)
        var unit: Int32 = -1
        var previousJoins = false
        var anyJoins = false
        for character in string {
            let joins = character.unicodeScalars.contains(where: TextScripts.joinsLetters)
            if (joins && previousJoins) == false {
                unit += 1
            }
            previousJoins = joins
            anyJoins = anyJoins || joins
            unitOfUTF16.append(contentsOf: repeatElement(unit, count: character.utf16.count))
        }
        return (unitOfUTF16, anyJoins)
    }

    private static func scalar(at utf16Index: Int, in utf16: [UInt16]) -> UInt32 {
        guard utf16Index >= 0, utf16Index < utf16.count else {
            return 0
        }
        let unit = utf16[utf16Index]
        if UTF16.isLeadSurrogate(unit), utf16Index + 1 < utf16.count, UTF16.isTrailSurrogate(utf16[utf16Index + 1]) {
            return 0x10000 + (UInt32(unit) - 0xD800) << 10 + (UInt32(utf16[utf16Index + 1]) - 0xDC00)
        }
        return UInt32(unit)
    }
}
