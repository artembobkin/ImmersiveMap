// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import Metal
import ModelTileFormat

/// One shape on one Metal device. Several shapes share an allocation. The
/// two offsets are absolute in that buffer and the indices start from zero.
final class ModelPartPrototype {
    let buffer: MTLBuffer
    let vertexOffset: Int
    let indexOffset: Int
    let indexCount: Int

    init(buffer: MTLBuffer, offset: Int, source: ModelTileInstances.Prototype) {
        self.buffer = buffer
        vertexOffset = offset
        indexOffset = offset + source.indexOffset
        indexCount = source.indexCount
    }

    func matches(_ source: ModelTileInstances.Prototype) -> Bool {
        guard source.indexOffset == indexOffset - vertexOffset, source.indexCount == indexCount else { return false }
        return source.data.withUnsafeBytes { bytes in
            guard let start = bytes.baseAddress else { return false }
            return memcmp(buffer.contents().advanced(by: vertexOffset), start, bytes.count) == 0
        }
    }
}

/// A device-wide weak library. The Metal allocations are owned by tiles,
/// so dropping the last tile releases a shape. Compare the actual bytes on
/// a hash hit. Neither colour, model id, transform nor zoom is in the key.
/// A lock covers lookup and insertion since different tiles load together.
private final class ModelPartLibrary: @unchecked Sendable {
    static let shared = ModelPartLibrary()

    private struct Entry {
        weak var shape: ModelPartPrototype?
    }

    private let lock = NSLock()
    private var buckets: [Int: [Entry]] = [:]
    private var loads = 0

    func prototypes(_ sources: [ModelTileInstances.Prototype], device: MTLDevice) throws -> [ModelPartPrototype] {
        let keys = sources.map { source in
            var hash = Hasher()
            hash.combine(ObjectIdentifier(device))
            hash.combine(source.indexOffset)
            source.data.withUnsafeBytes { hash.combine(bytes: $0) }
            return hash.finalize()
        }
        lock.lock()
        defer { lock.unlock() }
        loads += 1
        if loads % 32 == 0 {
            buckets = buckets.compactMapValues { entries in
                let live = entries.filter { $0.shape != nil }
                return live.isEmpty ? nil : live
            }
        }

        var shapes: [ModelPartPrototype] = []
        var page: MTLBuffer?
        var offset = 0
        // Write new shapes once, into small shared pages. An uncommon
        // detail cannot pin the vertex data of a whole neighbourhood.
        var remaining = sources.reduce(0) { $0 + (($1.data.count + 15) & ~15) }
        for (source, key) in zip(sources, keys) {
            let aligned = (source.data.count + 15) & ~15
            defer { remaining -= aligned }
            if let hit = buckets[key]?.lazy.compactMap(\.shape).first(where: { ObjectIdentifier($0.buffer.device) == ObjectIdentifier(device) && $0.matches(source) }) {
                shapes.append(hit)
                continue
            }
            if offset + aligned > (page?.length ?? 0) {
                page = device.makeBuffer(length: max(aligned, min(remaining, 16 * 1024)), options: .storageModeShared)
                page?.label = "Shared building parts"
                offset = 0
            }
            guard let page else { throw ModelTileMeshError.allocationFailed }
            source.data.copyBytes(to: page.contents().advanced(by: offset).assumingMemoryBound(to: UInt8.self), count: source.data.count)
            let shape = ModelPartPrototype(buffer: page, offset: offset, source: source)
            shapes.append(shape)
            buckets[key, default: []].append(Entry(shape: shape))
            offset += aligned
        }
        return shapes
    }
}

/// Count every placement of every prototype, including depth-only work
/// in both shadow cascades. Resolve the owners once at decode time so a
/// busy frame can keep the ordinary landmarks of a mixed tile.
struct ModelTilePartLoad {
    let owners: Set<String>
    let triangles: Int
    let placements: Int
    let shapes: Int
    let bytes: Int

    private let colorCalls: Int
    private let shadowCalls: Int
    private let colorRuns: Int
    private let runsByID: [String: Int]

