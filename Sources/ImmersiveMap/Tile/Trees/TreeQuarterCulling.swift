// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import simd

/// Which quarters of a tile's trees a frame draws: the ones the camera may
/// see (`TileQuarters`). A quarter out of view sends none of its trees to
/// the GPU, which would only clip them. A port of the core's
/// `visible_quarters_within`, as the Android and the web engines cull.
///
/// A quarter is tested as a box, from the plane up to twice the tile's
/// tallest tree, for a crown stretched by its own chance, with a margin on
/// the ground for the crowns and the shadows that hang over its edges.
final class TreeQuarterCulling {
    private struct Entry {
        /// The tile is not kept alive here: a dead entry is swept.
        weak var tile: MetalTile?
        let tallest: Float
    }

    private static let minimumSweepEntryCount = 64
    private var sweepEntryCount = TreeQuarterCulling.minimumSweepEntryCount
    private var entries: [ObjectIdentifier: Entry] = [:]

    /// The height of the tile's tallest tree, in tile units, read once a
    /// tile from its instances.
    func tallestTree(of tile: MetalTile) -> Float {
        let key = ObjectIdentifier(tile)
        if let entry = entries[key], entry.tile === tile {
            return entry.tallest
        }
        var tallest: Float = 0
        if let instances = tile.tileBuffers.trees, instances.count > 0 {
            let all = UnsafeBufferPointer(start: (instances.buffer.contents() + instances.offset)
                                              .assumingMemoryBound(to: TreeInstance.self),
                                          count: instances.count)
            for tree in all where tree.height.isFinite {
                tallest = max(tallest, tree.height)
            }
        }
        entries[key] = Entry(tile: tile, tallest: tallest)
        if entries.count > sweepEntryCount {
            entries = entries.filter { $0.value.tile != nil }
            sweepEntryCount = max(Self.minimumSweepEntryCount, entries.count * 2)
        }
        return tallest
    }

    /// The quarters of `mask` in view. The tile is the square from `origin`
    /// of side `size` in the frame's world, y up, its trees no taller than
    /// `ceiling`. A tile kept whole draws all its quarters or none.
    static func visibleQuarters(of mask: UInt8,
                                byQuarters: Bool,
                                origin: SIMD2<Float>,
                                size: Float,
                                ceiling: Float,
                                margin: Float,
                                frustum: Frustum) -> UInt8 {
        func inView(_ corner: SIMD2<Float>, _ side: Float) -> Bool {
            frustum.isBoxVisible(min: SIMD4<Float>(corner.x - margin, corner.y - margin, 0, 1),
                                 max: SIMD4<Float>(corner.x + side + margin, corner.y + side + margin, ceiling, 1))
        }
        guard byQuarters else {
            return inView(origin, size) ? mask : 0
        }
        let half = size / 2
        var visible: UInt8 = 0
        for quarter in 0..<TileQuarters.count where mask & (1 << quarter) != 0 {
            // A quarter's low bit is its column from the west, its high
            // bit its row from the north, and the world's y runs north.
            let corner = origin + SIMD2<Float>(Float(quarter & 1) * half, quarter >> 1 == 0 ? half : 0)
            if inView(corner, half) {
                visible |= 1 << quarter
            }
        }
        return visible & TileQuarters.all
    }
}
