// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

/// Where the pictures of a growing atlas go: a square of texels laid out
/// in shelves, each shelf a row of cells of one height. Arithmetic alone,
/// with no texture, so the packing is tested on its own.
///
/// A cell is the picture and a texel of gutter, rounded up to the
/// granule, so the pictures fall into few sizes and a cell given back is
/// taken again by the next picture of its size. The square doubles its
/// side when asked (`grow`): the shelves keep their places and gain the
/// new width, so nothing already placed moves.
package struct GlyphAtlasAllocator {
    /// A cell: its top left corner and its size, in texels.
    package struct Cell: Equatable, Sendable {
        package var x: Int
        package var y: Int
        package var width: Int
        package var height: Int
    }

    private struct Shelf {
        var y: Int
        var height: Int
        var nextX: Int
    }

    /// What every cell's size is a multiple of, and the band at the top
    /// that is never given out: the atlas keeps it empty for a glyph it
    /// cannot show (`GlyphAtlasEmptyTexel`).
    package static let granule = 4

    package private(set) var side: Int
    package let maximumSide: Int
    private var shelves: [Shelf] = []
    private var nextY = GlyphAtlasAllocator.granule
    private var freeCells: [SIMD2<Int32>: [SIMD2<Int32>]] = [:]

    package init(side: Int, maximumSide: Int) {
        self.side = max(side, Self.granule * 4)
        self.maximumSide = max(maximumSide, self.side)
    }

    /// A cell for a picture of `width` by `height` texels, nil when the
    /// square has no room for it at its side.
    package mutating func allocate(width: Int, height: Int) -> Cell? {
        guard width > 0, height > 0 else {
            return nil
        }
        let cellWidth = Self.rounded(width + 1)
        let cellHeight = Self.rounded(height + 1)
        let size = SIMD2<Int32>(Int32(cellWidth), Int32(cellHeight))
        if let origin = freeCells[size]?.popLast() {
            return Cell(x: Int(origin.x), y: Int(origin.y), width: cellWidth, height: cellHeight)
        }
        for index in shelves.indices where shelves[index].height == cellHeight
            && shelves[index].nextX + cellWidth <= side {
            let cell = Cell(x: shelves[index].nextX, y: shelves[index].y, width: cellWidth, height: cellHeight)
            shelves[index].nextX += cellWidth
            return cell
        }
        guard cellWidth <= side, nextY + cellHeight <= side else {
            return nil
        }
        shelves.append(Shelf(y: nextY, height: cellHeight, nextX: cellWidth))
        nextY += cellHeight
        return Cell(x: 0, y: nextY - cellHeight, width: cellWidth, height: cellHeight)
    }

    /// Takes a cell back, for the next picture of its size.
    package mutating func release(_ cell: Cell) {
        freeCells[SIMD2<Int32>(Int32(cell.width), Int32(cell.height)), default: []]
            .append(SIMD2<Int32>(Int32(cell.x), Int32(cell.y)))
    }

    /// Doubles the side. False at the largest side.
    package mutating func grow() -> Bool {
        guard side * 2 <= maximumSide else {
            return false
        }
        side *= 2
        return true
    }

    private static func rounded(_ value: Int) -> Int {
        (value + granule - 1) / granule * granule
    }
}
