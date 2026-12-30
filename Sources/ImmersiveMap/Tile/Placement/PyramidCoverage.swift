// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// Which tiles of a pyramid of its own, the buildings' or the models', a
/// frame shows over the map's ground.
///
/// The pyramid follows the map's rings (`FlatRingRules`): the ground of a
/// target is shown by the pyramid's tiles of the target's own zoom at the
/// finest, so a far ring, coarser on the map, is coarser here too. A tile shows its own zoom's
/// data and no other's: ground in a zoom the pyramid does not have is bare.
/// One thing the pyramid has that the map may not: zooms deeper than the
/// map's tileset. The targets of the frame's finest zoom then stand for the
/// camera's zoom, which the map draws stretched, and the pyramid shows its
/// tiles of that zoom: all of the targets' ground in them (`squares`), or
/// that of the one target the camera looks at (`pieces`).
///
/// The map may place a far ring's coarse tile partly under a nearer ring's
/// finer ones, and its stencil keeps the finer. Buildings and models have no
/// such order, so here each piece of ground is in one tile. A coarse tile with a
/// finer one in it stays the tile of its ground, and draws the cells of its
/// that hold nothing finer (`pieces`): the buildings and the models are
/// kept by cells (`BuildingTileCells`) and draw so. A pyramid whose tiles are
/// not kept so (the roads') has the squares themselves for its tiles
/// (`squares`): there a coarse tile gives its ground to its children.
enum PyramidCoverage {
    /// A square of the ground and the tile that shows it: the square's own
    /// tile, or one over it, which shows the square by its cells.
    struct Piece: Hashable {
        let square: VisibleTile
        let tile: VisibleTile

        /// The cells of the tile the piece is.
        var cells: UInt64 { BuildingTileCells.mask(of: square.tile, in: tile.tile) }
    }

    /// The ground of the frame's targets and the tiles that show it, one
    /// tile of the pyramid to a tile of the map: the tile of each target,
    /// whole, or by its cells where finer ones lie in it. No two pieces
    /// share ground, and every tile is one of a target: no tile of a zoom
    /// between two is asked for. Ground next to a finer tile that is less
    /// than a cell of the coarse one stays bare.
    /// Where the camera is closer than the map's deepest tiles, the target
    /// at `lookAt`, the tile of `baseZoom` the camera looks at, is shown by
    /// the pyramid's tiles of the camera's zoom that fill it, all of them,
    /// and every other target stays in the map's zoom.
    static func pieces(targets: [VisibleTile],
                       baseZoom: Int,
                       cameraZoom: Double,
                       zooms: ClosedRange<Int>,
                       lookAt: (x: Int, y: Int)) -> [Piece] {
        let tiles = tiles(targets: targets, baseZoom: baseZoom, cameraZoom: cameraZoom, zooms: zooms) {
            $0.x == lookAt.x && $0.y == lookAt.y
        }
        return pieces(squares: disjoint(tiles), of: tiles)
    }

    /// The pieces next to `pieces`, in tiles of the zoom of the tile each
    /// is next to (`ring`), and none deeper than the map's: those are
    /// for the tile the camera looks at, not beside the view.
    static func neighbours(of pieces: [Piece],
                           visibleContent: VisibleContentState,
                           zooms: ClosedRange<Int>) -> [Piece] {
        let center = visibleContent.center
        return neighbours(of: pieces,
                          baseZoom: visibleContent.tileZoomLevel,
                          center: (Int(center.tileX), Int(center.tileY)),
                          reach: visibleContent.flatRingBands.last { $0.zoom >= zooms.lowerBound }?.distance)
    }

    static func neighbours(of pieces: [Piece],
                           baseZoom: Int,
                           center: (x: Int, y: Int),
                           reach: Int?) -> [Piece] {
        let tiles = pieces.map { piece in
            piece.tile.tile.findParentTile(atZoom: baseZoom).map { VisibleTile(tile: $0, worldWrap: piece.tile.worldWrap) } ?? piece.tile
        }
        let ring = ring(around: tiles, off: pieces.map(\.square),
                        baseZoom: baseZoom, center: center, reach: reach)
        let taken = Set(pieces.map(\.square))
        return Self.pieces(squares: disjoint(pieces.map(\.square) + ring).filter { taken.contains($0) == false }, of: ring)
    }

