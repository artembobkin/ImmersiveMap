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

    /// The core's vertices, 24 bytes each, the eight of the windows zero:
    /// the tile has no drawn windows. Each ends with its model's height, 7
    /// metres, and two bytes of zero.
    package static let vertices = data("""
        0000000000000081c86432ff0000000000000000070000004617000000000081c86432ff000000000000000007000000\
        46170000ffff0081643219ff00000000000000000700000000000000ffff0081c86432ff000000000000000007000000\
        4617ffffffff7f490a141e030000000000000000070000004617ffff00007f490a141e03000000000000000007000000\
        0000ffff00007f490a141e03000000000000000007000000b9e8000000000081c86432ff000000000000000007000000\
        ffff000000000081c86432ff000000000000000007000000ffff0000ffff0081643219ff000000000000000007000000\
        b9e80000ffff0081c86432ff000000000000000007000000ffffffffffff7f490a141e03000000000000000007000000\
        ffffffff00007f490a141e03000000000000000007000000b9e8ffff00007f490a141e03000000000000000007000000
        """)

    /// Counted from the tile's first vertex: the second model's go on from 7.
    package static let indices: [UInt32] = [0, 1, 2, 0, 2, 3, 4, 5, 6, 7, 8, 9, 7, 9, 10, 11, 12, 13]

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

    /// What the core's decoder makes of `windowedTile`, 24 bytes a vertex.
    package static let windowedVertices = data("""
        0000000000000081c86432ff0000000000000000070000004617000000000081c86432ff000000000000000007000000\
        46170000ffff0081643219ff00000000000000000700000000000000ffff0081c86432ff000000000000000007000000\
        4617ffffffff00810a141e030000000000000000070000004617ffff000000810a141e03000000000000000007000000\
        0000ffff000000810a141e03000000000000000007000000b9e8000000000081c864320240000000c85a7a9407000000\
        ffff000000000081c864320240050000c85a7a9407000000ffff0000ffff00816432190240050003c85a7a9407000000\
        b9e80000ffff0081c864320240000003c85a7a9407000000ffffffffffff00810a141e03000000000000000007000000\
        ffffffff000000810a141e03000000000000000007000000b9e8ffff000000810a141e03000000000000000007000000
        """)

    /// The drawn window of `windowedTile`: half a bay wide, six tenths of a
    /// storey tall, arched.
    package static let windowedWindow: UInt8 = 8 | 4 << 4 | 1 << 7
    package static let windowedGlass: [UInt8] = [90, 122, 148]
    /// Where the piece with the windows' columns starts in `windowedTile`,
    /// and its vertices' columns in it, after an id of six bytes.
    package static let windowedPieceOffset = 24 + 182
    package static let windowedVertexColumnsOffset = 64 + 6 + 12 + 6

    /// The tile of the core's own test of the models that stand in for no
    /// building: "house", the model above, which casts nothing itself, and
    /// two that replace no building and cast shadows of their own, 200 and
    /// 400 units on. "bridge" carries its shadow mesh, two triangles of
    /// three corners that reach out of what is drawn, and "statue" an empty
    /// one, so it casts by the mesh it is drawn by.
    package static let shadowTile = data("""
        494d4d54070000000e000000b02600000114000003000000b60000000000000000e04b408fc2f5285ccf42400000c03f\
        000000000000000000000000000020410000a0400000a04107000000090000000500020001000000686f7573654d0000\
        00000000200f000000c864320a141e000100020100020000000000000000000000010000000000000000000000010000\
        02000000000000000000000000000000fd000000000000000000000200000100fdfe0000000100000008000000000003\
        0100000000000000000000000000d10000000000000000e04b408fc2f5285ccf42400000c03f00004843000000000000\
        0000000066430000a0400000204207000000090000000600024000000000627269646765c864320a141e00aa00a9aa00\
        a900aa00aaaa00aa00000000010000000000000000000000ff0000ff000000ff0000ff0000000000000000fd00000000\
        0000000000000200000100fdfe0000000100000008000000000003010000000000000000000000000003000000060000\
        00000100000000000000000000000001000000000000030102000000000000b30000000000000000e04b408fc2f5285c\
        cf42400000c03f0000c84300000000000000000000cd430000a0400000a0410700000009000000060002400000000073\
        7461747565c864320a141e00010002010002000000000000000000000001000000000000000000000001000002000000\
        000000000000000000000000fd000000000000000000000200000100fdfe000000010000000800000000000301000000\
        000000000000000000000000000000000000
        """)

    /// What the core's decoder makes of the shadow meshes of `shadowTile`,
    /// 8 bytes a vertex: the bridge's three and the statue's seven.
    package static let shadowVertices = data("""
        e07c0000000000009c8f0000000000009c8f0000ffff0000c1f9000000000000ffff000000000000ffff000000800000\
        c1f9000000800000ffffffff00800000ffffffff00000000c1f9ffff00000000
        """)

    package static let shadowIndices: [UInt32] = [0, 1, 2, 0, 2, 1, 3, 4, 5, 3, 5, 6, 7, 8, 9]

    /// Where the piece of "bridge" starts in `shadowTile`, and its shadow
    /// mesh in it: the two counts, six bytes a vertex and two an index end
    /// the piece of 209 bytes.
    package static let shadowPieceOffset = 24 + 182
    package static let shadowMeshOffset = 209 - (8 + 3 * 6 + 6 * 2)

    private static func data(_ hex: String) -> Data {
        let digits = hex.compactMap { $0.hexDigitValue.map(UInt8.init) }
        return Data(stride(from: 0, to: digits.count, by: 2).map { digits[$0] << 4 | digits[$0 + 1] })
    }
}
