// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Mvt
import simd

/// Everything a style is told about one feature before it says how the
/// feature draws: the feature as the tile carries it, the facts the schema
/// reading made of it, and the style's own identity.
public struct ImmersiveMapFeatureStyleContext {
    /// The style's identity, the namespace its label identities are minted
    /// in.
    public let styleID: String
    public let layerName: String
    public let tileZoom: Int
    public let tileX: Int
    public let tileY: Int
    public let geometry: ImmersiveMapFeatureGeometry
    public let properties: ImmersiveMapFeatureProperties
    /// What the feature is, as the schema reading says (`ImmersiveMapTileSchema`):
    /// a road in a tunnel, a building of some height. A style draws by
    /// these rather than by reading the tags again.
    public let facts: ImmersiveMapFeatureFacts

    init(styleID: String, data: DetFeatureStyleData) {
        self.styleID = styleID
        self.layerName = data.layerName
        self.tileZoom = data.tile.z
        self.tileX = data.tile.x
        self.tileY = data.tile.y
        switch data.geometryType {
        case .point: self.geometry = .point
        case .linestring: self.geometry = .line
        case .polygon: self.geometry = .polygon
        case .unknown: self.geometry = .unknown
        }
        self.properties = ImmersiveMapFeatureProperties(values: data.properties)
        self.facts = data.facts
    }
}

/// The bodies of water the parser can name on its own at the coarse zooms.
public enum WaterNameKind: Sendable {
    case ocean
    case sea
}

/// A map style: given a feature and what it is, how it draws. Every style
/// the engine draws with goes through this protocol, the built-in one
/// included.
///
/// The parser asks the style for every feature of every layer. What a
/// feature is (a building of some height, a road in a tunnel) is the
/// schema reading's answer (`ImmersiveMapTileSchema`),
/// handed to the style in the context's `facts`; the style answers only
/// with the look, a `FeatureStyle`: the colours, as places in its palette
/// (`palette`), widths, dashes, the passes a road draws in, the text style
/// and rank of a label. The factories on
/// `FeatureStyle` (`polygon`, `line`, `extrudedPolygon`, `pointLabel` and
/// the rest) cover the common drawing modes; the full value is there for a
/// style that needs every knob the built-in one has. The label text itself
/// is not the style's: the engine reads it in the map's language, from the
/// names the schema reading states (`ImmersiveMapLabelFacts`).
public protocol ImmersiveMapVectorTileStyle: Sendable {
    /// Folded into the prepared-tile cache identity: any change to the
    /// rules must change it, or the map keeps drawing from tiles prepared
    /// by the old style. The colours of `palette` are not part of it: the
    /// tiles name a colour by its place, and the engine folds in what of
    /// the palette the tiles depend on (`ImmersiveMapPalette`).
    var cacheFingerprint: UInt32 { get }
    /// The colours the style draws its fills, lines and buildings in, each
    /// one a feature's style names by its place (`ImmersiveMapColorID`).
    /// Read by the frame, so a palette changed on an open map recolours it
    /// at once, with no tile prepared again.
    var palette: ImmersiveMapPalette { get }
    /// The colours of what no tile paints: the map where no tile has
    /// arrived and the two polar caps.
    var baseColors: ImmersiveMapBaseColors { get }
    /// How the slopes are shaded where the ground relief stands. Drawn at
    /// frame time, not part of the cache fingerprint. `.none` shades
    /// nothing.
    var hillshade: ImmersiveMapHillshade { get }
    /// How the ground is darkened where the terrain hides the sky, where
    /// the ground relief stands. Drawn at frame time, not part of the
    /// cache fingerprint. `.none` darkens nothing.
    var terrainOcclusion: ImmersiveMapTerrainOcclusion { get }
    /// The colours of the trees on the woods and the parks. Drawn at frame
    /// time, not part of the cache fingerprint.
    var treePalette: ImmersiveMapTreePalette { get }
    /// The colours of one kind of tree. A style that does not state it draws
    /// every kind in `treePalette`.
    func treePalette(of kind: ImmersiveMapTreeKind) -> ImmersiveMapTreePalette
    /// How opaque the names and the POIs are by the zoom, over each
    /// label's own opacity. Drawn at frame time, not part of the cache
    /// fingerprint. `.solid` leaves every label as its own style has it.
    var labelOpacity: ImmersiveMapLabelOpacity { get }
    /// The style's identity: the namespace its label identities are minted
    /// in, so two styles never share a label across tiles. The engine's style files have
    /// one shared namespace for styles that state none.
    var styleID: String { get }
    /// Whether a label keeps one identity across tiles by its feature id, so
    /// a feature that straddles a tile edge is one label with one fade.
    /// False identifies labels by tile, layer, text and anchor.
    var labelsUseFeatureIdentity: Bool { get }