    /// Squares cut from `tiles` (`disjoint`), each with its tile: a square
    /// that is none of them is of the nearest tile over it, which was cut. One
    /// finer than that tile's cells is left out.
    private static func pieces(squares: [VisibleTile], of tiles: [VisibleTile]) -> [Piece] {
        let whole = Set(tiles)
        return squares.compactMap { square in
            guard whole.contains(square) == false else { return Piece(square: square, tile: square) }
            for depth in 1...BuildingTileCells.deepest where depth <= square.z {
                guard let over = square.tile.findParentTile(atZoom: square.z - depth) else { return nil }
                let tile = VisibleTile(tile: over, worldWrap: square.worldWrap)
                if whole.contains(tile) {
                    return depth <= BuildingTileCells.depth(tileZoom: tile.z) ? Piece(square: square, tile: tile) : nil
                }
            }
            return nil
        }
    }

    /// The tiles over the frame's targets, in the targets' order, each once
    /// and no two on the same ground. `baseZoom` is the zoom of the frame's
    /// finest targets (`VisibleContentState.tileZoomLevel`).
    static func squares(targets: [VisibleTile],
                        baseZoom: Int,
                        cameraZoom: Double,
                        zooms: ClosedRange<Int>) -> [VisibleTile] {
        disjoint(tiles(targets: targets, baseZoom: baseZoom, cameraZoom: cameraZoom, zooms: zooms))
    }

    /// The pyramid's tile of each target, coarse ones over finer ones as
    /// the map's are. The finest targets that `goesDeeper` names are in
    /// tiles of the camera's zoom.
    private static func tiles(targets: [VisibleTile],
                              baseZoom: Int,
                              cameraZoom: Double,
                              zooms: ClosedRange<Int>,
                              goesDeeper: (VisibleTile) -> Bool = { _ in true }) -> [VisibleTile] {
        let deepest = min(Int(max(cameraZoom, 0)), zooms.upperBound)
        return targets.flatMap { target -> [VisibleTile] in
            guard target.z >= zooms.lowerBound else { return [] }
            if target.z == baseZoom, target.z < deepest, goesDeeper(target) {
                return descendants(of: target, atZoom: deepest)
            }
            let zoom = min(target.z, zooms.upperBound)
            return target.tile.findParentTile(atZoom: zoom).map { [VisibleTile(tile: $0, worldWrap: target.worldWrap)] } ?? []
        }
    }

    /// The tiles a frame wants of a pyramid whose objects reach over their
    /// tiles' edges, a model and its shadow: the ones over the ground in
    /// view, in the coverage's own order (finest first, which is nearest
    /// first), and after them the ones next to those. `zooms` are the zooms
    /// the pyramid has tiles at.
    static func wantedTiles(visibleContent: VisibleContentState,
                            cameraZoom: Double,
                            zooms: ClosedRange<Int>) -> [VisibleTile] {
        let squares = squares(targets: visibleContent.visibleTiles,
                              baseZoom: visibleContent.tileZoomLevel,
                              cameraZoom: cameraZoom,
                              zooms: zooms)
        return squares + neighbours(of: squares, visibleContent: visibleContent, zooms: zooms)
    }

    /// The tiles next to `squares`, the frame's own (`neighbours(of:baseZoom:center:reach:)`).
    /// They end with the last ring that has tiles of the pyramid.
    static func neighbours(of squares: [VisibleTile],
                           visibleContent: VisibleContentState,
                           zooms: ClosedRange<Int>) -> [VisibleTile] {
        let center = visibleContent.center
        return neighbours(of: squares,
                          baseZoom: visibleContent.tileZoomLevel,
                          center: (Int(center.tileX), Int(center.tileY)),
                          reach: visibleContent.flatRingBands.last { $0.zoom >= zooms.lowerBound }?.distance)
    }

    /// The squares that a tile standing next to `squares` lies in, for what
    /// reaches over its tile's edge into the view: one ring round each, of
    /// its zoom, off the ground the squares have. They stay inside the rings
    /// the pyramid shows tiles in (`reach` tiles of `baseZoom` round
    /// `center`, nil for no bound), so nothing stands past them.
    static func neighbours(of squares: [VisibleTile],
                           baseZoom: Int,
                           center: (x: Int, y: Int),
                           reach: Int?) -> [VisibleTile] {
        let taken = Set(squares)
        let ring = ring(around: squares, off: squares, baseZoom: baseZoom, center: center, reach: reach)
        // A coarse neighbour may hold finer squares: its other children are
        // the neighbours there.
        return disjoint(squares + ring).filter { taken.contains($0) == false }
    }

