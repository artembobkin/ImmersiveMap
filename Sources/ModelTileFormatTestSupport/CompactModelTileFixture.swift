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

    /// The core's vertices, 12 bytes each.
    package static let vertices = data("""
        0000000000000081c86432ff4617000000000081c86432ff46170000ffff0081643219ff00000000ffff0081c86432ff\
        4617ffffffff7f490a141e034617ffff00007f490a141e030000ffff00007f490a141e03b9e8000000000081c86432ff\
        ffff000000000081c86432ffffff0000ffff0081643219ffb9e80000ffff0081c86432ffffffffffffff7f490a141e03\
        ffffffff00007f490a141e03b9e8ffff00007f490a141e03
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

    private static func data(_ hex: String) -> Data {
        let digits = hex.compactMap { $0.hexDigitValue.map(UInt8.init) }
        return Data(stride(from: 0, to: digits.count, by: 2).map { digits[$0] << 4 | digits[$0 + 1] })
    }
}
