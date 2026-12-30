// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

/// The flat map's building coverage: which building tiles a frame wants and
/// which it draws.
///
/// The buildings follow the view, not the ground that happens to be loaded:
/// the tiles wanted are the ones of the pyramid's rings (`PyramidCoverage`),
/// each of its own ground's zoom, one to a tile of the map. A coarse one
/// with finer ones in it draws the cells they leave it. So the map's tiles and the buildings arrive
/// each in its own time.
///
/// Where a wanted tile is not in yet, what stood on its ground stays: the
/// finer tiles under it where the last frame showed them (the camera pulls
/// back), else the nearest coarser tile over it, in the cells whose own tile
/// is not there, else whatever finer ones there are. Ground no tile on the
/// GPU can show stays bare until its own is in.
/// Nothing is loaded for a stand-in. A building tile is cut at its edges,
/// and a coarse one at its cells' edges (`BuildingTileCells`), as the finer
/// ones are at theirs, so each building draws once and tiles of two zooms meet without a seam.
enum BuildingCoveragePlanner {
    /// What the store says of a tile.
    enum TileState {
        case ready(BuildingTile)
        /// The source has no buildings there: nothing stands in for it.
        case empty
        /// Not in: on its way, or failed and waiting for its retry.
        case absent
    }

    /// The coarsest tile zoom whose buildings rise for a camera that raises
    /// them from `minimumZoom` on (`ExtrusionSettings.buildingsMinimumZoom`):
    /// the zoom of the tiles that camera looks at. The far ground of a
    /// tilted view is in coarser tiles, and its buildings lie flat.
    static func coarsestRaisedZoom(minimumZoom: Double) -> Int {
        guard minimumZoom.isFinite else { return BuildingTile.deepestZoom }
        return min(max(Int(minimumZoom.rounded(.down)), BuildingTile.coarsestZoom), BuildingTile.deepestZoom)
    }

    /// The frame's draws. `wanted` are pieces of the ground of which no two
    /// share any (`PyramidCoverage.pieces`), of any zooms, each with the
    /// tile that shows it. `state` is the store's answer for a wanted tile,
    /// `held` a tile the frame did not ask for, if it is on the GPU, and
    /// `shown` the squares the last frame drew. `holdsFiner` says whether a
    /// tile finer than the given one, on its ground, is on the GPU
    /// (`tilesOver` of the held tiles): the search under a tile on its way
    /// goes only where there is something to find, since the tiles under a
    /// coarse one are thousands and the held ones a few.
    static func placements(wanted: [PyramidCoverage.Piece],
                           shown: Set<VisibleTile>,
                           state: (Tile) -> TileState,
                           held: (Tile) -> BuildingTile?,
                           holdsFiner: (Tile) -> Bool) -> [BuildingPlacement] {
        var order: [VisibleTile] = []
        var placements: [VisibleTile: BuildingPlacement] = [:]
        func draw(_ tile: BuildingTile, in square: VisibleTile, cells: UInt64) {
            if placements[square] == nil {
                order.append(square)
                placements[square] = BuildingPlacement(buildingTile: tile, placeIn: square, cells: 0)
            }
            placements[square]?.cells |= cells
        }

        /// The tiles on the GPU under a square, the nearest zoom first.
        func finer(under square: VisibleTile) -> [(BuildingTile, VisibleTile)] {
            var found: [(BuildingTile, VisibleTile)] = []
            func search(under square: VisibleTile) {
                guard square.z < BuildingTile.deepestZoom, holdsFiner(square.tile) else { return }
                for quarter in 0..<TileQuarters.count {
                    let child = VisibleTile(tile: TileQuarters.child(of: square.tile, quarter: quarter),
                                            worldWrap: square.worldWrap)
                    if let tile = held(child.tile) {
                        found.append((tile, child))
                    } else {
                        search(under: child)
                    }
                }
            }
            search(under: square)
            return found
        }

        /// Draws `square` by the nearest tile over it that is on the GPU,
        /// if there is one with cells so fine.
        func drawOver(_ square: VisibleTile) -> Bool {
            for zoom in stride(from: square.z - 1, through: max(BuildingTile.coarsestZoom, square.z - BuildingTileCells.deepest), by: -1) {
                guard let over = square.tile.findParentTile(atZoom: zoom), let tile = held(over) else { continue }
                draw(tile, in: VisibleTile(tile: over, worldWrap: square.worldWrap),
                     cells: BuildingTileCells.mask(of: square.tile, in: over))
                return true
            }
            return false
        }

        for piece in wanted {
            switch state(piece.tile.tile) {
            case .ready(let tile):
                draw(tile, in: piece.tile, cells: piece.cells)
            case .empty:
                continue
            case .absent:
                // Under a cell of a tile the finer tile of the cell's own
                // square stands in first.
                let own = piece.square != piece.tile ? held(piece.square.tile).map { [($0, piece.square)] } : nil
                let under = own ?? finer(under: piece.square)
                if under.contains(where: { shown.contains($0.1) }) == false, drawOver(piece.square) {
                    continue
                }
                for (tile, child) in under {
                    draw(tile, in: child, cells: BuildingTileCells.all)
                }
            }
        }
        return order.compactMap { square in
            guard var placement = placements[square] else { return nil }
            placement.cells = BuildingTileCells.whole(placement.cells, depth: BuildingTileCells.depth(tileZoom: square.z))
            return placement.cells == 0 ? nil : placement
        }
    }

