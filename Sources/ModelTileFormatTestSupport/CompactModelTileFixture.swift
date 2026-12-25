// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// A tile of version 7 of the format written by ImmersiveMapCore
/// (`crates/model-tile`, `CompactModel.piece` and `assemble`), with what the
/// core's own decoder makes of it, so the Swift reader is held to the
/// writer and to the reader the other engines share.
///
/// It is the tile 14/9904/5121 of two models, "west" and "east", the same
/// 7 vertices and 9 indices 100 units apart: a wall of two triangles in the
/// colour (200, 100, 50), one corner shaded to a half, and a triangle in
/// (10, 20, 30) of the light 3. Each replaces the way 77 of the zoom 15.
///
/// `windowedTile` is a second tile of the core's, for the walls whose
/// windows are drawn by the shader.
package enum CompactModelTileFixture {
    package static let tile = data("""
        494d4d54070000000e000000b02600000114000002000000b50000000000000000e04b408fc2f5285ccf42400000c03f\
        000000000000000000000000000020410000a0400000a04107000000090000000400020001000000776573744d000000\
        000000200f000000c864320a141e00010002010002000000000000000000000001000000000000000000000001000002\
        000000000000000000000000fe0000fd0000006f0000000000000200000100fdfe000000010000000800000000000301\
        00000000000000000000000000b50000000000000000e04b408fc2f5285ccf42400000c03f0000c84200000000000000\
        000000dc420000a0400000a04107000000090000000400020001000000656173744d000000000000200f000000c86432\
        0a141e000100020100020000000000000000000000010000000000000000000000010000020000000000000000000000\
        00fe0000fd0000006f0000000000000200000100fdfe0000000100000008000000000003010000000000000000000000\
        0000
        """)

    /// The core's vertices, 20 bytes each, the last eight zero: the tile has
    /// no drawn windows.
    package static let vertices = data("""
        0000000000000081c86432ff00000000000000004617000000000081c86432ff000000000000000046170000ffff0081\
        643219ff000000000000000000000000ffff0081c86432ff00000000000000004617ffffffff7f490a141e0300000000\
        000000004617ffff00007f490a141e0300000000000000000000ffff00007f490a141e030000000000000000b9e80000\
        00000081c86432ff0000000000000000ffff000000000081c86432ff0000000000000000ffff0000ffff0081643219ff\
        0000000000000000b9e80000ffff0081c86432ff0000000000000000ffffffffffff7f490a141e030000000000000000\
        ffffffff00007f490a141e030000000000000000b9e8ffff00007f490a141e030000000000000000
        """)

    package static let indices: [UInt16] = [0, 1, 2, 0, 2, 3, 4, 5, 6, 0, 1, 2, 0, 2, 3, 4, 5, 6]

    /// Where the second model's piece starts: the header and the first
    /// one's bytes before it.
    package static let secondPieceOffset = 24 + 181
    /// Where a column of a piece starts, counted from the piece: after its
    /// header, its id of four bytes, one replaced building and two colours.
    /// The positions are six bytes a vertex, the normals two, then the
    /// colours, the shades and the lights.
    package static let vertexColumnsOffset = 64 + 4 + 12 + 6
    package static let vertexCount = 7

    /// The tile of the core's own test of the drawn windows, a piece
    /// without the windows' columns and one with them: "plain", the model
    /// above, and "walled", the same 100 units on, whose wall is a face
    /// over five windows and three storeys that starts a quarter of a cell
    /// in. Its corners stand at the bays 64 and 1344 and the storeys 0 and
    /// 768, its window is `windowedWindow`, its glass `windowedGlass`, and
    /// its windows burn by the light 2. The triangle of the light 3 has no
    /// windows.
    package static let windowedTile = data("""
        494d4d54070000000e000000b02600000114000002000000b60000000000000000e04b408fc2f5285ccf42400000c03f\
        000000000000000000000000000020410000a0400000a04107000000090000000500020001000000706c61696e4d0000\
        00000000200f000000c864320a141e000100020100020000000000000000000000010000000000000000000000010000\
        02000000000000000000000000000000fd000000000000000000000200000100fdfe0000000100000008000000000003\
        0100000000000000000000000000ef0000000000000000e04b408fc2f5285ccf42400000c03f0000c842000000000000\
        00000000dc420000a0400000a0410700000009000000060002800100000077616c6c65644d000000000000200f000000\
        c864320a141e000100020100020000000000000000000000010000000000000000000000010000020000000000000000\
        00000000000000fd000000000000000000000200000100fdfe00000004000000020000800000ff7f0000000a00090000\
        0000000000ff0000000006000500006f000000700000b4000000b30000f4000000f30000d7000000d800000000000301\
        00000000000000000000000000
        """)

    /// What the core's decoder makes of `windowedTile`, 20 bytes a vertex.
    package static let windowedVertices = data("""
        0000000000000081c86432ff00000000000000004617000000000081c86432ff000000000000000046170000ffff0081\
        643219ff000000000000000000000000ffff0081c86432ff00000000000000004617ffffffff00810a141e0300000000\
        000000004617ffff000000810a141e0300000000000000000000ffff000000810a141e030000000000000000b9e80000\
        00000081c864320240000000c85a7a94ffff000000000081c864320240050000c85a7a94ffff0000ffff008164321902\
        40050003c85a7a94b9e80000ffff0081c864320240000003c85a7a94ffffffffffff00810a141e030000000000000000\
        ffffffff000000810a141e030000000000000000b9e8ffff000000810a141e030000000000000000
        """)

    /// The drawn window of `windowedTile`: half a bay wide, six tenths of a
    /// storey tall, arched.
    package static let windowedWindow: UInt8 = 8 | 4 << 4 | 1 << 7
    package static let windowedGlass: [UInt8] = [90, 122, 148]
    /// Where the piece with the windows' columns starts in `windowedTile`,
    /// and its vertices' columns in it, after an id of six bytes.
    package static let windowedPieceOffset = 24 + 182
    package static let windowedVertexColumnsOffset = 64 + 6 + 12 + 6

    private static func data(_ hex: String) -> Data {
        let digits = hex.compactMap { $0.hexDigitValue.map(UInt8.init) }
        return Data(stride(from: 0, to: digits.count, by: 2).map { digits[$0] << 4 | digits[$0 + 1] })
    }
}
