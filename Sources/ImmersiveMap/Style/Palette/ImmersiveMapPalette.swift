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

/// One colour of a palette, with the look it wears on the globe.
public struct ImmersiveMapPaletteColor: Equatable, Sendable {
    /// The colour on the plane, RGBA in 0...1.
    public var color: SIMD4<Float>
    /// The colour on the globe, nil for `color`'s: the day's ocean under a
    /// night palette, so the planet keeps its daylight while the plane is
    /// dark. It holds through the globe's view, the unroll into the plane
    /// included, and is handed over to `color` with the globe's air at the
    /// end of the unroll (`PresentationSettings.airHandoverStart` to
    /// `airHandoverEnd`). The alpha stays `color`'s.
    public var globeColor: SIMD3<Float>?
    /// The share of the alpha the colour keeps on the globe, in `0...1`:
    /// one, as in the engine's style files, is the same colour on both surfaces, and less is
    /// a veil the globe's view lays over what is drawn in it, so the
    /// ground stays the picture of a continent and the roads a net over
    /// it. Handed over to the plane's whole alpha with `globeColor`.
    public var globeAlpha: Float
    /// The camera zoom the colour keeps its globe look up to, on the plane
    /// as well as on the globe: `globeColor` and `globeAlpha` below it,
    /// `color` from it, switched at once with no blend, so the change lands
    /// where the style wants it rather than with the globe's air. Nil, as in
    /// the engine's style files, hands the look over with the air and draws the plane in
    /// `color`.
    public var globeLookUntilZoom: Float?

    public init(_ color: SIMD4<Float>,
                globeColor: SIMD3<Float>? = nil,
                globeAlpha: Float = 1,
                globeLookUntilZoom: Float? = nil) {
        self.color = color
        self.globeColor = globeColor
        self.globeAlpha = globeAlpha
        self.globeLookUntilZoom = globeLookUntilZoom
    }

    /// Whether the colour is opaque on the plane. The prepared tiles draw
    /// an opaque colour in the passes that write no blend, so a palette
    /// changed across it prepares the tiles again.
    var isOpaque: Bool {
        color.w >= 1
    }

    /// Whether the colour keeps less than its whole alpha on the globe.
    /// The sphere draws the strokes of such a colour in the two phases
    /// that blend a stroke once, so it is part of the prepared tiles too.
    var isGlobeVeiled: Bool {
        globeAlpha < 1
    }

    /// The colour a frame draws: on the surface the air has handed over
    /// to by `handover` (0 the globe's look, 1 the plane's, always 1 on the
    /// plane), at the camera zoom a look switched by the zoom
    /// (`globeLookUntilZoom`) reads.
    func resolved(handover: Float, cameraZoom: Float) -> SIMD4<Float> {
        let globeRGB = globeColor ?? SIMD3<Float>(color.x, color.y, color.z)
        let planeRGB = SIMD3<Float>(color.x, color.y, color.z)
        if let untilZoom = globeLookUntilZoom, untilZoom > 0 {
            return cameraZoom < untilZoom
                ? SIMD4<Float>(globeRGB, color.w * globeAlpha)
                : color
        }
        let rgb = globeRGB + (planeRGB - globeRGB) * handover
        let alphaShare = globeAlpha + (1 - globeAlpha) * handover
        return SIMD4<Float>(rgb, color.w * alphaShare)
    }
}

/// The colours a style draws in, each one place a feature's style names
/// (`ImmersiveMapColorID`). The style hands it over whole
/// (`ImmersiveMapVectorTileStyle.palette`), and the frame reads it on the
/// CPU into one buffer every tile draws by, so a change of colours is a
/// change of the palette alone: the map recolours in the next frame, with
/// no tile prepared again. A change that makes a colour opaque or not, or
/// veils it on the globe or not, or adds or removes a colour, prepares the
/// tiles again, since the tiles are drawn in other passes by it.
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
    /// colours there are, and which are opaque and which veiled on the
    /// globe. The colours themselves are not part of it.
    var layoutFingerprint: UInt32 {
        var hash: UInt64 = 1_469_598_103_934_665_603
        func mix(_ value: UInt64) {
            hash ^= value
            hash &*= 1_099_511_628_211
        }
        mix(UInt64(colors.count))
        for color in colors {
            mix((color.isOpaque ? 1 : 0) | (color.isGlobeVeiled ? 2 : 0))
        }
        let folded = UInt32(truncatingIfNeeded: hash) ^ UInt32(truncatingIfNeeded: hash >> 32)
        return folded == 0 ? 1 : folded
    }
}
