// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import simd

/// Conservative tile-space bounds of the geometry the GPU receives.
/// Keep bounds for the tile and for the individual groups a model can
/// hide. Only the latter change when that model arrives or departs.
struct BuildingBounds {
    struct Box {
        var minimum = SIMD3<Float>(repeating: .infinity)
        var maximum = SIMD3<Float>(repeating: -.infinity)

        mutating func include(_ volume: BuildingDrawBlocks.Volume) {
            let margin = 1 / ExtrudedVertexIn.positionScale
            minimum = simd_min(minimum, volume.minimum - margin)
            maximum = simd_max(maximum, volume.maximum + margin)
        }
    }

    var whole = Box()
    var replaced: [String: Box] = [:]
}

/// Neighbouring volumes tend to leave the screen together. Keep their
/// triangles together too, without changing any quarter, vertex or anchor.
/// Runs named by a replacement model must keep their original offsets.
enum BuildingDrawBlocks {
    struct Volume {
        let indices: Range<Int>
        let minimum: SIMD3<Float>
        let maximum: SIMD3<Float>
    }

    // A smaller block rejects more triangles but takes more Metal draws.
    static let blockSize = 512 * 3

    static func pack(_ volumes: [Volume], quarterStarts: [UInt32],
                     indices: inout [UInt32]) -> MeshVisibility {
        guard indices.count > blockSize, !volumes.isEmpty else { return MeshVisibility() }
        let starts = quarterStarts.isEmpty ? [0, indices.count] : quarterStarts.map(Int.init)
        guard starts.first == 0, starts.last == indices.count else { return MeshVisibility() }
        var ordered: [UInt32] = []
        ordered.reserveCapacity(indices.count)
        var blocks: [MeshVisibility.Block] = []
        var next = 0
        for end in starts.dropFirst() {
            let start = ordered.count
            guard end >= start, end <= indices.count else { return MeshVisibility() }
            if end == start { continue }
            var cursor = start
            var order = Order()
            var runs: [(key: Int, volume: Volume)] = []
            while next < volumes.count && volumes[next].indices.lowerBound < end {
                let volume = volumes[next]
                guard volume.indices.lowerBound == cursor, volume.indices.upperBound <= end else {
                    return MeshVisibility()
                }
                cursor = volume.indices.upperBound
                runs.append((order.key(for: volume), volume))
                next += 1
            }
            guard !runs.isEmpty, cursor == end || (end - cursor == 3 && indices[cursor..<end].allSatisfy({ $0 == 0 })) else {
                return MeshVisibility()
            }
            runs.sort { $0.key < $1.key }
            var first = start
            var bounds = BuildingBounds.Box()
            for (index, run) in runs.enumerated() {
                let volume = run.volume
                ordered.append(contentsOf: indices[volume.indices])
                bounds.include(volume)
                if index == runs.count - 1 {
                    // Include the parser's degenerate triangle before the
                    // next quarter. Every run must start on a four-byte
                    // boundary even when the upload narrows to UInt16.
                    ordered.append(contentsOf: indices[ordered.count..<end])
                } else if ordered.count - first < blockSize || !ordered.count.isMultiple(of: 2) {
                    continue
                }
                blocks.append(.init(end: ordered.count, minimum: bounds.minimum, maximum: bounds.maximum))
                first = ordered.count
                bounds = BuildingBounds.Box()
            }
        }
        guard next == volumes.count, ordered.count == indices.count else { return MeshVisibility() }
        indices = ordered
        return MeshVisibility(blocks)
    }

    /// Morton order within one quarter. Volumes sharing a roof or wall
    /// can tie for depth. Each cell remembers the last key over it, so a
    /// later volume may only pass unrelated ones in the stable sort.
    private struct Order {
        private static let side = 128
        private var last = [UInt16](repeating: 0, count: side * side)

        mutating func key(for volume: Volume) -> Int {
            func cell(_ x: Float) -> Int {
                min(Self.side - 1, max(0, Int(x * Float(Self.side) / TileCoordinateSpace.tileExtent)))
            }
            let x0 = cell(volume.minimum.x - 0.5)
            let x1 = cell(volume.maximum.x + 0.5)
            let y0 = cell(volume.minimum.y - 0.5)
            let y1 = cell(volume.maximum.y + 0.5)
            func spread(_ x: Int) -> UInt16 {
                var bits = UInt16(x)
                bits = (bits | (bits << 4)) & 0x0F0F
                bits = (bits | (bits << 2)) & 0x3333
                return (bits | (bits << 1)) & 0x5555
            }
            var key = spread((x0 + x1) / 2) | (spread((y0 + y1) / 2) << 1)
            for y in y0...y1 {
                for x in x0...x1 { key = max(key, last[y * Self.side + x]) }
            }
            for y in y0...y1 {
                for x in x0...x1 { last[y * Self.side + x] = key }
            }
            return Int(key)
        }
    }
}