    func makeStyle(for feature: ImmersiveMapFeatureStyleContext) -> FeatureStyle

    /// The full-tile quad the parser puts under every feature of a tile,
    /// which is what paints the land where the schema ships no land
    /// polygon. Asked per tile, since the colour may follow the zoom. The
    /// default is transparent, so the tile background colour shows.
    func backgroundStyle(tileZoom: Int) -> FeatureStyle

    /// The style of a water name the parser adds itself at zooms 0 to 2,
    /// for a schema whose tiles carry the ocean and sea names unreliably.
    /// Nil, as in the engine's style files, adds none.
    func waterNameStyle(_ kind: WaterNameKind, tileZoom: Int) -> FeatureStyle?
}

public extension ImmersiveMapVectorTileStyle {
    var styleID: String {
        AnyImmersiveMapMapStyle.genericStyleID
    }

    var labelsUseFeatureIdentity: Bool {
        true
    }

    /// Transparent, under a key below the range a style normally uses.
    func backgroundStyle(tileZoom: Int) -> FeatureStyle {
        .fill(FillStyle(key: 1, color: .transparent))
    }

    func waterNameStyle(_ kind: WaterNameKind, tileZoom: Int) -> FeatureStyle? {
        nil
    }
}

/// One colour for everything: the placeholder a source starts with before
/// it has a style. What no tile paints and the trees are that colour too,
/// the slopes are not shaded and the labels are as opaque as their own
/// styles have them.
public struct BasicVectorTileStyle: ImmersiveMapVectorTileStyle {
    public var cacheFingerprint: UInt32
    public var fallbackColor: SIMD4<Float>

    public init(cacheFingerprint: UInt32 = 1,
                fallbackColor: SIMD4<Float> = SIMD4<Float>(1.0, 0.0, 0.0, 1.0)) {
        self.cacheFingerprint = cacheFingerprint
        self.fallbackColor = fallbackColor
    }

    /// The fallback colour, the palette's one colour.
    public var palette: ImmersiveMapPalette {
        ImmersiveMapPalette([ImmersiveMapPaletteColor(fallbackColor)])
    }

    public var baseColors: ImmersiveMapBaseColors {
        let color = ImmersiveMapRGBACurve(fallbackColor)
        return ImmersiveMapBaseColors(map: color, northCap: color, southCap: color)
    }

    public var hillshade: ImmersiveMapHillshade { .none }

    public var terrainOcclusion: ImmersiveMapTerrainOcclusion { .none }

    public var treePalette: ImmersiveMapTreePalette {
        let color = ImmersiveMapRGBCurve(SIMD3<Float>(fallbackColor.x, fallbackColor.y, fallbackColor.z))
        return ImmersiveMapTreePalette(crownColor: color, crownShadeColor: color, trunkColor: color)
    }

    public var labelOpacity: ImmersiveMapLabelOpacity { .solid }

    public func makeStyle(for feature: ImmersiveMapFeatureStyleContext) -> FeatureStyle {
        .polygon(key: 2, color: ImmersiveMapPalette.id(ofStyleColorAt: 0))
    }
}

extension ImmersiveMapVectorTileStyle {
    public func treePalette(of kind: ImmersiveMapTreeKind) -> ImmersiveMapTreePalette { treePalette }
}