    init(_ data: ModelTileInstances, in tile: CompactModelTile) {
        var cells: [Int: Int] = [:]
        var cell = 0
        // Compact owners are in cell order. The culler accepts or drops
        // a whole cell, even during a parent/child transition.
        for model in tile.models where model.indexCount > 0 {
            while cell < tile.cells.count && tile.cells[cell].firstIndex + tile.cells[cell].indexCount <= model.firstIndex {
                cell += 1
            }
            cells[model.firstIndex] = cell
        }
        var starts: [Int: Int] = [:]
        var triangles = 0, placements = 0
        var colorCalls = 0, shadowCalls = 0, colorRuns = 0
        var shape = -1, lastCell = -1, groups = 0
        for run in data.runs {
            let count = run.instances.count * (run.shadow ? 2 : 1)
            placements += count
            triangles += count * (data.prototypes[run.prototype].indexCount / 3)
            if run.shadow {
                // Each shadow window can cut an arbitrary set of casters.
                shadowCalls += 2
                shape = -1
                continue
            }
            colorRuns += 1
            let start = run.owner.lowerBound
            starts[start, default: 0] += 1
            let current = cells[start] ?? start
            if run.prototype != shape {
                shape = run.prototype
                groups = 0
            }
            // N consecutive cell groups of a shape can yield at most
            // ceil(N/2) draws: two kept groups need a gap to split them.
            if groups == 0 || lastCell != current {
                if groups.isMultiple(of: 2) { colorCalls += 1 }
                groups += 1
                lastCell = current
            }
        }
        var byID: [String: Int] = [:]
        for model in tile.models where model.indexCount > 0 {
            if let count = starts[model.firstIndex] { byID[model.id] = count }
        }
        self.runsByID = byID
        self.colorCalls = colorCalls
        self.shadowCalls = shadowCalls
        self.colorRuns = colorRuns
        self.owners = Set(byID.keys)
        self.triangles = triangles
        self.placements = placements
        self.shapes = data.prototypes.count
        self.bytes = data.placements.count + data.prototypes.reduce(0) { $0 + $1.data.count }
    }

    /// Charge the painted owners alone if the optional extension cannot
    /// fit the per-tile allowance or its Metal buffers cannot be allocated.
    func painted(in tile: CompactModelTile) -> Self {
        let count = tile.models.reduce(0) { result, model in
            result + (owners.contains(model.id) ? model.indexCount + 2 * model.shadowIndexCount : 0)
        }
        return Self(owners: owners, triangles: count / 3)
    }

    private init(owners: Set<String>, triangles: Int) {
        self.owners = owners
        self.triangles = triangles
        colorCalls = 0
        shadowCalls = 0
        colorRuns = 0
        runsByID = [:]
        placements = 0
        shapes = 0
        bytes = 0
    }

    /// Hiding one owner run can split an otherwise contiguous draw in
    /// two. In all cases at most one draw per remaining run is needed.
    func drawCalls(hiding hidden: Set<String>) -> Int {
        guard !hidden.isEmpty, colorRuns > 0 else { return colorCalls + shadowCalls }
        let removed = owners.intersection(hidden).reduce(0) { $0 + (runsByID[$1] ?? 0) }
        return min(colorCalls + removed, colorRuns - removed) + shadowCalls
    }

    /// Whether the tile's parts are within the limits of a tile
    /// (`ImmersiveMapSettings.ModelPartLimits`). A tile over one of them
    /// draws its painted pieces.
    func canUpload(within limits: ImmersiveMapSettings.ModelPartLimits) -> Bool {
        triangles <= limits.tileTriangles && placements <= limits.tilePlacements
            && shapes <= limits.tileShapes && bytes <= limits.tileBytes
    }
}

/// A tile keeps just its placements and references to the shared shapes.
/// Visibility uses exactly the compact piece ranges already chosen by
/// culling, zoom transitions and hidden-model cuts.
struct ModelTileInstanceMesh {
    struct Batch {
        let shape: ModelPartPrototype
        var instances: Range<Int>
    }

    let placements: MTLBuffer
    let costInBytes: Int
    let ordinary: [ModelTileRun]
    let ordinaryShadows: [ModelTileRun]
    private let shapes: [ModelPartPrototype]
    private let runs: [ModelTileInstances.Run]
    private let shadows: [ModelTileInstances.Run]
    private let whole: [Batch]
    private let wholeShadows: [Batch]

