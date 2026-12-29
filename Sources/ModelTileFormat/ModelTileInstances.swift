// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// Optional IMSI v1 extension of a building tile. See model_tile::instances
/// in ImmersiveMapCore. The compact pieces remain the owners of visibility,
/// selection and shadow data. A reader may discard this extension alone.
public struct ModelTileInstances: Sendable {
    public static let vertexStride = 24
    public static let placementStride = 64

    /// Local vertices followed by local 32-bit indices. The canonical bytes
    /// are independent of a shape's position in a tile's vertex table.
    public struct Prototype: Sendable {
        public let data: Data
        public let indexOffset: Int
        public var indexCount: Int { (data.count - indexOffset) / 4 }
    }

    public struct Run: Sendable {
        /// Depth-only runs use the owning piece's shadow index range.
        public let shadow: Bool
        public let prototype: Int
        public let owner: Range<Int>
        public let instances: Range<Int>
    }

    public let prototypes: [Prototype]
    public let runs: [Run]
    public let placements: Data

    public init(decoding bytes: Data, owners tile: CompactModelTile) throws {
        self = try bytes.withUnsafeBytes { try Self.read($0, tile: tile) }
    }

    private init(prototypes: [Prototype], runs: [Run], placements: Data) {
        self.prototypes = prototypes
        self.runs = runs
        self.placements = placements
    }

    private static func read(_ bytes: UnsafeRawBufferPointer, tile: CompactModelTile) throws -> Self {
        var cursor = 0
        func take(_ count: Int) throws -> UnsafeRawBufferPointer {
            guard count >= 0, count <= bytes.count - cursor else { throw ModelTileFormatError.truncated }
            defer { cursor += count }
            return UnsafeRawBufferPointer(rebasing: bytes[cursor..<(cursor + count)])
        }
        func number() throws -> Int {
            Int(UInt32(littleEndian: try take(4).loadUnaligned(as: UInt32.self)))
        }
        func invalid(_ reason: String) -> ModelTileFormatError { .malformed("IMSI: \(reason)") }
        guard try take(4).elementsEqual("IMSI".utf8), try number() == 1 else { throw invalid("unknown format") }
        let idCount = try number(), runCount = try number(), vertexCount = try number()
        let indexCount = try number(), count = try number()
        let flags = try number()
        guard flags <= 1, idCount > 0, idCount <= tile.models.count,
              runCount > 0, runCount <= count, vertexCount > 0, indexCount > 0,
              indexCount % 3 == 0, count <= 1_000_000,
              idCount * 4 + runCount * 16 + vertexCount * vertexStride + indexCount * 4 + count * placementStride <= bytes.count - cursor
        else { throw invalid("invalid counts") }

        // IMMT sorts its pieces into cells at decode. Resolve the stable ids
        // once here, before the frame has to intersect their index ranges.
        var byID: [String: CompactModelTile.Model] = [:]
        for model in tile.models {
            guard byID[model.id] == nil else { throw invalid("ambiguous model id") }
            byID[model.id] = model
        }
        var owners: [CompactModelTile.Model] = []
        for _ in 0..<idCount {
            let size = try number()
            guard let id = String(bytes: try take(size), encoding: .utf8),
                  let owner = byID.removeValue(forKey: id), owner.indexCount > 0
            else { throw invalid("unknown or repeated owner") }
            _ = try take((4 - size % 4) % 4)
            owners.append(owner)
        }
        var ranges: [Range<Int>] = []
        var runs: [Run] = []
        var placed = 0
        for _ in 0..<runCount {
            let id = try number(), first = try number(), length = try number(), n = try number()
            let owner = id & 0x7fff_ffff, shadow = id & 0x8000_0000 != 0
            guard (!shadow || flags == 1), owner < owners.count, length > 0, first % 3 == 0, length % 3 == 0,
                  first + length <= indexCount, n > 0, placed + n <= count
            else { throw invalid("invalid run") }
            let range = first..<(first + length)
            if range != ranges.last {
                guard first == (ranges.last?.upperBound ?? 0) else { throw invalid("unordered prototype indices") }
                ranges.append(range)
            }
            let model = owners[owner]
            let start = shadow ? model.firstShadowIndex : model.firstIndex
            let size = shadow ? model.shadowIndexCount : model.indexCount
            guard size > 0 else { throw invalid("run without an owning mesh") }
            runs.append(Run(shadow: shadow, prototype: ranges.count - 1, owner: start..<(start + size), instances: placed..<(placed + n)))
            placed += n
        }
        guard placed == count, ranges.last?.upperBound == indexCount else { throw invalid("incomplete table") }
        let vertices = try take(vertexCount * vertexStride)
        let indices = try take(indexCount * 4)
        let placements = try take(count * placementStride)
        guard cursor == bytes.count else { throw invalid("trailing data") }

        func value(_ block: UnsafeRawBufferPointer, _ offset: Int) -> Float {
            Float(bitPattern: UInt32(littleEndian: block.loadUnaligned(fromByteOffset: offset, as: UInt32.self)))
        }
        for i in stride(from: 0, to: vertices.count, by: vertexStride) {
            guard [0, 4, 8, 16, 20].allSatisfy({ value(vertices, i + $0).isFinite }),
                  vertices[i + 12] | vertices[i + 13] | vertices[i + 14] != 0
            else { throw invalid("invalid prototype vertex") }
        }
        for i in stride(from: 0, to: placements.count, by: placementStride) {
            let c = value(placements, i + 32), s = value(placements, i + 36)
            guard [0, 4, 8, 12, 16, 20, 24, 48, 52, 56, 60].allSatisfy({ value(placements, i + $0).isFinite }),
                  abs(c * c + s * s - 1) < 0.001,
                  placements[i + 31] == CompactModelTile.unlit || placements[i + 31] < CompactModelTile.lightCount
            else { throw invalid("invalid placement") }
        }

        // Rebase only indices. The vertex and instance data go to Metal as
        // written. Require disjoint consecutive spans so the decoded size
        // cannot exceed the size of the supplied blocks.
        var prototypes: [Prototype] = []
        var base = 0
        for range in ranges {
            var end = base
            var local: [UInt32] = []
            local.reserveCapacity(range.count)
            for i in range {
                let index = Int(UInt32(littleEndian: indices.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self)))
                guard index >= base, index < vertexCount else { throw invalid("out-of-range vertex") }
                end = max(end, index + 1)
                local.append(UInt32(index - base).littleEndian)
            }
            var data = Data(vertices[(base * vertexStride)..<(end * vertexStride)])
            let indexOffset = data.count
            local.withUnsafeBytes { data.append(contentsOf: $0) }
            prototypes.append(Prototype(data: data, indexOffset: indexOffset))
            base = end
        }
        guard base == vertexCount else { throw invalid("unused vertices") }
        return Self(prototypes: prototypes, runs: runs, placements: Data(placements))
    }
}
