// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import ModelTileFormat

// The model tile's format is a module of its own (`ModelTileFormat`), which
// knows nothing of the engine. Here its values become the engine's: the
// tile a decoded model tile is of.

extension ModelTileContents {
    /// The map tile the models' origins lie in.
    var tile: Tile {
        Tile(x: x, y: y, z: zoom)
    }
}

extension CompactModelTile {
    /// The map tile the models' origins lie in.
    var tile: Tile {
        Tile(x: x, y: y, z: zoom)
    }
}
