// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// A road tile of a coarser zoom made of pieces, version 1 of IMRS: the
/// roads of one square built by more than one maker, each of whom covers
/// some of the square's cells of the deepest zoom and writes a whole tile of
/// the square that holds its own cells' roads alone. The pieces travel as
/// one answer, end to end. The format is ImmersiveMapCore's (the `road-tile`
/// crate, whose `pieces.rs` is its reference), and this is its reader in
/// Swift.
///
/// The cells are the square's tiles of the deepest zoom, `x` from the west
/// and `y` from the north: in a tile two zooms coarser the cell is the bit
/// `y * 4 + x`, in one a zoom coarser the bit `y * 2 + x`, and a tile of the
/// deepest zoom is its one cell. The flat map draws no road of its own in
/// the cells some piece covers. A tile of the bridges alone covers none. A
/// tile coarser than the deepest zoom always travels in pieces, were it one
/// piece by one maker, and a tile of the deepest zoom always bare, as one
/// piece that is its one cell. The other way round an answer is refused.
enum RoadTilePieces {
    static let magic: [UInt8] = Array("IMRS".utf8)
    static let version: UInt8 = 1
    static let mostPieces = 16
    private static let headerByteCount = 8
    private static let entryByteCount = 8

    /// A piece of a square: the cells its roads cover and its tile's bytes.
    struct Piece: Equatable {
        var cells: UInt16
        var tile: Data
    }

    /// Every cell of a tile of `zoom`: none under `RoadTile.everyRoadZoom`.
    static func everyCell(zoom: Int) -> UInt16 {
        guard zoom >= RoadTile.everyRoadZoom else { return 0 }
        let side = 1 << min(max(RoadTile.zooms.upperBound - zoom, 0), 2)
        return UInt16(truncatingIfNeeded: (1 << (side * side)) - 1)
    }

    /// The cells of a tile of `zoom` its `pieces` cover between them.
    static func coveredCells(zoom: Int, pieces: [Piece]) -> UInt16 {
        pieces.reduce(0) { $0 | $1.cells } & everyCell(zoom: zoom)
    }

    /// The pieces of an answer for a tile of `zoom`: the ones it lists under
    /// the deepest zoom, and the one a bare tile is from it on.
    static func split(_ data: Data, zoom: Int) throws -> [Piece] {
        let bytes = [UInt8](data.prefix(headerByteCount))
        if zoom >= RoadTile.zooms.upperBound {
            guard bytes.starts(with: RoadTile.magic) else {
                throw RoadTileFormatError.badMagic
            }
            return [Piece(cells: everyCell(zoom: zoom), tile: data)]
        }
        guard bytes.count == headerByteCount else {
            throw RoadTileFormatError.truncated
        }
        guard bytes.starts(with: magic) else {
            throw RoadTileFormatError.badMagic
        }
        guard bytes[4] == version else {
            throw RoadTileFormatError.unsupportedVersion(UInt32(bytes[4]))
        }
        let count = Int(bytes[5])
        guard count >= 1, count <= mostPieces else {
            throw RoadTileFormatError.malformed("\(count) pieces, of 1 to \(mostPieces)")
        }
        let entries = [UInt8](data.dropFirst(headerByteCount).prefix(count * entryByteCount))
        guard entries.count == count * entryByteCount else {
            throw RoadTileFormatError.truncated
        }
        var rest = data.dropFirst(headerByteCount + count * entryByteCount)
        var pieces: [Piece] = []
        pieces.reserveCapacity(count)
        for index in 0..<count {
            let entry = entries[(index * entryByteCount)...]
            let at = entry.startIndex
            let cells = UInt16(entry[at]) | UInt16(entry[at + 1]) << 8
            let length = Int(entry[at + 4]) | Int(entry[at + 5]) << 8 | Int(entry[at + 6]) << 16 | Int(entry[at + 7]) << 24
            guard length <= rest.count else {
                throw RoadTileFormatError.truncated
            }
            // A piece is bytes of its own, counted from 0.
            pieces.append(Piece(cells: cells, tile: Data(rest.prefix(length))))
            rest = rest.dropFirst(length)
        }
        guard rest.isEmpty else {
            throw RoadTileFormatError.malformed("bytes after the last piece")
        }
        return pieces
    }
}
