// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import simd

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
/// tiles of that zoom: all of the targets' ground in them (`squares`), or a
/// few largest on the screen, by a rule of the pyramid's own (`Near`,
/// `pieces`).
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
    /// The rule of the zooms deeper than the map's, a level of detail by the
    /// view: of each of them, up to the camera's, the pyramid shows the
    /// `count` tiles that are largest on the screen, and the rest of the
    /// ground in the zoom before, down to the map's own. A tile's size is
    /// its ground in view over the square of its distance from the eye, so
    /// the tiles go where the camera looks, and none to ground beside it or
    /// behind.
    struct Near: Equatable {
        static let standardCount = 4
        /// The counts the debug panel offers.
        static let counts = [0, 1, 2, 4, 6, 9]
        /// How much larger another tile must be to take the place of one the
        /// last frame showed: a small turn does not swap two alike.
        static let keepsBy = 1.25

        /// 0 for none: no tile deeper than the map's.
        var count: Int
        /// The ground in view, a convex polygon, and the point under the
        /// eye, 0 to 1 over the world, x east (past 0 and 1 in the world's
        /// other copies) and y south.
        var footprint: [SIMD2<Double>]
        var eye: SIMD2<Double>
        /// The eye over the ground, in the same units.
        var eyeHeight: Double
        /// The tiles the last frame showed.
        var shown: Set<VisibleTile> = []

        /// The tiles of `zooms` over the ground of `targets`, the finest
        /// first and the largest first in a zoom.
        func tiles(over targets: [VisibleTile], zooms: ClosedRange<Int>) -> [VisibleTile] {
            guard count > 0, footprint.count >= 3 else { return [] }
            var chosen: [VisibleTile] = []
            for zoom in zooms.reversed() {
                var sizes: [(tile: VisibleTile, size: Double)] = []
                for tile in targets.flatMap({ PyramidCoverage.descendants(of: $0, atZoom: zoom) }) {
                    // Ground a finer one shows is not this one's.
                    let finer = chosen.filter { $0.worldWrap == tile.worldWrap && $0.tile.findParentTile(atZoom: zoom) == tile.tile }
                    let size = finer.reduce(size(of: tile)) { $0 - self.size(of: $1) }
                    if size > 1e-9 {
                        sizes.append((tile, shown.contains(tile) ? size * Self.keepsBy : size))
                    }
                }
                sizes.sort { a, b in
                    a.size != b.size ? a.size > b.size : (a.tile.y, a.tile.x) < (b.tile.y, b.tile.x)
                }
                chosen += sizes.prefix(count).map(\.tile)
            }
            return chosen
        }

        private func size(of tile: VisibleTile) -> Double {
            let side = exp2(-Double(tile.z))
            let corner = SIMD2(Double(tile.x) * side + Double(tile.worldWrap), Double(tile.y) * side)
            // From the tile's corner, for the precision of the small areas.
            var ground = footprint.map { $0 - corner }
            for axis in 0..<2 {
                ground = Self.cut(ground, axis: axis, at: 0, keepsAbove: true)
                ground = Self.cut(ground, axis: axis, at: side, keepsAbove: false)
            }
            var (area, sum) = (0.0, SIMD2<Double>.zero)
            for (index, point) in ground.enumerated() {
                let next = ground[(index + 1) % ground.count]
                let cross = point.x * next.y - next.x * point.y
                area += cross / 2
                sum += (point + next) * cross / 6
            }
            guard abs(area) > side * side * 1e-6 else { return 0 }
            let away = corner + sum / area - eye
            return abs(area) / max(simd_length_squared(away) + eyeHeight * eyeHeight, side * side * 1e-6)
        }

        private static func cut(_ polygon: [SIMD2<Double>], axis: Int, at value: Double, keepsAbove: Bool) -> [SIMD2<Double>] {
            var kept: [SIMD2<Double>] = []
            for (index, point) in polygon.enumerated() {
                let last = polygon[(index + polygon.count - 1) % polygon.count]
                let isIn = keepsAbove ? point[axis] >= value : point[axis] <= value
                let wasIn = keepsAbove ? last[axis] >= value : last[axis] <= value
                if isIn != wasIn {
                    kept.append(last + (point - last) * ((value - last[axis]) / (point[axis] - last[axis])))
                }
                if isIn { kept.append(point) }
            }
            return kept
        }
    }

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
    /// `near` says which of it the zooms deeper than the map's show.
    static func pieces(targets: [VisibleTile],
                       baseZoom: Int,
                       cameraZoom: Double,
                       zooms: ClosedRange<Int>,
                       near: Near) -> [Piece] {
        let tiles = tiles(targets: targets, baseZoom: baseZoom, cameraZoom: cameraZoom, zooms: zooms, near: near)
        return pieces(squares: disjoint(tiles), of: tiles)
    }

    /// The pieces next to `pieces`, in tiles of the zoom of the tile each
    /// is next to (`ring`), and none deeper than the map's: those are for
    /// what is large on the screen (`Near`), not beside the view.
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
    /// the map's are. Without `near` the finest targets are all in tiles of
    /// the camera's zoom.
    private static func tiles(targets: [VisibleTile],
                              baseZoom: Int,
                              cameraZoom: Double,
                              zooms: ClosedRange<Int>,
                              near: Near? = nil) -> [VisibleTile] {
        let deepest = min(Int(max(cameraZoom, 0)), zooms.upperBound)
        let isStretched = { (target: VisibleTile) in target.z == baseZoom && target.z < deepest && target.z >= zooms.lowerBound }
        let nearTiles = near.map { near in
            baseZoom < deepest ? near.tiles(over: targets.filter(isStretched), zooms: (baseZoom + 1)...deepest) : []
        }
        return (nearTiles ?? []) + targets.flatMap { target -> [VisibleTile] in
            guard target.z >= zooms.lowerBound else { return [] }
            if nearTiles == nil, isStretched(target) {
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
