// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal

/// The index buffers the map's buildings draw from while models stand in
/// for some of them.
///
/// A tile's buildings are one index buffer, one building after another, and
/// drawn in one call. A model takes buildings out of the middle of it, and
/// the buffer itself cannot change: the building comes back when its model
/// goes, and the frames in flight still read it. So a tile with hidden
/// buildings gets a working buffer of its own, a copy of its indices
/// without the hidden buildings' runs (`BuildingTile.modelRanges`), and draws
/// that, in one call again. The vertices are shared, only indices are
/// copied, and only for the tiles that hold a hidden building.
///
/// A working buffer is built in the frame the hidden buildings change and
/// kept for as long as its tile lives. With nothing hidden (the models are
/// gone, or not shown yet) the tile draws its own buffer, and the working
/// one waits: the same buildings hidden again cost nothing. The world pass
/// and the shadow casters draw the same tiles and share the buffers.
///
/// A change of the hidden models is a change for the tiles that name one of
/// the models that came or went, and for no other: the tiles are kept by
/// the models they name (`tilesByModel`), so a model tile that comes into a
/// view of a hundred building tiles has a few of them worked out again,
/// not all.
///
/// Used from the render loop only, like the subsystem that owns it.
final class HiddenBuildingIndexBuffers {
    /// What a tile's buildings draw from this frame.
    enum Indices {
        /// The tile's own buffer, whole: it holds no hidden building.
        case whole
        /// The working buffer, from its start, and where each quarter's
        /// volumes start in it, the count last, for a tile that keeps its
        /// buildings by quarters (`BuildingTile.quarterIndexStarts`),
        /// empty for one kept whole.
        case working(buffer: MTLBuffer, indexCount: Int, quarterStarts: [Int])
        /// Nothing: every building of the tile is hidden, or the working
        /// buffer could not be allocated.
        case none
    }

    private struct Entry {
        /// The tile the entry was worked out for. Weak, so the cache keeps
        /// no tile alive, and compared by identity, so an entry never
        /// answers for a later tile that took a released one's address.
        weak var tile: BuildingTile?
        /// A model the tile names has come or gone since the entry was
        /// worked out: it is checked again before it answers.
        var isStale = false
        /// The runs the working buffer holds, nil for a tile that draws
        /// whole.
        var runs: [Range<Int>]?
        var indices: Indices
    }

    /// The fewest entries worth a sweep for the ones of released tiles.
    private static let minimumSweepEntryCount = 64
    /// The entry count the next sweep runs at: twice what the last one
    /// left, so sweeping stays a small share of the lookups.
    private var sweepEntryCount = HiddenBuildingIndexBuffers.minimumSweepEntryCount

    /// The models whose buildings were last left out.
    private var models: Set<String> = []
    /// The frame hides no building: every tile draws its own buffer.
    private var isHidingNothing = true
    private var entries: [ObjectIdentifier: Entry] = [:]
    /// The entries' tiles by each model they name. A key may outlive its
    /// tile until the next sweep, which costs a check and no more.
    private var tilesByModel: [String: [ObjectIdentifier]] = [:]

    /// Takes the models the frame draws, whose buildings it leaves out. Called once before a
    /// pass draws its tiles: the comparison is the only work a frame with
    /// the same buildings hidden does here. With nothing hidden the last
    /// buildings are kept, and the working buffers with them, for the
    /// models' return.
    func update(hidingModels models: Set<String>) {
        isHidingNothing = models.isEmpty
        guard isHidingNothing == false, models != self.models else {
            return
        }
        // The models that came and the ones that went: their tiles alone
        // are checked again.
        for model in models where self.models.contains(model) == false {
            markStale(tilesNaming: model)
        }
        for model in self.models where models.contains(model) == false {
            markStale(tilesNaming: model)
        }
        self.models = models
    }

    private func markStale(tilesNaming model: String) {
        guard let keys = tilesByModel[model] else { return }
        for key in keys {
            entries[key]?.isStale = true
        }
    }

    /// What `tile` draws its buildings from, the buildings of the last
    /// `update` left out.
    func indices(of tile: BuildingTile) -> Indices {
        guard isHidingNothing == false else {
            return .whole
        }
        let key = ObjectIdentifier(tile)
        let entry = entries[key].flatMap { $0.tile === tile ? $0 : nil }
        if let entry, entry.isStale == false {
            return entry.indices
        }

        let runs = tile.indexRuns(hidingModels: models)
        if let known = entry, known.runs == runs {
            // Another set of hidden buildings that takes the same ones out
            // of this tile: its working buffer stands.
            entries[key]?.isStale = false
            return known.indices
        }
        if entry == nil {
            // A tile seen for the first time: from now on a change of its
            // models reaches it.
            for model in tile.modelRanges.keys {
                tilesByModel[model, default: []].append(key)
            }
        }
        let indices = Self.makeIndices(of: tile, runs: runs)
        entries[key] = Entry(tile: tile, runs: runs, indices: indices)
        sweepIfNeeded()
        return indices
    }

