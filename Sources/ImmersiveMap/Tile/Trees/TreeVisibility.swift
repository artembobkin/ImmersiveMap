// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import simd

/// The tree and its shadow use the same instances. Keep a tree outside
/// the picture if sunlight could still project its crown into the frame.
struct TreeVisibility {
    let clip: MeshClip
    let stretch: Float

    init(projection: matrix_float4x4, lightDirection: SIMD3<Float>) {
        clip = MeshClip(projection)
        let length = simd_length(lightDirection)
        guard length > 0 && length.isFinite else {
            stretch = 1
            return
        }
        let light = lightDirection / length
        // Trees.metal lays the model flat along the sun's rays. The
        // largest stretch of (x, y, z) -> (x, y) - slide * z is the
        // length of (slide.x, slide.y, 1), at least one for the tree.
        let slide = SIMD2(light.x, light.y) / max(light.z, 0.2)
        stretch = sqrt(1 + simd_length_squared(slide))
    }

    /// Keep the prefixes chosen for this zoom in their original order.
    /// Split a mixed tile here, before either pass runs the vertex shader.
    func append(_ trees: UnsafeBufferPointer<TreeInstance>, ranges: [Range<Int>],
                share: TreeShare, reach: Float, into output: inout [TreeInstance]) -> Range<Int> {
        let start = output.count
        let scale = reach * stretch
        for range in ranges {
            for tree in trees[range.clamped(to: trees.indices)] {
                if share != .all && TreeShare.side(of: tree.packed) + 1 != share.rawValue { continue }
                let radius = tree.height * scale + 0.25
                if clip.intersects(groundPoint: tree.position, radius: radius) {
                    output.append(tree)
                }
            }
        }
        return start..<output.count
    }
}
