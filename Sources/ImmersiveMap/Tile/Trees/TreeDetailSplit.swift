// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal
import simd

/// Tells the trees of a tile that stand near enough to the camera to draw
/// as their models from the ones that draw as sprites (`TreeImpostor`).
///
/// A tree draws as its model while it is at least `ratio` times as tall as
/// it is far from the eye, which is a height on the screen
/// (`TreeSettings.spriteScreenHeight`). A tile wholly on one side draws from
/// its own instances. A tile the line crosses draws from a copy of them, the
/// near trees first and the far ones after, so each kind is one run of one
/// buffer. The copy is made again only when the eye has moved a step of the
/// tile (`eyeStepsPerTile`), so a camera at rest or moving slowly copies
/// nothing, and a tree changes between the two a step late at most.
///
/// Used from the render loop only, like the subsystem that owns it.
final class TreeDetailSplit {
    /// The trees of a tile by how they draw this frame.
    struct Runs {
        var models: [TreeDrawer.Run] = []
        var sprites: [TreeDrawer.Run] = []
    }

    /// The steps of the eye across a tile's side: the eye is taken to stand
    /// on the nearest of them.
    static let eyeStepsPerTile: Float = 128

    private struct Key: Equatable {
        let buffer: ObjectIdentifier
        let offset: Int
        let ranges: [Range<Int>]
        let eye: SIMD3<Float>
        let ratio: Float
    }

    private final class Entry {
        weak var tile: MetalTile?
        var heightsOf: (buffer: ObjectIdentifier, offset: Int, count: Int)?
        var heights: ClosedRange<Float> = 0...0
        var key: Key?
        var runs = Runs()
        /// The copies, written in turn: the frames in flight still read the
        /// ones written before.
        var copies: [MTLBuffer?] = Array(repeating: nil, count: InFlightFramePool.inFlightFramesCount + 1)
        var nextCopy = 0
    }

    private static let minimumSweepEntryCount = 64
    private var sweepEntryCount = TreeDetailSplit.minimumSweepEntryCount
    private var entries: [ObjectIdentifier: Entry] = [:]

    /// The runs of `ranges` of the tile's `instances`. `eye` is the camera's
    /// eye in the tile's own space, its height in tile units too. A `ratio`
    /// of zero draws every tree as its model.
    func runs(of tile: MetalTile,
              instances: TileBufferView,
              ranges: [Range<Int>],
              eye: SIMD3<Float>,
              ratio: Float) -> Runs {
        let whole = ranges.compactMap { range -> TreeDrawer.Run? in
            let clamped = range.clamped(to: 0..<instances.count)
            guard clamped.isEmpty == false else { return nil }
            return TreeDrawer.Run(buffer: instances.buffer,
                                  offset: instances.offset + clamped.lowerBound * MemoryLayout<TreeInstance>.stride,
                                  count: clamped.count)
        }
        guard ratio > 0, ratio.isFinite, whole.isEmpty == false else { return Runs(models: whole) }

        let key = ObjectIdentifier(tile)
        let entry: Entry
        if let found = entries[key], found.tile === tile {
            entry = found
        } else {
            entry = Entry()
            entry.tile = tile
            entries[key] = entry
            if entries.count > sweepEntryCount {
                entries = entries.filter { $0.value.tile != nil }
                sweepEntryCount = max(Self.minimumSweepEntryCount, entries.count * 2)
            }
        }
        let trees = UnsafeBufferPointer(start: (instances.buffer.contents() + instances.offset)
                                            .assumingMemoryBound(to: TreeInstance.self),
                                        count: instances.count)
        let bufferID = ObjectIdentifier(instances.buffer)
        if entry.heightsOf.map({ $0 == (bufferID, instances.offset, instances.count) }) != true {
            entry.heights = Self.heights(of: trees)
            entry.heightsOf = (bufferID, instances.offset, instances.count)
            entry.key = nil
        }
        let step = TileCoordinateSpace.tileExtent / Self.eyeStepsPerTile
        let steppedEye = (eye / step).rounded(.toNearestOrAwayFromZero) * step
        switch Self.side(ofTileWith: entry.heights, eye: steppedEye, ratio: ratio) {
        case .near: return Runs(models: whole)
        case .far: return Runs(sprites: whole)
        case .both: break
        }
        let splitKey = Key(buffer: bufferID, offset: instances.offset, ranges: ranges, eye: steppedEye, ratio: ratio)
        if entry.key == splitKey {
            return entry.runs
        }
        let count = whole.reduce(0) { $0 + $1.count }
        let length = count * MemoryLayout<TreeInstance>.stride
        var copy = entry.copies[entry.nextCopy]
        if copy == nil || copy!.length < length {
            copy = instances.buffer.device.makeBuffer(length: length, options: .storageModeShared)
            copy?.label = "Trees \(tile.tile.z)/\(tile.tile.x)/\(tile.tile.y) by detail"
            entry.copies[entry.nextCopy] = copy
        }
        guard let copy else { return Runs(models: whole) }
        entry.nextCopy = (entry.nextCopy + 1) % entry.copies.count
        let target = UnsafeMutableBufferPointer(start: copy.contents().assumingMemoryBound(to: TreeInstance.self),
                                                count: count)
        let nearCount = Self.split(trees, ranges: ranges, eye: steppedEye, ratio: ratio, into: target)
        var runs = Runs()
        if nearCount > 0 {
            runs.models = [TreeDrawer.Run(buffer: copy, offset: 0, count: nearCount)]
        }
        if nearCount < count {
            runs.sprites = [TreeDrawer.Run(buffer: copy,
                                           offset: nearCount * MemoryLayout<TreeInstance>.stride,
                                           count: count - nearCount)]
        }
        entry.key = splitKey
        entry.runs = runs
        return runs
    }

