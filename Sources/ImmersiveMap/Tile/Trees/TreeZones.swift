// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// Which trees stand where: a zone for every tile of zoom 11, from the biomes
/// of the globe's overview, and a deeper tile takes the zone of the one over
/// it. The trees of a tile are chosen by the tile as it is drawn, so nothing
/// of it is baked into the prepared tiles.
///
/// The table (`Resources/tree_zones.imtz`) is baked in ImmersiveMapCore
/// (`crates/map-assets/trees`, whose README is the format's reference and
/// lists the zones), and the file here is a copy of the core's.
struct TreeZones: Sendable {
    struct Stand: Equatable, Sendable {
        let kind: ImmersiveMapTreeKind
        let share: TreeShare
    }

    static let zoneZoom = 11
    static let resourceName = "tree_zones"
    static let resourceExtension = "imtz"
    private static let side = 1 << zoneZoom
    private static let headerByteCount = 16

    private let rowStarts: [UInt32]
    /// The column a run ends before in the low 16 bits, its zone in the high.
    private let runs: [UInt32]

    /// Nil when the bytes are not a whole table.
    init?(_ data: Data) {
        let bytes = [UInt8](data)
        func word(_ offset: Int) -> UInt32 {
            UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
        }
        let runsOffset = Self.headerByteCount + 4 * (Self.side + 1)
        guard bytes.count >= runsOffset, Array(bytes[0..<4]) == Array("IMTZ".utf8),
              word(4) == 1, word(8) == UInt32(Self.zoneZoom),
              bytes.count == runsOffset + 4 * Int(word(12)) else { return nil }
        let count = Int(word(12))
        let rowStarts = (0...Self.side).map { word(Self.headerByteCount + 4 * $0) }
        guard rowStarts[0] == 0, rowStarts[Self.side] == UInt32(count),
              zip(rowStarts, rowStarts.dropFirst()).allSatisfy({ $0 < $1 }) else { return nil }
        self.rowStarts = rowStarts
        runs = (0..<count).map { word(runsOffset + 4 * $0) }
    }

    /// The package's table, nil when the resource is missing.
    static func bundled() -> TreeZones? {
        guard let url = (try? ImmersiveMapResourceBundle.bundle())?.url(forResource: resourceName,
                                                                        withExtension: resourceExtension),
              let data = try? Data(contentsOf: url) else { return nil }
        return TreeZones(data)
    }

    /// The trees a tile stands. One coarser than the table stands the
    /// broadleaf tree.
    func stands(in tile: Tile) -> [Stand] {
        switch zone(of: tile) {
        case 1: return [Stand(kind: .palm, share: .all)]
        case 2: return [Stand(kind: .palm, share: .side0), Stand(kind: .broadleaf, share: .side1)]
        case 3: return [Stand(kind: .conifer, share: .all)]
        case 4: return [Stand(kind: .umbrellaPine, share: .all)]
        case 5: return [Stand(kind: .acacia, share: .all)]
        default: return [Stand(kind: .broadleaf, share: .all)]
        }
    }

    private func zone(of tile: Tile) -> UInt32 {
        guard tile.z >= Self.zoneZoom, tile.x >= 0, tile.y >= 0 else { return 0 }
        let column = tile.x >> (tile.z - Self.zoneZoom)
        let row = tile.y >> (tile.z - Self.zoneZoom)
        guard column < Self.side, row < Self.side else { return 0 }
        var low = Int(rowStarts[row])
        var high = Int(rowStarts[row + 1])
        while low < high {
            let middle = (low + high) / 2
            if Int(runs[middle] & 0xFFFF) <= column { low = middle + 1 } else { high = middle }
        }
        return low < Int(rowStarts[row + 1]) ? runs[low] >> 16 : 0
    }
}

/// Which of a tile's trees a draw takes: all of them, or the half whose
/// `TreeShare.side(of:)` is the one named. The raw value is the shader's
/// (`TreeTile.share` in Trees.metal).
enum TreeShare: UInt32, Sendable {
    case all = 0
    case side0 = 1
    case side1 = 2

    /// Which half of a mixed tile's trees a tree belongs to, 0 or 1, from the
    /// turn and the tint of its instance, as Trees.metal computes it: a
    /// flag in the word's top byte leaves a tree its kind.
    static func side(of packed: UInt32) -> UInt32 {
        ((packed & 0x00FF_FFFF) &* 0x9E37_79B1) >> 31
    }
}
