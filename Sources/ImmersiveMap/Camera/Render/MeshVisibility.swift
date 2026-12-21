// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import simd

/// Four side planes in the coordinates of a mesh. Keeping them together
/// tests a box against all four with the same SIMD operations. Depth is
/// deliberately left to the GPU: the light clamps it and a model's depth
/// in the world pass can be biased towards the eye.
struct MeshClip {
    private let x: SIMD4<Float>
    private let y: SIMD4<Float>
    private let z: SIMD4<Float>
    private let w: SIMD4<Float>

    init(_ matrix: matrix_float4x4,
         minimum: SIMD2<Float> = SIMD2(repeating: -1),
         maximum: SIMD2<Float> = SIMD2(repeating: 1)) {
        let edges = SIMD4(-minimum.x, maximum.x, -minimum.y, maximum.y)
        func sides(_ point: SIMD4<Float>) -> SIMD4<Float> {
            SIMD4(point.x, -point.x, point.y, -point.y) + edges * point.w
        }
        x = sides(matrix.columns.0)
        y = sides(matrix.columns.1)
        z = sides(matrix.columns.2)
        w = sides(matrix.columns.3)
    }

    /// A box centred on the ground. Every tree of a tile uses the same
    /// planes, so each normal's L1 norm is loop-invariant.
    func intersects(groundPoint: SIMD2<Float>, radius: Float) -> Bool {
        let extent = abs(x) + abs(y) + abs(z)
        let distances = x * groundPoint.x + y * groundPoint.y + w + extent * radius
        return !any(distances .< 0)
    }

    func intersects(minimum: SIMD3<Float>, maximum: SIMD3<Float>) -> Bool {
        let px = simd_max(x * minimum.x, x * maximum.x)
        let py = simd_max(y * minimum.y, y * maximum.y)
        let pz = simd_max(z * minimum.z, z * maximum.z)
        let distances = px + py + pz + w
        return !any(distances .< 0)
    }
}

/// Bounds of consecutive runs of a tile's indices. An empty table means
/// the original draw. The tile loader builds the table once. Frames merge
/// adjacent visible runs without allocating an array of draw commands.
struct MeshVisibility {
    struct Block {
        let end: Int
        let minimum: SIMD3<Float>
        let maximum: SIMD3<Float>
    }

    let blocks: [Block]

    init(_ blocks: [Block] = []) {
        self.blocks = blocks
    }

    func forEachRun(in range: Range<Int>, clip: MeshClip,
                    _ draw: (Range<Int>) -> Void) {
        var start = range.lowerBound
        var run = start
        for block in blocks where block.end > start {
            let end = min(block.end, range.upperBound)
            if !clip.intersects(minimum: block.minimum, maximum: block.maximum) {
                if run < start { draw(run..<start) }
                run = end
            }
            if end == range.upperBound { break }
            start = end
        }
        if run < range.upperBound { draw(run..<range.upperBound) }
    }
}
