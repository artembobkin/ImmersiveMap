// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

/// The colours of what no tile paints, stated by the style like every other
/// colour of the map: the map's ground where no tile has arrived yet (the
/// flat map's clear colour, and the tint of its horizon fog), and the two
/// polar caps past the last Mercator tile row, the north continuing the
/// open ocean and the south the ice sheet. The built-in style takes all
/// three from its theme, so a recolour of the land, the water and the ice
/// carries to them by itself.
public struct ImmersiveMapBaseColors: Equatable, Sendable {
    public var map: ImmersiveMapRGBACurve
    public var northCap: ImmersiveMapRGBACurve
    public var southCap: ImmersiveMapRGBACurve

    public init(map: ImmersiveMapRGBACurve, northCap: ImmersiveMapRGBACurve, southCap: ImmersiveMapRGBACurve) {
        self.map = map
        self.northCap = northCap
        self.southCap = southCap
    }
}

/// The style's base colours as a frame draws them, each at the frame's
/// planning zoom.
struct FrameBaseColors: Equatable, Sendable {
    let map: SIMD4<Float>
    let northCap: SIMD4<Float>
    let southCap: SIMD4<Float>

    init(_ colors: ImmersiveMapBaseColors, atZoom zoom: Double) {
        map = colors.map.value(atZoom: zoom)
        northCap = colors.northCap.value(atZoom: zoom)
        southCap = colors.southCap.value(atZoom: zoom)
    }
}
