// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// Which of the map's tiles show the buildings and the models on each piece
/// of a frame's ground, and which tiles stand next to the ones in view.
///
/// The map may place a far ring's coarse tile partly under a nearer ring's
/// finer ones, and its stencil keeps the finer. Buildings and models have
/// no such order, so here each piece of ground is in one tile. A tile of
/// the map with a finer one in it stays the tile of its ground, and draws
/// the cells of its models that hold nothing finer (`pieces`,
/// `BuildingTileCells`).
enum PyramidCoverage {
    /// A square of the ground and the tile that shows it: the square's own
    /// tile, or one over it, which shows the square by its cells.
    struct Piece: Hashable {
        let square: VisibleTile
        let tile: VisibleTile

        /// The cells of the tile the piece is.
        var cells: UInt64 { BuildingTileCells.mask(of: square.tile, in: tile.tile) }
    }

    /// The ground of the frame's targets and the tiles of the map
    /// that show it: the tile of each target, whole, or by its cells where
    /// finer ones lie in it. No two pieces share ground. Ground next to a
    /// finer tile that is less than a cell of the coarse one stays bare.
    static func pieces(targets: [VisibleTile]) -> [Piece] {
        pieces(squares: disjoint(targets), of: targets)
    }

    /// The pieces next to `pieces`, in tiles of the zoom of the tile each
    /// is next to (`ring`).
    static func neighbours(of pieces: [Piece],
                           visibleContent: VisibleContentState,
                           zooms: ClosedRange<Int>) -> [Piece] {
        let center = visibleContent.center
        return neighbours(of: pieces,
                          baseZoom: visibleContent.tileZoomLevel,
                          center: (Int(center.tileX), Int(center.tileY)),
                          reach: visibleContent.flatRingBands.last { $0.zoom >= zooms.lowerBound }?.distance)
    }

    /// The same inside the rings that show tiles (`reach` tiles of
    /// `baseZoom` round `center`, nil for no bound), so nothing stands past
    /// them.
    static func neighbours(of pieces: [Piece],
                           baseZoom: Int,
                           center: (x: Int, y: Int),
                           reach: Int?) -> [Piece] {
        let squares = pieces.map(\.square)
        let ring = ring(around: pieces.map(\.tile), off: squares, baseZoom: baseZoom, center: center, reach: reach)
        let taken = Set(squares)
        return Self.pieces(squares: disjoint(squares + ring).filter { taken.contains($0) == false }, of: ring)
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
