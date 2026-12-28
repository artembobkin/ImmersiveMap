// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import simd

/// Which quarters of a tile's trees a frame draws: the ones the camera may
/// see (`TileQuarters.visible`). A quarter out of view sends none of its
/// trees to the GPU, which would only clip them, as the Android and the web
/// engines cull.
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
}
