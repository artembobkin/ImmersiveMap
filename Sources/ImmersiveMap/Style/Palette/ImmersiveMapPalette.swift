// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import simd

/// A colour of a style's palette, as a feature's style names it
/// (`FillStyle.color`, `LinePass.color`, `ExtrusionStyle.color`): a place
/// in the palette, never the colour itself. The prepared tiles keep the
/// place, and the frame reads the colour from the palette, so a palette
/// changed on an open map recolours it in the next frame without a tile
/// prepared again.
///
/// An identity comes from the palette it names (`ImmersiveMapPalette.add`)
/// or is one of the engine's own (`transparent`).
public struct ImmersiveMapColorID: Hashable, Sendable {
    /// The place in the frame's palette: the engine's own colours first
    /// (`ImmersiveMapPalette.engineColorCount`), then the style's.
    let index: UInt16

    init(index: UInt16) {
        self.index = index
    }

    /// Nothing at all: alpha zero, on every surface.
    public static let transparent = ImmersiveMapColorID(index: 0)
    /// The frame the engine draws around every tile when the settings ask
    /// for the debug borders.
    static let debugBorder = ImmersiveMapColorID(index: 1)
}

/// One colour of a palette: a curve of the camera zoom, the same at every
/// zoom for a curve of one stop. The zoom is all it follows: whether the map
/// is a globe or a plane at a zoom is nothing it knows.
public struct ImmersiveMapPaletteColor: Equatable, Sendable {
    /// The colour by the camera zoom, RGBA in 0...1.
    public var color: ImmersiveMapRGBACurve
    /// A second colour the first is moved toward, nil for none: for a
    /// colour a style works out of two that each have stops of their own.
    public var blend: Blend?

    /// What a colour is moved toward, and how far.
    public struct Blend: Equatable, Sendable {
        public var toward: ImmersiveMapRGBACurve
        /// 0 the colour itself, 1 `toward`.
        public var amount: Float

        public init(toward: ImmersiveMapRGBACurve, amount: Float) {
            self.toward = toward
            self.amount = amount
        }
    }

    public init(_ color: ImmersiveMapRGBACurve, blend: Blend? = nil) {
        self.color = color
        self.blend = blend
    }

    /// The same colour at every zoom. A literal colour is read as a curve's
    /// (`init(_:blend:)`).
    @_disfavoredOverload
    public init(_ color: SIMD4<Float>) {
        self.init(ImmersiveMapRGBACurve(color))
    }

    /// Whether the colour is opaque at every zoom. The prepared tiles draw
    /// an opaque colour in the passes that write no blend, and the sphere
    /// draws the strokes of any other in the two phases that blend a stroke
    /// once, so a palette changed across it prepares the tiles again.
    var isOpaque: Bool {
        func isOpaque(_ curve: ImmersiveMapRGBACurve) -> Bool {
            curve.stops.allSatisfy { $0.value.w >= 1 }
        }
        return isOpaque(color) && (blend.map { isOpaque($0.toward) } ?? true)
    }

    /// The colour a frame draws at a camera zoom.
    func resolved(atZoom zoom: Double) -> SIMD4<Float> {
        let own = color.value(atZoom: zoom)
        guard let blend else { return own }
        return own + (blend.toward.value(atZoom: zoom) - own) * blend.amount
    }
}

/// The colours a style draws in, each one place a feature's style names
/// (`ImmersiveMapColorID`). The style hands it over whole
/// (`ImmersiveMapVectorTileStyle.palette`), and the frame reads it on the
/// CPU into one buffer every tile draws by, so a change of colours is a
/// change of the palette alone: the map recolours in the next frame, with
/// no tile prepared again. A change that makes a colour opaque or not, or
/// adds or removes a colour, prepares the tiles again, since the tiles are
/// drawn in other passes by it.
///
/// ```swift
/// var palette = ImmersiveMapPalette()
/// let water = palette.add(ImmersiveMapPaletteColor([0.6, 0.78, 0.95, 1]))
/// // makeStyle: .polygon(key: 30, color: water)
/// ```
public struct ImmersiveMapPalette: Equatable, Sendable {
    /// The style's colours, in the order their identities name them.
    public private(set) var colors: [ImmersiveMapPaletteColor]

    /// The engine's own colours, ahead of the style's in the frame's
    /// palette: `ImmersiveMapColorID.transparent` and the debug border.
    static let engineColors: [ImmersiveMapPaletteColor] = [
        ImmersiveMapPaletteColor(SIMD4<Float>(0, 0, 0, 0)),
        ImmersiveMapPaletteColor(SIMD4<Float>(1, 0, 0, 1))
    ]

    static var engineColorCount: Int {
        engineColors.count
    }

    public init() {
        self.colors = []
    }

    public init(_ colors: [ImmersiveMapPaletteColor]) {
        self.colors = colors
    }

    /// Adds a colour and returns the identity a feature's style names it by.
    @discardableResult
    public mutating func add(_ color: ImmersiveMapPaletteColor) -> ImmersiveMapColorID {
        colors.append(color)
        return Self.id(ofStyleColorAt: colors.count - 1)
    }

    /// The identity of the style's colour at `index` of `colors`.
    public static func id(ofStyleColorAt index: Int) -> ImmersiveMapColorID {
        ImmersiveMapColorID(index: UInt16(clamping: engineColorCount + index))
    }

    /// The colour an identity names: the style's own, or the engine's.
    /// An identity this palette does not hold reads as transparent.
    public subscript(id: ImmersiveMapColorID) -> ImmersiveMapPaletteColor {
        get {
            let index = Int(id.index)
            if index < Self.engineColorCount {
                return Self.engineColors[index]
            }
            let styleIndex = index - Self.engineColorCount
            return styleIndex < colors.count ? colors[styleIndex] : Self.engineColors[0]
        }
        set {
            let styleIndex = Int(id.index) - Self.engineColorCount
            guard styleIndex >= 0, styleIndex < colors.count else { return }
            colors[styleIndex] = newValue
        }
    }

    /// Every colour of the frame's palette, the engine's first, in the
    /// order the identities name them.
    var frameColors: [ImmersiveMapPaletteColor] {
        Self.engineColors + colors
    }

    /// What of the palette the prepared tiles are drawn by: how many
    /// colours there are, and which are opaque. The colours themselves are
    /// not part of it.
    var layoutFingerprint: UInt32 {
        var hash: UInt64 = 1_469_598_103_934_665_603
        func mix(_ value: UInt64) {
            hash ^= value
            hash &*= 1_099_511_628_211
        }
        mix(UInt64(colors.count))
        for color in colors {
            mix(color.isOpaque ? 1 : 0)
        }
        let folded = UInt32(truncatingIfNeeded: hash) ^ UInt32(truncatingIfNeeded: hash >> 32)
        return folded == 0 ? 1 : folded
    }
}
