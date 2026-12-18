// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

/// A map style as an app configures it: the reading of the tile schema
/// (what every feature is), the vector tile style (how every feature
/// draws), and a fingerprint of the whole configuration that the disk
/// caches are keyed by.
public protocol ImmersiveMapMapStyle: Sendable {
    var configurationFingerprint: UInt64 { get }
    var schema: any ImmersiveMapTileSchema { get }
    var vectorTileStyle: any ImmersiveMapVectorTileStyle { get }
}

public struct AnyImmersiveMapMapStyle: Equatable, Sendable {
    /// The label identity namespace of a style that declares none of its
    /// own (`ImmersiveMapVectorTileStyle.styleID`).
    public static let genericStyleID = "vector"

    /// The style's fingerprint with what of its palette the prepared tiles
    /// depend on (`ImmersiveMapPalette`): two styles of one fingerprint
    /// draw from the same tiles, whatever their colours.
    public let configurationFingerprint: UInt64
    /// The colours the style draws in, which the frame reads: two styles of
    /// one fingerprint and another palette are the same map recoloured.
    public let palette: ImmersiveMapPalette
    /// What every frame reads of the style besides the palette: the base
    /// colours, the hillshade, the terrain's occlusion, the trees' colours
    /// and the labels' opacity (`MapStyleFrameLook`).
    let frameLook: MapStyleFrameLook

    /// What no tile paints (`ImmersiveMapVectorTileStyle.baseColors`),
    /// read by the frame like the palette.
    public var baseColors: ImmersiveMapBaseColors {
        frameLook.baseColors
    }

    package let schema: any ImmersiveMapTileSchema
    package let vectorTileStyle: any ImmersiveMapVectorTileStyle

    public init<S: ImmersiveMapMapStyle>(_ mapStyle: S) {
        let style = mapStyle.vectorTileStyle
        let palette = style.palette
        self.configurationFingerprint = mapStyle.configurationFingerprint
            ^ (UInt64(palette.layoutFingerprint) << 16)
        self.palette = palette
        self.frameLook = MapStyleFrameLook(style: style)
        self.schema = mapStyle.schema
        self.vectorTileStyle = style
    }

    public static func == (lhs: AnyImmersiveMapMapStyle, rhs: AnyImmersiveMapMapStyle) -> Bool {
        lhs.configurationFingerprint == rhs.configurationFingerprint
            && lhs.palette == rhs.palette
            && lhs.frameLook == rhs.frameLook
    }

    /// Whether the two draw from the same prepared tiles, so that one can
    /// replace the other on an open map by what the frame reads alone (the
    /// palette and the frame's look, `MapStyleFrameLook`).
    func preparesTilesAlike(_ other: AnyImmersiveMapMapStyle) -> Bool {
        configurationFingerprint == other.configurationFingerprint
    }

    /// Whether the two read a tile's features by the same schema. What is
    /// built of the schema with the renderer (the model tiles' reading of
    /// the buildings they replace) holds for both.
    func readsTilesAlike(_ other: AnyImmersiveMapMapStyle) -> Bool {
        schema.cacheFingerprint == other.schema.cacheFingerprint
    }
}

/// What every frame reads of a map style besides its palette, from the
/// settings' style (`FrameContextServices.settings`), so a style that
/// changes only these, or the palette, applies to an open map with no
/// tile prepared again and no renderer made anew.
struct MapStyleFrameLook: Equatable, Sendable {
    let baseColors: ImmersiveMapBaseColors
    let hillshade: ImmersiveMapHillshade
    let terrainOcclusion: ImmersiveMapTerrainOcclusion
    /// By the raw value of the kind (`ImmersiveMapTreeKind`).
    let treePalettes: [ImmersiveMapTreePalette]
    let labelOpacity: ImmersiveMapLabelOpacity

    init(style: any ImmersiveMapVectorTileStyle) {
        baseColors = style.baseColors
        hillshade = style.hillshade
        terrainOcclusion = style.terrainOcclusion
        treePalettes = ImmersiveMapTreeKind.allCases.map(style.treePalette(of:))
        labelOpacity = style.labelOpacity
    }
}

/// Draws any MVT source with a hand-written per-feature style, over the
/// reading of its schema. The default reading is the Protomaps basemap's,
/// which covers a source that spells its tags the same way; a source that
/// names things differently pairs the style with a reading of its own.
public struct VectorTileMapStyle: ImmersiveMapMapStyle {
    public let configurationFingerprint: UInt64
    public let schema: any ImmersiveMapTileSchema
    public let vectorTileStyle: any ImmersiveMapVectorTileStyle

    public init(style: any ImmersiveMapVectorTileStyle,
                schema: any ImmersiveMapTileSchema = ProtomapsBasemapSchema(),
                configurationFingerprint: UInt64? = nil) {
        self.schema = schema
        self.vectorTileStyle = style
        self.configurationFingerprint = configurationFingerprint
            ?? (UInt64(schema.cacheFingerprint) << 32 | UInt64(style.cacheFingerprint))
    }
}