    enum Side: Equatable {
        case near
        case far
        case both
    }

    /// Whether a tree draws as its model: at least `ratio` times as tall as
    /// its middle is far from the eye.
    static func isNear(_ tree: TreeInstance, eye: SIMD3<Float>, ratio: Float) -> Bool {
        let offset = SIMD3<Float>(tree.position.x, tree.position.y, tree.height * 0.5) - eye
        return tree.height * tree.height >= ratio * ratio * simd_length_squared(offset)
    }

    /// The least and the greatest height of the trees.
    static func heights(of trees: UnsafeBufferPointer<TreeInstance>) -> ClosedRange<Float> {
        guard var least = trees.first?.height else { return 0...0 }
        var greatest = least
        for tree in trees {
            least = min(least, tree.height)
            greatest = max(greatest, tree.height)
        }
        return least...greatest
    }

    /// Which side of the line a whole tile is on, by the heights of its
    /// trees: `near` when the lowest of them at the tile's farthest point
    /// still draws as a model, `far` when the tallest at its nearest does
    /// not.
    static func side(ofTileWith heights: ClosedRange<Float>, eye: SIMD3<Float>, ratio: Float) -> Side {
        let extent = TileCoordinateSpace.tileExtent
        let plane = SIMD2<Float>(eye.x, eye.y)
        let nearest = simd_clamp(plane, .zero, SIMD2<Float>(repeating: extent))
        let farthest = SIMD2<Float>(plane.x < extent * 0.5 ? extent : 0, plane.y < extent * 0.5 ? extent : 0)
        let least = simd_length(SIMD3<Float>(nearest.x - plane.x, nearest.y - plane.y, max(abs(eye.z) - heights.upperBound, 0)))
        let greatest = simd_length(SIMD3<Float>(farthest.x - plane.x, farthest.y - plane.y, abs(eye.z) + heights.upperBound))
        if heights.upperBound < ratio * least { return .far }
        if heights.lowerBound >= ratio * greatest { return .near }
        return .both
    }

    /// Copies the trees of `ranges` into `target`, the near ones first in
    /// their order and the far ones after in theirs, and returns how many
    /// are near. `target` holds as many trees as the ranges do.
    static func split(_ trees: UnsafeBufferPointer<TreeInstance>,
                      ranges: [Range<Int>],
                      eye: SIMD3<Float>,
                      ratio: Float,
                      into target: UnsafeMutableBufferPointer<TreeInstance>) -> Int {
        var near = 0
        var far = target.count
        // The far ones are written from the end and turned back after.
        for range in ranges {
            for index in range.clamped(to: 0..<trees.count) {
                let tree = trees[index]
                if isNear(tree, eye: eye, ratio: ratio) {
                    target[near] = tree
                    near += 1
                } else {
                    far -= 1
                    target[far] = tree
                }
            }
        }
        var first = far
        var last = target.count - 1
        while first < last {
            target.swapAt(first, last)
            first += 1
            last -= 1
        }
        return near
    }
}