    /// Every tile of the buildings' zooms that lies over one of `tiles` and
    /// is not it: the tiles with one of them on their ground.
    static func tilesOver(_ tiles: some Sequence<Tile>) -> Set<Tile> {
        var over = Set<Tile>()
        for tile in tiles {
            var zoom = tile.z - 1
            // A tile already there has the ones over it there too.
            while zoom >= BuildingTile.coarsestZoom, let parent = tile.findParentTile(atZoom: zoom),
                  over.insert(parent).inserted {
                zoom -= 1
            }
        }
        return over
    }

    /// Of `placements`, what stands on the ground of `squares`: each
    /// placement with the cells of it that share ground with one of the
    /// squares, and none of a placement that shares no ground with any.
    ///
    /// The frame places the tiles next to the view too, for the models they
    /// carry, which reach over a tile's edge and cast by a mesh of their
    /// own. The buildings of those tiles are not the frame's: the shadow
    /// windows are wider than the view, so every one of them would be drawn
    /// into each window. The buildings draw and cast over the ground in
    /// view alone, and `squares` are the squares of that ground
    /// (`PyramidCoverage.pieces`).
    static func placements(_ placements: [BuildingPlacement],
                           onGroundOf squares: [VisibleTile]) -> [BuildingPlacement] {
        let ground = Set(squares)
        return placements.compactMap { placement in
            let place = placement.placeIn
            // A tile that is a square of the ground, or lies under one, is
            // on it whole.
            if ground.contains(place) || squaresOver(place).contains(where: ground.contains) {
                return placement
            }
            // A coarser tile is on it by the cells with ground in them.
            var cells: UInt64 = 0
            for square in squares where square.worldWrap == place.worldWrap && square.z > place.z {
                // A square finer than the finest cell is in one of them.
                let zoom = min(square.z, place.z + BuildingTileCells.deepest)
                if let cell = square.tile.findParentTile(atZoom: zoom) {
                    cells |= BuildingTileCells.mask(of: cell, in: place.tile)
                }
            }
            var onGround = placement
            onGround.cells &= BuildingTileCells.covering(cells, depth: BuildingTileCells.depth(tileZoom: place.z))
            return onGround.cells == 0 ? nil : onGround
        }
    }

    /// The squares of the buildings' zooms over `square`, the nearest first.
    private static func squaresOver(_ square: VisibleTile) -> [VisibleTile] {
        stride(from: square.z - 1, through: BuildingTile.coarsestZoom, by: -1).compactMap { zoom in
            square.tile.findParentTile(atZoom: zoom).map { VisibleTile(tile: $0, worldWrap: square.worldWrap) }
        }
    }
}