    /// The squares next to `tiles`, each of its tile's zoom, off the ground
    /// of `squares`. One may hold some of them.
    private static func ring(around tiles: [VisibleTile],
                             off squares: [VisibleTile],
                             baseZoom: Int,
                             center: (x: Int, y: Int),
                             reach: Int?) -> [VisibleTile] {
        let taken = Set(squares)
        func isOnTakenGround(_ square: VisibleTile) -> Bool {
            (0...square.z).contains { zoom in
                square.tile.findParentTile(atZoom: zoom).map {
                    taken.contains(VisibleTile(tile: $0, worldWrap: square.worldWrap))
                } ?? false
            }
        }
        var ring: [VisibleTile] = []
        var seen = taken
        for square in tiles {
            for dy in -1...1 {
                for dx in -1...1 where dx != 0 || dy != 0 {
                    guard let neighbour = offset(square, dx: dx, dy: dy),
                          seen.insert(neighbour).inserted,
                          reach.map({ isWithin($0, of: center, baseZoom: baseZoom, square: neighbour) }) ?? true,
                          isOnTakenGround(neighbour) == false else {
                        continue
                    }
                    ring.append(neighbour)
                }
            }
        }
        return ring
    }

    /// The squares with every one that holds another given to its children,
    /// down to where no two share ground, each once, in their order.
    static func disjoint(_ squares: [VisibleTile]) -> [VisibleTile] {
        let holders = holders(of: squares)
        var seen = Set<VisibleTile>()
        var result: [VisibleTile] = []
        func add(_ square: VisibleTile) {
            guard holders.contains(square) else {
                if seen.insert(square).inserted {
                    result.append(square)
                }
                return
            }
            children(of: square).forEach(add)
        }
        squares.forEach(add)
        return result
    }

    /// Every tile that holds one of `squares` and is not it.
    private static func holders(of squares: [VisibleTile]) -> Set<VisibleTile> {
        var holders = Set<VisibleTile>()
        for square in Set(squares) {
            var zoom = square.z - 1
            while zoom >= 0, let parent = square.tile.findParentTile(atZoom: zoom),
                  holders.insert(VisibleTile(tile: parent, worldWrap: square.worldWrap)).inserted {
                zoom -= 1
            }
        }
        return holders
    }

    private static func children(of square: VisibleTile) -> [VisibleTile] {
        (0..<TileQuarters.count).map {
            VisibleTile(tile: TileQuarters.child(of: square.tile, quarter: $0), worldWrap: square.worldWrap)
        }
    }

    private static func descendants(of square: VisibleTile, atZoom zoom: Int) -> [VisibleTile] {
        square.z >= zoom ? [square] : children(of: square).flatMap { descendants(of: $0, atZoom: zoom) }
    }

    /// The square `dx` columns and `dy` rows away, nil past the world's top
    /// and bottom. The world wraps in x: past its edge the neighbour is the
    /// first column of the next copy.
    private static func offset(_ square: VisibleTile, dx: Int, dy: Int) -> VisibleTile? {
        let side = 1 << square.z
        let y = square.y + dy
        guard (0..<side).contains(y) else { return nil }
        let x = square.x + dx
        let copies = x < 0 ? -1 : x >= side ? 1 : 0
        guard let worldWrap = Int8(exactly: Int(square.worldWrap) + copies) else { return nil }
        return VisibleTile(x: x - copies * side, y: y, z: square.z, worldWrap: worldWrap)
    }

    /// Whether a square has ground within `reach` tiles of `baseZoom` of the
    /// tile `center`, which is in the world's own copy.
    private static func isWithin(_ reach: Int, of center: (x: Int, y: Int), baseZoom: Int, square: VisibleTile) -> Bool {
        func touches(_ value: Int, _ center: Int) -> Bool {
            let shift = baseZoom - square.z
            let first = shift >= 0 ? value << shift : value >> -shift
            let last = shift >= 0 ? ((value + 1) << shift) - 1 : first
            return first <= center + reach && last >= center - reach
        }
        return touches(square.x + Int(square.worldWrap) * (1 << square.z), center.x) && touches(square.y, center.y)
    }
}
