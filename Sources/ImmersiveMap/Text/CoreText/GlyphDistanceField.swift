// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

/// A glyph's distance field from its coverage: what an atlas that draws
/// glyphs on demand keeps of a glyph (`GlyphBitmap`). Arithmetic alone.
///
/// The coverage is the glyph as a rasterizer draws it, antialiased, a
/// byte per texel. The distance of a texel to the glyph's edge is the
/// exact Euclidean distance transform of that picture (Felzenszwalb and
/// Huttenlocher), once from outside and once from inside, with an edge
/// texel's coverage read as how far inside the texel the edge runs, so
/// the field is smoother than the texel grid it is computed on. It is
/// exact at the edge, where the fill is cut, and up to half a texel off
/// further out, where the halo ends.
package enum GlyphDistanceField {
    private static let far: Float = 1e20

    /// - Parameters:
    ///   - coverage: `width * height` bytes, row major, 255 fully inside.
    ///   - range: the width of the field's range in texels: the byte runs
    ///     from 0 at half the range outside the edge to 255 at half the
    ///     range inside.
    package static func make(coverage: [UInt8], width: Int, height: Int, range: Float) -> [UInt8] {
        precondition(coverage.count == width * height)
        guard width > 0, height > 0, range > 0 else {
            return coverage
        }
        var outer = [Float](repeating: 0, count: coverage.count)
        var inner = [Float](repeating: 0, count: coverage.count)
        for y in 0..<height {
            for x in 0..<width {
                let index = y * width + x
                let value = coverage[index]
                if value == 0 {
                    // An empty texel beside a full one: the edge runs
                    // between them, half a texel from each.
                    outer[index] = touches(255, coverage, x, y, width, height) ? 0.25 : far
                } else if value == 255 {
                    inner[index] = touches(0, coverage, x, y, width, height) ? 0.25 : far
                } else {
                    let offset = 0.5 - Float(value) / 255
                    outer[index] = offset > 0 ? offset * offset : 0
                    inner[index] = offset < 0 ? offset * offset : 0
                }
            }
        }
        transform(&outer, width: width, height: height)
        transform(&inner, width: width, height: height)

        var field = [UInt8](repeating: 0, count: coverage.count)
        for index in field.indices {
            // Positive inside the glyph.
            let distance = inner[index].squareRoot() - outer[index].squareRoot()
            let value = 0.5 + distance / range
            field[index] = UInt8(max(0, min(255, (value * 255).rounded())))
        }
        return field
    }

    /// Whether one of the four texels beside a texel holds `value`.
    private static func touches(_ value: UInt8,
                                _ coverage: [UInt8],
                                _ x: Int,
                                _ y: Int,
                                _ width: Int,
                                _ height: Int) -> Bool {
        (x > 0 && coverage[y * width + x - 1] == value)
            || (x + 1 < width && coverage[y * width + x + 1] == value)
            || (y > 0 && coverage[(y - 1) * width + x] == value)
            || (y + 1 < height && coverage[(y + 1) * width + x] == value)
    }

    /// The squared distance transform of a grid, in place: its columns,
    /// then its rows.
    private static func transform(_ grid: inout [Float], width: Int, height: Int) {
        let longest = max(width, height)
        var line = [Float](repeating: 0, count: longest)
        var hulls = [Int](repeating: 0, count: longest)
        var bounds = [Float](repeating: 0, count: longest + 1)
        for x in 0..<width {
            for y in 0..<height {
                line[y] = grid[y * width + x]
            }
            transformLine(&line, count: height, hulls: &hulls, bounds: &bounds) { y, value in
                grid[y * width + x] = value
            }
        }
        for y in 0..<height {
            for x in 0..<width {
                line[x] = grid[y * width + x]
            }
            transformLine(&line, count: width, hulls: &hulls, bounds: &bounds) { x, value in
                grid[y * width + x] = value
            }
        }
    }

    /// The lower envelope of the parabolas rooted at each sample.
    private static func transformLine(_ line: inout [Float],
                                      count: Int,
                                      hulls: inout [Int],
                                      bounds: inout [Float],
                                      write: (Int, Float) -> Void) {
        var last = 0
        hulls[0] = 0
        bounds[0] = -far
        bounds[1] = far
        for index in 1..<max(count, 1) {
            var crossing: Float
            repeat {
                let hull = hulls[last]
                crossing = (line[index] - line[hull] + Float(index * index) - Float(hull * hull))
                    / Float(2 * (index - hull))
                if crossing <= bounds[last] {
                    last -= 1
                } else {
                    break
                }
            } while last >= 0
            last += 1
            hulls[last] = index
            bounds[last] = crossing
            bounds[last + 1] = far
        }
        var hull = 0
        for index in 0..<count {
            while bounds[hull + 1] < Float(index) {
                hull += 1
            }
            let offset = Float(index - hulls[hull])
            write(index, line[hulls[hull]] + offset * offset)
        }
    }
}