    private static func makeIndices(of buildingTile: BuildingTile, runs: [Range<Int>]?) -> Indices {
        guard let runs else {
            return .whole
        }
        let layout = workingLayout(runs: runs, quarterStarts: buildingTile.quarterIndexStarts)
        guard layout.indexCount > 0 else {
            return .none
        }
        let source = buildingTile.indices
        let tile = buildingTile.tile
        let indexByteCount = buildingTile.indexType == .uint16 ? MemoryLayout<UInt16>.stride : MemoryLayout<UInt32>.stride
        // Without the buffer the tile's buildings are not drawn: there is
        // no second way to draw them.
        guard let buffer = source.buffer.device.makeBuffer(length: layout.indexCount * indexByteCount,
                                                           options: .storageModeShared) else {
            return .none
        }
        copy(layout: layout,
             indexByteCount: indexByteCount,
             from: source.buffer.contents() + source.offset,
             to: buffer.contents())
        buffer.label = "Buildings \(tile.z)/\(tile.x)/\(tile.y) without the replaced"
        return .working(buffer: buffer, indexCount: layout.indexCount, quarterStarts: layout.quarterStarts)
    }

    /// How a working buffer lays out the indices of `runs`: one quarter's
    /// after another for a tile that keeps its buildings by quarters
    /// (`quarterStarts`, the tile's own), each quarter starting at an even
    /// index so its byte offset suits Metal as the tile's own do
    /// (`BuildingMeshPacking`), an odd count padded by one degenerate
    /// triangle. `segments` are the runs of each quarter, one segment of
    /// every run for a tile kept whole, and `quarterStarts` where each
    /// quarter starts in the working buffer, the count last.
    struct WorkingLayout: Equatable {
        var segments: [[Range<Int>]]
        var paddedBefore: [Bool]
        var quarterStarts: [Int]
        var indexCount: Int
    }

    static func workingLayout(runs: [Range<Int>], quarterStarts: [Int]) -> WorkingLayout {
        guard quarterStarts.count == TileQuarters.count + 1 else {
            let count = runs.reduce(0) { $0 + $1.count }
            return WorkingLayout(segments: [runs], paddedBefore: [false], quarterStarts: [], indexCount: count)
        }
        var layout = WorkingLayout(segments: [], paddedBefore: [], quarterStarts: [], indexCount: 0)
        for quarter in 0..<TileQuarters.count {
            let span = quarterStarts[quarter]..<quarterStarts[quarter + 1]
            let segment = runs.compactMap { run -> Range<Int>? in
                let clamped = run.clamped(to: span)
                return clamped.isEmpty ? nil : clamped
            }
            let pads = layout.indexCount % 2 == 1
            if pads {
                layout.indexCount += 3
            }
            layout.quarterStarts.append(layout.indexCount)
            layout.segments.append(segment)
            layout.paddedBefore.append(pads)
            layout.indexCount += segment.reduce(0) { $0 + $1.count }
        }
        layout.quarterStarts.append(layout.indexCount)
        return layout
    }

    /// Copies the indices of `layout`, one run after another, from a
    /// tile's index buffer to the start of a working one, a degenerate
    /// triangle of index zero where the layout pads. `indexByteCount` is
    /// the width of an index, 2 or 4 bytes.
    static func copy(layout: WorkingLayout,
                     indexByteCount: Int,
                     from source: UnsafeRawPointer,
                     to destination: UnsafeMutableRawPointer) {
        var written = 0
        for (segment, pads) in zip(layout.segments, layout.paddedBefore) {
            if pads {
                (destination + written).initializeMemory(as: UInt8.self, repeating: 0, count: 3 * indexByteCount)
                written += 3 * indexByteCount
            }
            for run in segment {
                let byteCount = run.count * indexByteCount
                (destination + written).copyMemory(from: source + run.lowerBound * indexByteCount, byteCount: byteCount)
                written += byteCount
            }
        }
    }

    /// Copies the indices of `runs`, one run after another, from a tile's
    /// index buffer to the start of a working one. `indexByteCount` is the
    /// width of an index, 2 or 4 bytes.
    static func copy(runs: [Range<Int>],
                     indexByteCount: Int,
                     from source: UnsafeRawPointer,
                     to destination: UnsafeMutableRawPointer) {
        copy(layout: workingLayout(runs: runs, quarterStarts: []),
             indexByteCount: indexByteCount,
             from: source,
             to: destination)
    }

    /// Drops the entries of released tiles, and their working buffers with
    /// them, once the entries have doubled since the last sweep.
    private func sweepIfNeeded() {
        guard entries.count > sweepEntryCount else { return }
        entries = entries.filter { $0.value.tile != nil }
        tilesByModel.removeAll(keepingCapacity: true)
        for (key, entry) in entries {
            for model in entry.tile?.modelRanges.keys ?? [:].keys {
                tilesByModel[model, default: []].append(key)
            }
        }
        sweepEntryCount = max(Self.minimumSweepEntryCount, entries.count * 2)
    }
}
