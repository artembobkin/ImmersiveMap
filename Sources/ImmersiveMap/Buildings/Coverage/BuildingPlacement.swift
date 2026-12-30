// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

/// One building tile a frame draws: the tile, the copy of the world it
/// stands in, and the quarters of it that draw.
struct BuildingPlacement {
    let buildingTile: BuildingTile
    /// The tile's own square, in its copy of the world.
    let placeIn: VisibleTile
    /// A bit per quarter (`TileQuarters`): a tile with finer ones in it
    /// leaves out their quarters (`PyramidCoverage.pieces`), and one standing
    /// in for finer ones still on their way the quarters of those that are
    /// in. Every bit for a tile drawn whole.
    var quarters: UInt8 = TileQuarters.all
}
