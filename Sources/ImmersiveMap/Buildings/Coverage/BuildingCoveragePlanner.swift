// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

/// The flat map's building coverage: which tiles' buildings a frame draws,
/// and over which of their ground.
///
/// The buildings stand on the ground of their own tile. A map tile carries
/// both, so where the frame draws a tile's ground it draws its buildings,
/// and where a tile of another zoom stands in for one still on its way
/// (`TilePlacementPlanner`), its buildings stand in with it. Nothing is
/// planned for the buildings that the ground has not decided.
///
/// The ground may be placed with a coarse tile partly under finer ones,
/// where the stencil keeps the finer. Buildings have no such order, so a
/// tile draws the cells of it (`BuildingTileCells`) that its ground is seen
/// in (`PlacementGroundSquare`). A tile is cut at its edges, and a coarse one
/// at its cells' edges, as the finer ones are at theirs, so each building
/// draws once and tiles of two zooms meet without a seam.
///
/// One addition: the closer buildings, tiles of `BuildingTile.closerZoom`
/// where the view falls (`CloserBuildingTiles`), each in place of the map
/// tile's buildings on its ground (`placements(_:with:)`).
enum BuildingCoveragePlanner {
    /// The coarsest tile zoom whose buildings rise for a camera that raises
    /// them from `minimumZoom` on (`ExtrusionSettings.buildingsMinimumZoom`):
    /// the zoom of the map tiles that camera looks at. The far ground of a
    /// tilted view is in coarser tiles, and its buildings lie flat.
    static func coarsestRaisedZoom(minimumZoom: Double) -> Int {
        let deepest = BuildingTile.closerZoom - 1
        guard minimumZoom.isFinite else { return deepest }
        return min(max(Int(minimumZoom.rounded(.down)), BuildingTile.coarsestZoom), deepest)
    }

    /// The buildings of the frame's ground, each tile once in its copy of
    /// the world, in the order of `ground`. No two draw the same ground.
    /// Ground of a tile that is finer than its finest cell stays bare.
    static func placements(onGround ground: [PlaceTile]) -> [BuildingPlacement] {
        let ground = ground.filter { $0.isHorizonBackdrop == false }
        var cells: [VisibleTile: UInt64] = [:]
        for square in PlacementGroundSquare.squares(of: ground) where square.source.tile.z >= BuildingTile.coarsestZoom {
            cells[VisibleTile(tile: square.source.tile, worldWrap: square.source.worldWrap), default: 0]
                |= BuildingTileCells.mask(of: square.square.tile, in: square.source.tile)
        }
        return ground.compactMap { placement in
            let place = VisibleTile(tile: placement.metalTile.tile, worldWrap: placement.placeIn.worldWrap)
            // A tile placed in several squares is drawn once, by the first.
            guard let mask = cells.removeValue(forKey: place), let buildings = placement.metalTile.buildings else { return nil }
            return Self.placement(of: buildings, in: place, cells: mask)
        }
    }

    /// The buildings of the tiles beside the view, by the pieces of ground
    /// they stand on (`PyramidCoverage.neighbours`), of the ones `resident`.
    static func placements(beside pieces: [PyramidCoverage.Piece], resident: [Tile: MetalTile]) -> [BuildingPlacement] {
        var cells: [VisibleTile: UInt64] = [:]
        for piece in pieces {
            cells[piece.tile, default: 0] |= piece.cells
        }
        return pieces.compactMap { piece in
            guard let mask = cells.removeValue(forKey: piece.tile),
                  let buildings = resident[piece.tile.tile]?.buildings else { return nil }
            return placement(of: buildings, in: piece.tile, cells: mask)
        }
    }

    private static func placement(of buildings: BuildingTile, in place: VisibleTile, cells: UInt64) -> BuildingPlacement? {
        let cells = BuildingTileCells.whole(cells, depth: BuildingTileCells.depth(tileZoom: place.z))
        return cells == 0 ? nil : BuildingPlacement(buildingTile: buildings, placeIn: place, cells: cells)
    }

    /// `placements` with the ground of each of the `closer` tiles given to
    /// it, in every place it stands: the tile there draws the cells left to
    /// it. One too coarse to leave out the ground of a closer tile keeps it.
    static func placements(_ placements: [BuildingPlacement], with closer: [BuildingTile]) -> [BuildingPlacement] {
        placements.flatMap { placement -> [BuildingPlacement] in
            let tile = placement.placeIn.tile
            let depth = BuildingTileCells.depth(tileZoom: tile.z)
            var left = placement
            var finer: [BuildingPlacement] = []
            for building in closer where building.tile.z > tile.z && building.tile.z - tile.z <= depth {
                let mask = BuildingTileCells.mask(of: building.tile, in: tile)
                guard mask != 0, left.cells & mask == mask else { continue }
                left.cells &= ~mask
                finer.append(BuildingPlacement(buildingTile: building,
                                               placeIn: VisibleTile(tile: building.tile, worldWrap: placement.placeIn.worldWrap)))
            }
            return left.cells == 0 ? finer : [left] + finer
        }
    }
}
