// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

/// The flat map's building coverage: which building tiles a frame wants and
/// which it draws.
///
/// The buildings follow the view, not the ground that happens to be loaded:
/// the tiles wanted are the ones of the pyramid's rings (`PyramidCoverage`),
/// each of its own ground's zoom, one to a tile of the map. A coarse one
/// with finer ones in it draws the quarters they leave it. So the map's tiles and the buildings arrive
/// each in its own time.
///
/// Where a wanted tile is not in yet, what stood on its ground stays: the
/// finer tiles under it where the last frame showed them (the camera pulls
/// back), else the coarser tile over it, in the quarters whose own tile is
/// not there, else whatever finer ones there are. A camera that comes in by
/// two zooms at once has a tile two zooms coarser on the ground: its quarter
/// stays until every wanted tile in it is in, and gives way to them at once,
/// since nothing finer than a quarter of a tile can be cut out of it.
/// Nothing is loaded for a stand-in. A building tile is cut at its edges,
/// and a coarse one at its quarters' edges, as its children are, so each
/// building draws once and tiles of two zooms meet without a seam.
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
        func draw(_ tile: BuildingTile, in square: VisibleTile, quarters: UInt8) {
            if placements[square] == nil {
                order.append(square)
                placements[square] = BuildingPlacement(buildingTile: tile, placeIn: square, quarters: 0)
            }
            placements[square]?.quarters |= quarters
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

        /// Draws the quarter of the tile over `square` that `square` is,
        /// if that tile is on the GPU.
        func drawParent(of square: VisibleTile) -> Bool {
            guard square.z > BuildingTile.coarsestZoom,
                  let parent = square.tile.findParentTile(atZoom: square.z - 1),
                  let tile = held(parent) else {
                return false
            }
            let quarter = (square.y & 1) * 2 + (square.x & 1)
            draw(tile, in: VisibleTile(tile: parent, worldWrap: square.worldWrap), quarters: 1 << quarter)
            return true
        }

        let answers = wanted.map { (square: $0.square, tile: $0.tile, quarters: $0.quarters, state: state($0.tile.tile)) }
        // The wanted squares by each square over them, for a stand-in two
        // zooms coarser than some of them: it draws for all or for none.
        var siblings: [VisibleTile: [Int]] = [:]
        for index in answers.indices {
            let square = answers[index].square
            for zoom in stride(from: square.z - 1, to: BuildingTile.coarsestZoom, by: -1) {
                guard let parent = square.tile.findParentTile(atZoom: zoom) else { continue }
                siblings[VisibleTile(tile: parent, worldWrap: square.worldWrap), default: []].append(index)
            }
        }
        var isHeldBack = [Bool](repeating: false, count: answers.count)
        for (parent, members) in siblings {
            let isWaiting = members.contains { if case .absent = answers[$0].state { return true } else { return false } }
            guard isWaiting, held(parent.tile) == nil,
                  members.contains(where: { shown.contains(answers[$0].square) || shown.contains(answers[$0].tile) }) == false else {
                continue
            }
            if drawParent(of: parent) {
                members.forEach { isHeldBack[$0] = true }
            }
        }

        for (index, answer) in answers.enumerated() where isHeldBack[index] == false {
            let square = answer.square
            switch answer.state {
            case .ready(let tile):
                draw(tile, in: answer.tile, quarters: answer.quarters)
            case .empty:
                continue
            case .absent:
                // Under a quarter of a tile the quarter's own child stands
                // in first. The tile over the whole is not cut so fine: it
                // stands in for all of it or for none (`siblings`).
                let isQuarter = square != answer.tile
                let own = isQuarter ? held(square.tile).map { [($0, square)] } : nil
                let under = own ?? finer(under: square)
                if isQuarter == false, under.contains(where: { shown.contains($0.1) }) == false, drawParent(of: square) {
                    continue
                }
                for (tile, child) in under {
                    draw(tile, in: child, quarters: TileQuarters.all)
                }
            }
        }
        return order.compactMap { placements[$0] }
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
    /// placement with the quarters of it that share ground with one of the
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
        // Every square over one of the ground's.
        var overGround = Set<VisibleTile>()
        for square in squares {
            for parent in squaresOver(square) {
                overGround.insert(parent)
            }
        }

        return placements.compactMap { placement in
            let square = placement.placeIn
            // A tile that is a square of the ground, or lies under one, is
            // on it whole.
            if ground.contains(square) || squaresOver(square).contains(where: ground.contains) {
                return placement
            }
            // A coarser tile is on it by the quarters that are squares of
            // the ground or have some under them.
            var quarters: UInt8 = 0
            for quarter in 0..<TileQuarters.count where placement.quarters & (1 << quarter) != 0 {
                let child = VisibleTile(tile: TileQuarters.child(of: square.tile, quarter: quarter),
                                        worldWrap: square.worldWrap)
                if ground.contains(child) || overGround.contains(child) {
                    quarters |= 1 << quarter
                }
            }
            guard quarters != 0 else { return nil }
            var onGround = placement
            onGround.quarters = quarters
            return onGround
        }
    }

    /// The squares of the buildings' zooms over `square`, the nearest first.
    private static func squaresOver(_ square: VisibleTile) -> [VisibleTile] {
        stride(from: square.z - 1, through: BuildingTile.coarsestZoom, by: -1).compactMap { zoom in
            square.tile.findParentTile(atZoom: zoom).map { VisibleTile(tile: $0, worldWrap: square.worldWrap) }
        }
    }
}
