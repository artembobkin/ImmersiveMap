// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import simd

/// The colours of the trees that stand on the woods and the parks
/// (`TreeFillStyle`, `ImmersiveMapSettings.TreeSettings`). The tree model
/// carries no colour of its own, only which part a point belongs to and
/// how deep in the crown it lies, and the frame colours it from here: the
/// crown runs from `crownShadeColor` at its underside to `crownColor` at
/// its top, the trunk is `trunkColor`, each tree a shade lighter or darker
/// than the next. Drawn at frame time, never baked into the prepared
/// tiles, so a change needs no re-parse. RGB in 0...1.
public struct ImmersiveMapTreePalette: Equatable, Sendable {
    /// The crown's top, in the light.
    public var crownColor: ImmersiveMapRGBCurve
    /// The crown's underside, in its own shade.
    public var crownShadeColor: ImmersiveMapRGBCurve
    public var trunkColor: ImmersiveMapRGBCurve

    public init(crownColor: ImmersiveMapRGBCurve,
                crownShadeColor: ImmersiveMapRGBCurve,
                trunkColor: ImmersiveMapRGBCurve) {
        self.crownColor = crownColor
        self.crownShadeColor = crownShadeColor
        self.trunkColor = trunkColor
    }
}
