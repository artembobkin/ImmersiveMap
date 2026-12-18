// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal

/// Keeps the trees out of the buildings. The map's tiles plant their trees
/// knowing nothing of the buildings, which come in tiles of their own and
/// in their own time, so a frame leaves out the trees that stand under the
/// roofs it draws (`BuildingRoofCoverage`).
///
/// A tile with such trees draws from a copy of its instances without them,
/// made when the buildings over its ground change and kept while they stay.
/// Used from the render loop only, like the subsystem that owns it.
final class TreeBuildingClearance {
    /// What a tile's trees draw from: the instances, and where each
    /// quarter's start in them (`TileBuffers.treeQuarterStarts`).
    struct Trees {
        let instances: TileBufferView
        let quarterStarts: [Int]
    }

    private struct Entry {
        /// Weak, so the cache keeps no tile alive, and compared by identity,
        /// so an entry never answers for a later tile that took a released
        /// one's address.
        weak var tile: MetalTile?
        let sources: Set<BuildingRoofCoverage.Source>
        let trees: Trees?
    }

    /// The fewest entries worth a sweep for the ones of released tiles.
    private static let minimumSweepEntryCount = 64
    private var sweepEntryCount = TreeBuildingClearance.minimumSweepEntryCount
    private var entries: [ObjectIdentifier: Entry] = [:]

    /// The trees of `tile` off the buildings of `roofs`, nil when none is
    /// left.
    func trees(of tile: MetalTile, off roofs: BuildingRoofCoverage) -> Trees? {
        guard let instances = tile.tileBuffers.trees, instances.count > 0 else { return nil }
        let sources = roofs.sources(over: tile.tile)
        let own = Trees(instances: instances, quarterStarts: tile.tileBuffers.treeQuarterStarts)
        guard sources.isEmpty == false else { return own }
        let key = ObjectIdentifier(tile)
        if let entry = entries[key], entry.tile === tile, entry.sources == sources {
            return entry.trees
        }
        let all = UnsafeBufferPointer(start: (instances.buffer.contents() + instances.offset)
                                          .assumingMemoryBound(to: TreeInstance.self),
                                      count: instances.count)
        let kept = Self.clear(all, quarterStarts: own.quarterStarts) { position in
            roofs.cover(tile: tile.tile, uv: TileCoordinateSpace.renderPoint(position) / TileCoordinateSpace.tileExtent)
        }
        let trees: Trees?
        if kept.trees.count == all.count {
            trees = own
        } else if kept.trees.isEmpty {
            trees = nil
        } else if let buffer = instances.buffer.device.makeBuffer(bytes: kept.trees,
                                                                  length: kept.trees.count * MemoryLayout<TreeInstance>.stride,
                                                                  options: .storageModeShared) {
            buffer.label = "Trees \(tile.tile.z)/\(tile.tile.x)/\(tile.tile.y) off the buildings"
            trees = Trees(instances: TileBufferView(buffer: buffer, offset: 0, count: kept.trees.count),
                          quarterStarts: kept.quarterStarts)
        } else {
            trees = own
        }
        entries[key] = Entry(tile: tile, sources: sources, trees: trees)
        if entries.count > sweepEntryCount {
            entries = entries.filter { $0.value.tile != nil }
            sweepEntryCount = max(Self.minimumSweepEntryCount, entries.count * 2)
        }
        return trees
    }

    /// The trees not at a `covered` point (render space), in their order,
    /// and where each quarter starts among them.
    static func clear(_ trees: UnsafeBufferPointer<TreeInstance>,
                      quarterStarts: [Int],
                      covered: (SIMD2<Float>) -> Bool) -> (trees: [TreeInstance], quarterStarts: [Int]) {
        var kept: [TreeInstance] = []
        kept.reserveCapacity(trees.count)
        var starts: [Int] = []
        var boundaries = quarterStarts.makeIterator()
        var boundary = boundaries.next()
        for (index, tree) in trees.enumerated() {
            while boundary == index {
                starts.append(kept.count)
                boundary = boundaries.next()
            }
            if covered(tree.position) == false {
                kept.append(tree)
            }
        }
        while boundary != nil {
            starts.append(kept.count)
            boundary = boundaries.next()
        }
        return (kept, starts)
    }
}
