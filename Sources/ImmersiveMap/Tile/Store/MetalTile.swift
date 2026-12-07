// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import MetalKit


/// Immutable after init: created by the factory in a background task and,
/// once published to the cache, read only by the renderer.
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
    /// The tile's hold of its label glyphs in the atlas, given back when
    /// the tile goes.
    let glyphLease      : GlyphLease?

    init(
        tile: Tile,
        tileBuffers: TileBuffers,
        glyphLease: GlyphLease? = nil
    ) {
        self.tile = tile
        self.tileBuffers = tileBuffers
        self.glyphLease = glyphLease
    }
}
