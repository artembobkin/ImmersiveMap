// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import MetalKit


/// Immutable after init: created by the factory in a background task and,
/// once published to the cache, read only by the renderer. The one thing
/// that comes later is its text: the label vertices are placed in the
/// atlas once their glyphs are drawn (`TileGlyphs`), and no frame reads
/// them before that (`isTextReady`).
final class MetalTile: Hashable, @unchecked Sendable {
    static func == (lhs: MetalTile, rhs: MetalTile) -> Bool {
        return lhs.tile.x == rhs.tile.x && lhs.tile.z == rhs.tile.z && lhs.tile.y == rhs.tile.y
    }
    
    func hash(into hasher: inout Hasher) {
        hasher.combine(tile.x)
        hasher.combine(tile.y)
        hasher.combine(tile.z)
    }
    
    let tile            : Tile
    let tileBuffers     : TileBuffers
    /// The tile's label glyphs in the atlas, held until the tile goes.
    /// Nil for a tile made with no atlas.
    let glyphs          : TileGlyphs?
    /// The buildings the tile stands and their models, nil for none.
    let buildings       : BuildingTile?
    /// The app's own tile the buildings are of (`MapTileBuildings.Made`).
    let localBuildingsTag: String?

    /// Whether the tile's label vertices name their places in the atlas:
    /// a frame offers the tile's labels only then.
    var isTextReady: Bool {
        glyphs?.isReady ?? true
    }

    init(
        tile: Tile,
        tileBuffers: TileBuffers,
        glyphs: TileGlyphs? = nil,
        buildings: MapTileBuildings.Made = .none
    ) {
        self.tile = tile
        self.tileBuffers = tileBuffers
        self.glyphs = glyphs
        self.buildings = buildings.buildings
        self.localBuildingsTag = buildings.localTag
    }
}
