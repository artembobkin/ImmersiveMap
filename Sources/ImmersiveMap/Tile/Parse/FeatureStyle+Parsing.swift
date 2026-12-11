// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import simd

/// What the parser bakes of a style into a tile's style table: the colour
/// of one stroke or fill, as its place in the palette with what the
/// tile's passes are chosen by (`TilePolygonStyle`), and its line
/// parameters, keyed by the style's key. A fill is baked as a stroke of the
/// fill's colour on the standard fill ribbon width.
struct BakedStyle {
    let pass: LinePass
    /// The style table's entry: the colour's place and flags.
    let tableEntry: TilePolygonStyle

    /// The ribbon width every fill is baked with: the edge threshold it
    /// yields is what the fill shaders have always read.
    static let fillRibbonWidth: Double = 100

    init(pass: LinePass, palette: ImmersiveMapPalette) {
        self.pass = pass
        self.tableEntry = TilePolygonStyle(color: pass.color, palette: palette)
    }

    init(fill: FillStyle, palette: ImmersiveMapPalette) {
        self.init(pass: LinePass(key: fill.key,
                                 color: fill.color,
                                 zoomFade: fill.zoomFade,
                                 lineGeometry: LineGeometryStyle(lineWidth: Self.fillRibbonWidth)),
                  palette: palette)
    }

    init(extrusion: ExtrusionStyle, palette: ImmersiveMapPalette) {
        self.init(pass: LinePass(key: extrusion.key,
                                 color: extrusion.color,
                                 lineGeometry: LineGeometryStyle(lineWidth: Self.fillRibbonWidth)),
                  palette: palette)
    }
    /// The pair the tile shaders read for the style's zoom fade.
    var zoomFade: SIMD2<Float> { pass.zoomFade.shaderPair }
}
