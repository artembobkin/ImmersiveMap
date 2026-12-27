// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal

enum RoadTileMeshError: Error {
    case allocationFailed
}

/// The shadow mesh of a road tile on the GPU: what its objects cast by,
/// coarser than what is drawn, in one call.
struct RoadTileShadowMesh {
    let vertexBuffer: MTLBuffer
    let indexBuffer: MTLBuffer
    let indexCount: Int
}

/// A piece of a road tile on the GPU (`PreparedRoadTile`): its vertices, its
/// indices and its paint table, and its shadow mesh when any of its objects
/// casts. One draw of the world pass, and one of the casters if it casts.
struct RoadTileMeshPiece {
    /// Metres above the map's plane a stored height of 0 stands at.
    let baseHeight: Float
    /// Metres above the map's plane of the piece's highest vertex.
    let topHeight: Float
    let vertexBuffer: MTLBuffer
    let indexBuffer: MTLBuffer
    let indexCount: Int
    /// The paint table, four floats a record.
    let paintBuffer: MTLBuffer
    let shadow: RoadTileShadowMesh?

    var costInBytes: Int {
        vertexBuffer.length + indexBuffer.length + paintBuffer.length
            + (shadow.map { $0.vertexBuffer.length + $0.indexBuffer.length } ?? 0)
    }
}

/// A road tile on the GPU: its pieces, one for a tile sent bare and one for
/// each maker of a tile sent in pieces (`RoadTilePieces`), each drawn as a
/// tile of its own in the one square.
///
/// Immutable after creation, so it is shared between the load that makes it
/// and the frames that draw it (`@unchecked Sendable`: Metal objects are
/// safe to use from any thread, and nothing here changes).
final class RoadTileMesh: @unchecked Sendable {
    let tile: Tile
    let pieces: [RoadTileMeshPiece]
    /// The square's cells of the deepest zoom the pieces cover: the flat
    /// map draws no road of its own in them (`RoadTileHiding.coveredSquares`).
    let cells: UInt16
    /// The ids of the tile's objects that stand in for buildings.
    let standInIDs: [String]
    /// The bytes the tile holds on the GPU.
    let costInBytes: Int
    /// The ETag the tile came with, which its source is asked again by,
    /// nil for a tile out of an archive.
    let sourceETag: String?

    /// Nil for a tile with nothing to draw.
    static func make(_ contents: [PreparedRoadTile],
                     of tile: Tile,
                     cells: UInt16,
                     sourceETag: String? = nil,
                     device: MTLDevice) throws -> RoadTileMesh? {
        func buffer<Element>(_ elements: [Element], _ label: String) throws -> MTLBuffer {
            let made = elements.withUnsafeBytes { bytes in
                bytes.baseAddress.flatMap { device.makeBuffer(bytes: $0, length: bytes.count, options: .storageModeShared) }
            }
            guard let made else {
                throw RoadTileMeshError.allocationFailed
            }
            made.label = label
            return made
        }
        let name = "RoadTile \(tile.z)/\(tile.x)/\(tile.y)"
        var pieces: [RoadTileMeshPiece] = []
        var standInIDs: [String] = []
        for piece in contents where piece.vertices.isEmpty == false && piece.indices.isEmpty == false && piece.paint.isEmpty == false {
            var shadow: RoadTileShadowMesh?
            if piece.shadowIndices.isEmpty == false, piece.shadowVertices.isEmpty == false {
                shadow = RoadTileShadowMesh(vertexBuffer: try buffer(piece.shadowVertices, "\(name) shadow vertices"),
                                            indexBuffer: try buffer(piece.shadowIndices, "\(name) shadow indices"),
                                            indexCount: piece.shadowIndices.count)
            }
            pieces.append(RoadTileMeshPiece(baseHeight: piece.baseHeight,
                                            topHeight: piece.topHeight,
                                            vertexBuffer: try buffer(piece.vertices, "\(name) vertices"),
                                            indexBuffer: try buffer(piece.indices, "\(name) indices"),
                                            indexCount: piece.indices.count,
                                            paintBuffer: try buffer(piece.paint, "\(name) paint"),
                                            shadow: shadow))
            for id in piece.standInIDs where standInIDs.contains(id) == false {
                standInIDs.append(id)
            }
        }
        guard pieces.isEmpty == false else { return nil }
        return RoadTileMesh(tile: tile, pieces: pieces, cells: cells, standInIDs: standInIDs, sourceETag: sourceETag)
    }

    private init(tile: Tile, pieces: [RoadTileMeshPiece], cells: UInt16, standInIDs: [String], sourceETag: String?) {
        self.tile = tile
        self.pieces = pieces
        self.cells = cells
        self.standInIDs = standInIDs
        self.sourceETag = sourceETag
        self.costInBytes = pieces.reduce(0) { $0 + $1.costInBytes }
    }
}
