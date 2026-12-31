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
/// One addition: the closer buildings, four tiles of
/// `BuildingTile.closerZoom` in place of the buildings of the map tile the
/// camera looks at (`placements(_:filling:with:)`).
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

    /// The map tile the closer buildings fill: the one at `lookAt`, the tile
    /// the camera looks at, from the camera zoom they are of. Nil on ground
    /// of another zoom than the one before theirs.
    static func tileToFill(cameraZoom: Double, baseZoom: Int, lookAt: (x: Int, y: Int)) -> Tile? {
        guard cameraZoom >= Double(BuildingTile.closerZoom), baseZoom == BuildingTile.closerZoom - 1 else { return nil }
        return Tile(x: lookAt.x, y: lookAt.y, z: baseZoom)
    }

    /// `placements` with the buildings of `tile` given to the `closer` tiles
    /// in it, in every place they stand.
    static func placements(_ placements: [BuildingPlacement], filling tile: Tile, with closer: [BuildingTile]) -> [BuildingPlacement] {
        placements.flatMap { placement in
            guard placement.placeIn.tile == tile else { return [placement] }
            return closer.map {
                BuildingPlacement(buildingTile: $0, placeIn: VisibleTile(tile: $0.tile, worldWrap: placement.placeIn.worldWrap))
            }
        }
    }
}
