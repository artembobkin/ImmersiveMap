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

/// A road tile on the GPU (`PreparedRoadTile`): its vertices, its indices
/// and its paint table, and its shadow mesh when any of its objects casts.
///
/// Immutable after creation, so it is shared between the load that makes it
/// and the frames that draw it (`@unchecked Sendable`: Metal objects are
/// safe to use from any thread, and nothing here changes).
final class RoadTileMesh: @unchecked Sendable {
    let tile: Tile
    /// Metres above the map's plane a stored height of 0 stands at.
    let baseHeight: Float
    /// Metres above the map's plane of the tile's highest vertex.
    let topHeight: Float
    let vertexBuffer: MTLBuffer
    let indexBuffer: MTLBuffer
    let indexCount: Int
    /// The paint table, four floats a record.
    let paintBuffer: MTLBuffer
    let shadow: RoadTileShadowMesh?
    /// The ids of the tile's objects that stand in for buildings.
    let standInIDs: [String]
    /// The bytes the tile holds on the GPU.
    let costInBytes: Int
    /// The ETag the tile came with, which its source is asked again by,
    /// nil for a tile out of an archive.
    let sourceETag: String?

    /// Nil for a tile with nothing to draw.
    static func make(_ contents: PreparedRoadTile, sourceETag: String? = nil, device: MTLDevice) throws -> RoadTileMesh? {
        guard contents.vertices.isEmpty == false, contents.indices.isEmpty == false, contents.paint.isEmpty == false else {
            return nil
        }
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
        let name = "RoadTile \(contents.tile.z)/\(contents.tile.x)/\(contents.tile.y)"
        var shadow: RoadTileShadowMesh?
        if contents.shadowIndices.isEmpty == false, contents.shadowVertices.isEmpty == false {
            shadow = RoadTileShadowMesh(vertexBuffer: try buffer(contents.shadowVertices, "\(name) shadow vertices"),
                                        indexBuffer: try buffer(contents.shadowIndices, "\(name) shadow indices"),
                                        indexCount: contents.shadowIndices.count)
        }
        return RoadTileMesh(contents: contents,
                            sourceETag: sourceETag,
                            vertexBuffer: try buffer(contents.vertices, "\(name) vertices"),
                            indexBuffer: try buffer(contents.indices, "\(name) indices"),
                            paintBuffer: try buffer(contents.paint, "\(name) paint"),
                            shadow: shadow)
    }

    private init(contents: PreparedRoadTile,
                 sourceETag: String?,
                 vertexBuffer: MTLBuffer,
                 indexBuffer: MTLBuffer,
                 paintBuffer: MTLBuffer,
                 shadow: RoadTileShadowMesh?) {
        self.tile = contents.tile
        self.baseHeight = contents.baseHeight
        self.topHeight = contents.topHeight
        self.vertexBuffer = vertexBuffer
        self.indexBuffer = indexBuffer
        self.indexCount = contents.indices.count
        self.paintBuffer = paintBuffer
        self.shadow = shadow
        self.standInIDs = contents.standInIDs
        self.sourceETag = sourceETag
        self.costInBytes = vertexBuffer.length + indexBuffer.length + paintBuffer.length
            + (shadow.map { $0.vertexBuffer.length + $0.indexBuffer.length } ?? 0)
    }
}
