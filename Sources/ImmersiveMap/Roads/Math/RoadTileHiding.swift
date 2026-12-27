// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

/// Where the map's own flat roads are left out: inside the square of every
/// road tile the frame draws as a mesh that holds every road of its square
/// (`RoadTile.everyRoadZoom`), and of a tile sent in pieces inside the cells
/// its pieces cover (`coveredSquares`). A coarser road tile holds the
/// bridges alone and leaves no flat road out. The flat roads are drawn by the map's
/// tiles, whose zooms are not the road tiles', so a map tile is told which
/// of its sixteen cells, four by four, to draw no road in (Tile.metal,
/// `kTileRoadsHidden`).
///
/// A map tile inside a drawn road tile draws no road at all. One that road
/// tiles one or two zooms finer lie in leaves out their cells. A road tile
/// three zooms finer or more is smaller than a cell: the flat roads stay
/// under it.
///
/// The answer is worked out from the frame's drawn road tiles alone and
/// kept nowhere: the flat roads are gone in the frame a road tile is first
/// drawn and back in the frame it is not.
enum RoadTileHiding {
    /// Every cell: the tile draws no road.
    static let allCells: UInt32 = 0xffff

    /// The squares a drawn road tile holds every road of: the tile itself
    /// where its pieces cover every cell of it, and otherwise its covered
    /// cells, each a square of the deepest zoom (`RoadTilePieces`). A tile
    /// of the bridges alone covers none.
    static func coveredSquares(of tile: Tile, cells: UInt16) -> [Tile] {
        let every = RoadTilePieces.everyCell(zoom: tile.z)
        guard every != 0, cells & every != 0 else { return [] }
        if cells & every == every {
            return [tile]
        }
        let deeper = min(max(RoadTile.zooms.upperBound - tile.z, 0), 2)
        let side = 1 << deeper
        var squares: [Tile] = []
        for y in 0 ..< side {
            for x in 0 ..< side where cells & (1 << UInt16(y * side + x)) != 0 {
                squares.append(Tile(x: tile.x * side + x, y: tile.y * side + y, z: tile.z + deeper))
            }
        }
        return squares
    }

    /// The cells of the map tile `source`, drawn in the copy `worldWrap` of
    /// the world, that the road tiles of `drawn` with every road cover: the
    /// cell `x` from the west and `y` from the north is the bit `y * 4 + x`.
    static func hiddenCells(of source: Tile, worldWrap: Int8, drawn: [VisibleTile]) -> UInt32 {
        var cells: UInt32 = 0
        for road in drawn where road.worldWrap == worldWrap && road.tile.z >= RoadTile.everyRoadZoom {
            let tile = road.tile
            if tile.z <= source.z {
                if source.findParentTile(atZoom: tile.z) == tile {
                    return allCells
                }
                continue
            }
            let finer = tile.z - source.z
            guard finer <= 2, tile.findParentTile(atZoom: source.z) == source else { continue }
            // The road tile's square in cells of the map tile.
            let side = 4 >> finer
            let x = (tile.x - (source.x << finer)) * side
            let y = (tile.y - (source.y << finer)) * side
            for dy in 0 ..< side {
                for dx in 0 ..< side {
                    cells |= 1 << UInt32((y + dy) * 4 + x + dx)
                }
            }
        }
        return cells
    }
}
