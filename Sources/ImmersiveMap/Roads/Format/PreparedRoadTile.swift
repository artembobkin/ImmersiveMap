// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// A road tile as the GPU draws it (RoadTile.metal): one vertex buffer and
/// one index buffer for the whole tile, drawn in one call, and a table the
/// fragment reads what a deck is painted with from. A port of the layout of
/// ImmersiveMapCore's `road-tile` crate (`gpu.rs`, its reference), where a
/// change is made first.
///
/// A vertex, `vertexStride` bytes: the place as two shorts, the height, the
/// number of the vertex's object, the octahedral normal as two signed bytes
/// at 8, two zero bytes, then u and v as floats at 12, zero for what is no
/// deck. The deck vertices come first, then the plain ones, and an index
/// counts from the tile's first vertex.
///
/// The paint table is records of four floats: `objectRecords` an object,
/// the objects first and in the tile's order, then `lineRecords` a line,
/// `markRecords` a mark and `hatchRecords` a hatch.
struct PreparedRoadTile: Equatable {
    static let vertexStride = 20
    static let objectRecords = 3
    static let lineRecords = 3
    static let markRecords = 2
    static let hatchRecords = 2 + RoadTile.mostHatchPoints / 2
    /// An object whose id starts so stands in for buildings: a building
    /// that names the id as its model is not drawn while the object's tile
    /// is, as a building a model of a model tile stands in for is not.
    static let standInPrefix = "road:"

    var tile: Tile
    /// Metres above the map's plane a stored height of 0 stands at.
    var baseHeight: Float
    /// Metres above the map's plane of the tile's highest vertex.
    var topHeight: Float
    /// `vertexStride` bytes each.
    var vertices: [UInt8]
    var indices: [UInt32]
    /// Four floats a record.
    var paint: [Float]
    /// The tile's own shadow vertices and the indices of the objects that
    /// cast, counted from the first vertex. Both empty when nothing casts.
    var shadowVertices: [UInt8]
    var shadowIndices: [UInt32]
    /// The ids of the tile's objects that stand in for buildings, each
    /// once, in the tile's order.
    var standInIDs: [String]

    /// Decodes and checks a tile fetched for `tile` and lays it out.
    init(decoding data: Data, of tile: Tile) throws {
        let decoded = try RoadTile(decoding: data)
        guard Tile(x: decoded.x, y: decoded.y, z: decoded.zoom) == tile else {
            throw RoadTileFormatError.malformed("the tile says it is \(decoded.zoom)/\(decoded.x)/\(decoded.y)")
        }
        guard decoded.objects.count <= Int(UInt16.max) else {
            throw RoadTileFormatError.malformed("more objects than a vertex can name")
        }
        self.init(decoded)
    }

    /// The tile laid out. It has passed its checks, so every range is the
    /// tile's.
    init(_ tile: RoadTile) {
        let stride = Self.vertexStride
        let deckCount = tile.deckVertexCount
        let vertexCount = deckCount + tile.plainVertexCount
        var vertices = [UInt8](repeating: 0, count: vertexCount * stride)
        var top: UInt16 = 0
        for vertex in 0 ..< vertexCount {
            let isDeck = vertex < deckCount
            let stored = isDeck
                ? tile.deckVertices[vertex * RoadTile.deckVertexStride ..< (vertex + 1) * RoadTile.deckVertexStride]
                : tile.plainVertices[(vertex - deckCount) * RoadTile.plainVertexStride
                    ..< (vertex - deckCount + 1) * RoadTile.plainVertexStride]
            let from = stored.startIndex
            let to = vertex * stride
            vertices.replaceSubrange(to ..< to + 6, with: stored[from ..< from + 6])
            vertices.replaceSubrange(to + 8 ..< to + 10, with: stored[from + 6 ..< from + 8])
            if isDeck {
                vertices.replaceSubrange(to + 12 ..< to + 20, with: stored[from + 8 ..< from + 16])
            }
            top = max(top, UInt16(stored[from + 4]) | UInt16(stored[from + 5]) << 8)
        }

        let lineBase = tile.objects.count * Self.objectRecords
        let markBase = lineBase + tile.lines.count * Self.lineRecords
        let hatchBase = markBase + tile.marks.count * Self.markRecords
        var paint: [Float] = []
        paint.reserveCapacity((hatchBase + tile.hatches.count * Self.hatchRecords) * 4)
        var indices: [UInt32] = []
        indices.reserveCapacity(tile.indices.count)
        var shadowIndices: [UInt32] = []
        for (number, object) in tile.objects.enumerated() {
            let first = object.isDeck ? object.firstVertex : deckCount + object.firstVertex
            for vertex in first ..< first + object.vertexCount {
                vertices[vertex * stride + 6] = UInt8(truncatingIfNeeded: number)
                vertices[vertex * stride + 7] = UInt8(truncatingIfNeeded: number >> 8)
            }
            for index in tile.indices[object.firstIndex ..< object.firstIndex + object.indexCount] {
                indices.append(UInt32(first + Int(index)))
            }
            if object.castsShadow {
                shadowIndices.append(contentsOf:
                    tile.shadowIndices[object.firstShadowIndex ..< object.firstShadowIndex + object.shadowIndexCount])
            }
            let flags = (object.castsShadow ? RoadTile.castsShadow : 0) + (object.takesShadows ? RoadTile.takesShadows : 0)
            paint += [Float(object.material), Float(object.kind), Float(flags), Float(object.lineCount)]
            paint += [Float(lineBase + object.firstLine * Self.lineRecords),
                      Float(object.markCount),
                      Float(markBase + object.firstMark * Self.markRecords),
                      Float(object.hatchCount)]
            paint += [Float(hatchBase + object.firstHatch * Self.hatchRecords), 0, 0, 0]
        }
        for line in tile.lines {
            let style = tile.styles[Int(line.style)]
            let dash = Float(style.dashCentimetres) / 100
            let gap = Float(style.gapCentimetres) / 100
            paint += [line.v0, line.v1, line.u0, line.u1]
            paint += [line.phase, Float(style.widthMillimetres) / 1000, dash, dash + gap]
            paint += [Float(style.pairMillimetres) / 1000, Float(style.colour), 0, 0]
        }
        for mark in tile.marks {
            let code = UInt32(mark.kind) + 16 * UInt32(mark.detail) + 4096 * UInt32(mark.colour)
            paint += [mark.u, mark.v, sin(mark.turn), cos(mark.turn)]
            paint += [mark.width, mark.length, mark.step, Float(code)]
        }
        for hatch in tile.hatches {
            paint += [hatch.stripe, hatch.stripe + hatch.gap, sin(hatch.turn), cos(hatch.turn)]
            paint += [Float(hatch.colour), Float(hatch.ring.count), 0, 0]
            for point in 0 ..< RoadTile.mostHatchPoints {
                let place = point < hatch.ring.count ? hatch.ring[point] : SIMD2<Float>(0, 0)
                paint += [place.x, place.y]
            }
        }

        var standInIDs: [String] = []
        for object in tile.objects where object.id.hasPrefix(Self.standInPrefix) && standInIDs.contains(object.id) == false {
            standInIDs.append(object.id)
        }

        self.tile = Tile(x: tile.x, y: tile.y, z: tile.zoom)
        self.baseHeight = Float(tile.height(0))
        self.topHeight = Float(tile.height(top))
        self.vertices = vertices
        self.indices = indices
        self.paint = paint
        self.shadowVertices = shadowIndices.isEmpty ? [] : tile.shadowVertices
        self.shadowIndices = shadowIndices
        self.standInIDs = standInIDs
    }
}
