// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// The models of a place inside the building tile of the place: one tile
/// and one request for the buildings and the models that stand in for
/// them. The reader of ImmersiveMapCore's `model_tile::building_tile`,
/// whose comment is the reference.
///
/// A building tile is a Mapbox Vector Tile, a protobuf message of repeated
/// layers. The models ride in it as one more field of that message,
/// `field`, of the numbers the vector tile's specification leaves to
/// extensions (16 to 8191): its bytes are a model tile of version 7 whole
/// (`CompactModelTile`), of the same zoom, x and y. A reader of vector
/// tiles that knows nothing of the field passes over it, so the buildings
/// are read out of the whole tile, and a tile with no models is the
/// building tile as it was.
///
/// A building that names a model the same tile carries is not drawn as a
/// box: its model is there to draw. One that names a model the tile does
/// not carry, a zoom the model has no piece for, is a box like any other.
public enum BuildingTileModels {
    /// The field of the vector tile's message the models are in,
    /// length-delimited.
    public static let field: UInt64 = 16

    /// Optional prototype and placement data for the pieces of field 16.
    public static let instanceField: UInt64 = 17

    /// The model tile a building tile carries, nil for a tile with none.
    /// The last one, if the tile has the field more than once, as protobuf
    /// reads a field said twice.
    public static func models(of tile: Data) throws -> Data? {
        try fields(of: tile).models
    }

    /// Read both model fields in one pass, whichever order they arrive in.
    public static func fields(of tile: Data) throws -> (models: Data?, instances: Data?) {
        var models: Data?
        var instances: Data?
        var offset = tile.startIndex
        while offset < tile.endIndex {
            let key = try varint(tile, &offset)
            let content = try skip(key: key, in: tile, &offset)
            if key >> 3 == field {
                guard key & 7 == 2 else {
                    throw ModelTileFormatError.malformed("the building tile's models are not bytes")
                }
                models = content.isEmpty ? nil : tile.subdata(in: content)
            } else if key >> 3 == instanceField && key & 7 == 2 {
                instances = content.isEmpty ? nil : tile.subdata(in: content)
            }
        }
        return (models, instances)
    }

    /// What of a tile is the buildings': its layers named `layer` and the
    /// fields of the models, byte for byte and in their order. A map tile
    /// that carries its buildings among its other layers holds a building
    /// tile whole, and this is that tile, empty for one with none.
    package static func buildingTile(in tile: Data, layer name: String) throws -> Data {
        var part = Data()
        var offset = tile.startIndex
        while offset < tile.endIndex {
            let start = offset
            let key = try varint(tile, &offset)
            let content = try skip(key: key, in: tile, &offset)
            let isKept: Bool
            switch (key >> 3, key & 7) {
            case (field, 2), (instanceField, 2):
                isKept = content.isEmpty == false
            case (layerField, 2):
                isKept = try layerName(tile[content]) == name
            default:
                isKept = false
            }
            if isKept {
                part.append(tile[start..<offset])
            }
        }
        return part
    }

    /// The vector tile's field of its layers, and the layer's of its name.
    private static let layerField: UInt64 = 3
    private static let layerNameField: UInt64 = 1

    private static func layerName(_ layer: Data) throws -> String? {
        var offset = layer.startIndex
        while offset < layer.endIndex {
            let key = try varint(layer, &offset)
            let content = try skip(key: key, in: layer, &offset)
            if key >> 3 == layerNameField, key & 7 == 2 {
                return String(decoding: layer[content], as: UTF8.self)
            }
        }
        return nil
    }

    /// Goes past the value of a field and says where its bytes are.
    private static func skip(key: UInt64, in data: Data, _ offset: inout Data.Index) throws -> Range<Data.Index> {
        let length: Int
        switch key & 7 {
        case 0:
            let start = offset
            _ = try varint(data, &offset)
            return start..<offset
        case 1:
            length = 8
        case 5:
            length = 4
        case 2:
            guard let count = Int(exactly: try varint(data, &offset)) else { throw ModelTileFormatError.truncated }
            length = count
        default:
            throw ModelTileFormatError.malformed("the building tile has a field of an unknown wire type")
        }
        guard length <= data.endIndex - offset else { throw ModelTileFormatError.truncated }
        defer { offset += length }
        return offset..<(offset + length)
    }

    private static func varint(_ data: Data, _ offset: inout Data.Index) throws -> UInt64 {
        var value: UInt64 = 0
        for shift in stride(from: UInt64(0), to: 64, by: 7) {
            guard offset < data.endIndex else { throw ModelTileFormatError.truncated }
            let byte = data[offset]
            offset += 1
            value |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return value }
        }
        throw ModelTileFormatError.malformed("the building tile has a number longer than ten bytes")
    }
}
