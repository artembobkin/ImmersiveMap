// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import simd

/// The cells of a building tile: the squares of the tiles up to three zooms
/// finer, by which a tile with finer ones in it draws the ground they leave
/// it, buildings and models alike, and no tile of a zoom between them is
/// asked for (`PyramidCoverage.pieces`).
///
/// What a tile draws is a mask of the finest cells, eight by eight, a bit
/// each, whatever the tile's zoom. Its buildings are cut into cells of its
/// own `depth`, which may be coarser: such a cell draws when every bit of it
/// is set, and ground it has only part of stays bare.
///
/// A cell is numbered along the Z-order curve from the north-west, x east
/// and y south: the order of the quarters (`TileQuarters`) at every depth,
/// so the cells of a quarter follow one another, and its bits do.
enum BuildingTileCells {
    /// The zooms between a tile and its finest cells.
    static let deepest = 3
    /// Every cell, the mask a whole tile draws with.
    static let all = UInt64.max

    /// How many zooms finer than the tile the cells its buildings are cut
    /// into are. The far tiles, which may have a near one three zooms finer
    /// in them (`FlatRingRules`), are cut eight by eight, the nearer ones
    /// four by four, and none finer than the deepest zoom: a cut adds
    /// triangles to every building it crosses. A tile of the deepest zoom
    /// has nothing finer in it and is kept whole.
    static func depth(tileZoom: Int) -> Int {
        let depth = tileZoom <= BuildingTile.deepestLayeredZoom ? deepest : 2
        return max(0, min(depth, BuildingTile.deepestZoom - tileZoom))
    }

    static func count(depth: Int) -> Int { 1 << (2 * depth) }

    /// The bits of the cell `index` of `depth`.
    static func mask(of index: Int, depth: Int) -> UInt64 {
        let bits = count(depth: deepest - depth)
        return bits == 64 ? all : ((1 << UInt64(bits)) - 1) << UInt64(index * bits)
    }

    /// The bits of `square` in `tile`: every one when it is the tile or lies
    /// over it, none when it is elsewhere or finer than the finest cell.
    static func mask(of square: Tile, in tile: Tile) -> UInt64 {
        let depth = square.z - tile.z
        guard depth > 0 else {
            return tile.findParentTile(atZoom: square.z) == square || tile == square ? all : 0
        }
        guard depth <= deepest, square.x >> depth == tile.x, square.y >> depth == tile.y else { return 0 }
        let last = (1 << depth) - 1
        return mask(of: index(column: square.x & last, row: square.y & last), depth: depth)
    }

    /// The cell in `column` from the west and `row` from the north.
    static func index(column: Int, row: Int) -> Int {
        (0..<deepest).reduce(0) { index, bit in
            index | ((column >> bit) & 1) << (2 * bit) | ((row >> bit) & 1) << (2 * bit + 1)
        }
    }

    /// The finest cell at `place` in the tile, x east and y south, 0 to 1.
    /// A place outside the tile is in the cell nearest to it.
    static func cell(at place: SIMD2<Double>) -> Int {
        let side = Double(1 << deepest)
        let cell = simd_clamp((place * side).rounded(.down), SIMD2(repeating: 0), SIMD2(repeating: side - 1))
        return index(column: Int(cell.x), row: Int(cell.y))
    }

    /// The square of the cell `index` of `depth` in tile space.
    static func square(of index: Int, depth: Int) -> ParsePolygon.ClipSquare {
        let side = TileCoordinateSpace.tileExtent / Float(1 << depth)
        var cell = SIMD2<Float>.zero
        for bit in 0..<depth {
            cell += SIMD2<Float>(Float((index >> (2 * bit)) & 1), Float((index >> (2 * bit + 1)) & 1)) * Float(1 << bit)
        }
        return ParsePolygon.ClipSquare(minimum: cell * side, maximum: (cell + 1) * side)
    }

    /// The cells of `depth` that the box from `minimum` to `maximum` of tile
    /// space reaches, in their order: the only ones a footprint in it has a
    /// piece in.
    static func cells(depth: Int, minimum: SIMD2<Float>, maximum: SIMD2<Float>) -> [Int] {
        let side = 1 << depth
        let scale = Float(side) / TileCoordinateSpace.tileExtent
        func place(_ value: Float) -> Int { Int(min(max((value * scale).rounded(.down), 0), Float(side - 1))) }
        var cells: [Int] = []
        for row in place(minimum.y)...place(maximum.y) {
            for column in place(minimum.x)...place(maximum.x) {
                cells.append(index(column: column, row: row))
            }
        }
        return cells.sorted()
    }

    /// Of `mask`, what a tile cut to `depth` can draw: the cells of that
    /// depth with every bit set.
    static func whole(_ mask: UInt64, depth: Int) -> UInt64 {
        guard mask != all else { return all }
        return (0..<count(depth: depth)).reduce(0) { kept, index in
            let cell = Self.mask(of: index, depth: depth)
            return mask & cell == cell ? kept | cell : kept
        }
    }

    /// The cells of `depth` with any bit of `mask`.
    static func covering(_ mask: UInt64, depth: Int) -> UInt64 {
        guard mask != all else { return all }
        return (0..<count(depth: depth)).reduce(0) { kept, index in
            let cell = Self.mask(of: index, depth: depth)
            return mask & cell != 0 ? kept | cell : kept
        }
    }

    /// The quarters with any bit of `mask`: what a pass's camera and the
    /// shadow map's hole leave tiles out by, a coarser cut than the cells'
    /// and so fewer draws.
    static func quarters(of mask: UInt64) -> UInt8 {
        (0..<TileQuarters.count).reduce(0) { mask & Self.mask(of: $1, depth: 1) != 0 ? $0 | 1 << $1 : $0 }
    }

    /// The bits of the quarters in `quarters`.
    static func mask(ofQuarters quarters: UInt8) -> UInt64 {
        (0..<TileQuarters.count).reduce(0) { quarters & (1 << $1) != 0 ? $0 | Self.mask(of: $1, depth: 1) : $0 }
    }

    /// The runs of `starts` (where each cell's indices start, the last one
    /// their count) that `mask` draws, cells one after another joined into
    /// one run. Empty `starts` is a tile kept whole: `whole` is drawn when
    /// the mask holds every cell, and nothing otherwise.
    static func runs(starts: [Int], whole: Range<Int>, mask: UInt64) -> [Range<Int>] {
        guard mask != all else { return [whole] }
        guard starts.count > 1 else { return [] }
        let bits = 64 / (starts.count - 1)
        let first = bits == 64 ? all : (UInt64(1) << UInt64(bits)) - 1
        var runs: [Range<Int>] = []
        for index in 0..<(starts.count - 1) {
            let cell = first << UInt64(index * bits)
            let run = starts[index]..<starts[index + 1]
            guard mask & cell == cell, run.isEmpty == false else { continue }
            if let last = runs.last, last.upperBound == run.lowerBound {
                runs[runs.count - 1] = last.lowerBound..<run.upperBound
            } else {
                runs.append(run)
            }
        }
        return runs
    }
}