    // A pan usually preserves the visible cells for many frames. Retain
    // only the last partial selection, owned and released by this tile.
    private final class Selection {
        let lock = NSLock()
        var visible: [ModelTileRun]?
        var batches: [Batch] = []
    }
    private let selection = Selection()

    init(_ data: ModelTileInstances, indexCount: Int, shadowIndexCount: Int, device: MTLDevice) throws {
        guard let buffer = data.placements.withUnsafeBytes({ bytes in
            bytes.baseAddress.flatMap { device.makeBuffer(bytes: $0, length: bytes.count, options: .storageModeShared) }
        }) else { throw ModelTileMeshError.allocationFailed }
        buffer.label = "Building part placements"
        let prototypes = try ModelPartLibrary.shared.prototypes(data.prototypes, device: device)
        placements = buffer
        shapes = prototypes
        let colorRuns = data.runs.filter { !$0.shadow }
        let depthRuns = data.runs.filter(\.shadow)
        runs = colorRuns
        shadows = depthRuns
        // A conservative budget even if another tile already holds a shape.
        costInBytes = buffer.length + data.prototypes.reduce(0) { $0 + $1.data.count }
        whole = Self.group(colorRuns, shapes: prototypes, visible: nil)
        wholeShadows = Self.group(depthRuns, shapes: prototypes, visible: nil)
        ordinary = Self.complement(of: colorRuns, indexCount: indexCount)
        ordinaryShadows = Self.complement(of: depthRuns, indexCount: shadowIndexCount)
    }

    private static func complement(of runs: [ModelTileInstances.Run], indexCount: Int) -> [ModelTileRun] {
        var kept: [ModelTileRun] = []
        var first = 0
        for owner in Set(runs.map(\.owner)).sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if first < owner.lowerBound { kept.append(ModelTileRun(indices: first..<owner.lowerBound)) }
            first = owner.upperBound
        }
        if first < indexCount { kept.append(ModelTileRun(indices: first..<indexCount)) }
        return kept
    }

    var casts: Bool { !shadows.isEmpty }

    func batches(visible: [ModelTileRun]?, shadow: Bool = false) -> [Batch] {
        guard let visible else { return shadow ? wholeShadows : whole }
        if shadow { return Self.group(shadows, shapes: shapes, visible: visible) }
        selection.lock.lock()
        defer { selection.lock.unlock() }
        if selection.visible != visible {
            selection.batches = Self.group(runs, shapes: shapes, visible: visible)
            selection.visible = visible
        }
        return selection.batches
    }

    /// The triangles the placements in `visible` draw, for the debug panel:
    /// it leaves the selection the drawing keeps as it is.
    func triangleCount(visible: [ModelTileRun]?) -> Int {
        let batches = visible.map { Self.group(runs, shapes: shapes, visible: $0) } ?? whole
        return batches.reduce(0) { $0 + $1.instances.count * ($1.shape.indexCount / 3) }
    }

    private static func group(_ runs: [ModelTileInstances.Run],
                              shapes: [ModelPartPrototype],
                              visible: [ModelTileRun]?) -> [Batch] {
        var result: [Batch] = []
        var visibleOwners: [Int: Bool] = [:]
        for run in runs {
            if let visible {
                let key = run.owner.lowerBound
                if visibleOwners[key] == nil {
                    var low = 0, high = visible.count
                    while low < high {
                        let mid = (low + high) / 2
                        if visible[mid].indices.upperBound <= key { low = mid + 1 } else { high = mid }
                    }
                    visibleOwners[key] = low < visible.count && visible[low].indices.contains(key)
                }
                guard visibleOwners[key] == true else { continue }
            }
            let shape = shapes[run.prototype]
            if let last = result.last, last.shape === shape, last.instances.upperBound == run.instances.lowerBound {
                result[result.count - 1].instances = last.instances.lowerBound..<run.instances.upperBound
            } else {
                result.append(Batch(shape: shape, instances: run.instances))
            }
        }
        return result
    }
}
