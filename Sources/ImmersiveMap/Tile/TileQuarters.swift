// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import simd

/// The four quarters of a tile: the squares of its four children, one zoom
/// finer. A tile coarser than its tileset's deepest zoom keeps what stands
/// on it quarter by quarter: a building tile its buildings
/// (`BuildingTile.quarterIndexStarts`, `ParsePolygon.ClipSquare`), a map
/// tile its trees (`TileBuffers.treeQuarterStarts`). Each piece is cut at
/// the quarter's edges as a child cuts its own at its tile's, so the frame
/// draws a quarter where its child is not there to draw it
/// (`BuildingCoveragePlanner`, `TreeCoveragePlanner`). A quarter is numbered by where it
/// lies in tile space, x east and y south: 0 the north-west, 1 the
/// north-east, 2 the south-west, 3 the south-east, the order a quarter's
/// pieces are laid out in.
enum TileQuarters {
    static let count = 4
    /// Every quarter, the mask a whole tile draws with.
    static let all: UInt8 = 0b1111

    /// The quarter a point in tile space (y south, raw MVT) lies in. A
    /// point on a quarter's edge goes east and south.
    static func quarter(ofTilePoint point: SIMD2<Float>) -> Int {
        let half = TileCoordinateSpace.tileExtent / 2
        return (point.y >= half ? 2 : 0) + (point.x >= half ? 1 : 0)
    }

    /// The quarter a point in render space (y north) lies in.
    static func quarter(ofRenderPoint point: SIMD2<Float>) -> Int {
        quarter(ofTilePoint: TileCoordinateSpace.renderPoint(point))
    }

    /// The square of `quarter` in tile space.
    static func square(of quarter: Int) -> ParsePolygon.ClipSquare {
        let half = TileCoordinateSpace.tileExtent / 2
        let corner = SIMD2<Float>(Float(quarter & 1), Float(quarter >> 1)) * half
        return ParsePolygon.ClipSquare(minimum: corner, maximum: corner + SIMD2<Float>(repeating: half))
    }

    /// The child of `tile` whose square is `quarter`.
    static func child(of tile: Tile, quarter: Int) -> Tile {
        Tile(x: tile.x * 2 + (quarter & 1), y: tile.y * 2 + (quarter >> 1), z: tile.z + 1)
    }

    /// The quarters of `mask` a camera may see, the frame's or a light's.
    /// The tile is the square from `origin` of side `size` in the frame's
    /// world, y up, what stands on it between `heights`, with `margin` on
    /// the ground around each square for what hangs over its edges. A tile
    /// kept whole (`byQuarters` false) draws all its quarters or none. A
    /// port of the core's `visible_quarters_within`.
    static func visible(of mask: UInt8,
                        byQuarters: Bool,
                        projectionView: matrix_float4x4,
                        origin: SIMD2<Float>,
                        size: Float,
                        heights: ClosedRange<Float>,
                        margin: Float = 0) -> UInt8 {
        func inView(_ corner: SIMD2<Float>, _ side: Float) -> Bool {
            boxMayShow(projectionView: projectionView,
                       corner: corner - SIMD2<Float>(repeating: margin),
                       side: side + 2 * margin,
                       heights: heights)
        }
        guard byQuarters else {
            return inView(origin, size) ? mask : 0
        }
        let half = size / 2
        var visible: UInt8 = 0
        for quarter in 0..<count where mask & (1 << quarter) != 0 {
            // A quarter's low bit is its column from the west, its high
            // bit its row from the north, and the world's y runs north.
            let corner = origin + SIMD2<Float>(Float(quarter & 1) * half, quarter >> 1 == 0 ? half : 0)
            if inView(corner, half) {
                visible |= 1 << quarter
            }
        }
        return visible & all
    }

    /// The quarters of `mask` not wholly inside a hole of the shadow map's
    /// far window, of a tile placed as in `visible`. A tile kept whole is
    /// tested whole.
    static func outside(_ hole: ShadowCasterHole,
                        of mask: UInt8,
                        byQuarters: Bool,
                        origin: SIMD2<Float>,
                        size: Float) -> UInt8 {
        guard byQuarters else {
            return hole.holds(minimum: origin, maximum: origin + size) ? 0 : mask
        }
        let half = size / 2
        var outside: UInt8 = 0
        for quarter in 0..<count where mask & (1 << quarter) != 0 {
            let corner = origin + SIMD2<Float>(Float(quarter & 1) * half, quarter >> 1 == 0 ? half : 0)
            if hole.holds(minimum: corner, maximum: corner + half) == false {
                outside |= 1 << quarter
            }
        }
        return outside & all
    }

    /// Whether a box may show: false only when its eight corners lie past
    /// one side of the clip volume, or all behind the eye. The depth is not
    /// tested: a caster nearer than a light's window still casts into it.
    private static func boxMayShow(projectionView m: matrix_float4x4,
                                   corner: SIMD2<Float>,
                                   side: Float,
                                   heights: ClosedRange<Float>) -> Bool {
        boxMayShow(projectionView: m,
                   minimum: SIMD3<Float>(corner.x, corner.y, heights.lowerBound),
                   maximum: SIMD3<Float>(corner.x + side, corner.y + side, heights.upperBound))
    }

    /// The same of any box of the frame's world, from `minimum` to
    /// `maximum`.
    static func boxMayShow(projectionView m: matrix_float4x4,
                           minimum: SIMD3<Float>,
                           maximum: SIMD3<Float>) -> Bool {
        var (left, right, below, above, behind) = (0, 0, 0, 0, 0)
        for index in 0..<8 {
            let point = SIMD4<Float>(index & 1 == 0 ? minimum.x : maximum.x,
                                     (index >> 1) & 1 == 0 ? minimum.y : maximum.y,
                                     index >> 2 == 0 ? minimum.z : maximum.z,
                                     1)
            let clip = m * point
            left += clip.x < -clip.w ? 1 : 0
            right += clip.x > clip.w ? 1 : 0
            below += clip.y < -clip.w ? 1 : 0
            above += clip.y > clip.w ? 1 : 0
            behind += clip.w <= 0 ? 1 : 0
        }
        return left < 8 && right < 8 && below < 8 && above < 8 && behind < 8
    }

    /// The runs of `starts` (a tile's five quarter starts, the last one its
    /// count) that `mask` draws, consecutive quarters joined into one run.
    /// Empty `starts` is a tile kept whole: `whole` is drawn when the mask
    /// holds every quarter, and nothing otherwise.
    static func runs(starts: [Int], whole: Range<Int>, mask: UInt8) -> [Range<Int>] {
        guard starts.count == count + 1 else {
            return mask == all ? [whole] : []
        }
        var runs: [Range<Int>] = []
        for quarter in 0..<count where mask & (1 << quarter) != 0 {
            let run = starts[quarter]..<starts[quarter + 1]
            guard run.isEmpty == false else { continue }
            if let last = runs.last, last.upperBound == run.lowerBound {
                runs[runs.count - 1] = last.lowerBound..<run.upperBound
            } else {
                runs.append(run)
            }
        }
        return runs
    }
}
