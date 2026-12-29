// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import ModelTileFormat

extension ImmersiveMapLocalTile {
    /// Loads a local street exported by the recipe compiler with "at".
    /// Pass the resulting set to setLocalTiles(buildings:). Unlike a complete
    /// tile replacement, the street leaves the other buildings and models
    /// at those addresses visible. No files are copied to the map cache.
    ///
    ///     let street = try ImmersiveMapLocalTile.generatedBuildings(in: folder)
    ///     await modelTiles.setLocalTiles(buildings: street)
    ///
    /// The directory is the exported .tiles folder. Reads local files only.
    public static func generatedBuildings(in directory: URL) throws -> [ImmersiveMapLocalTile] {
        struct Manifest: Decodable {
            struct Entry: Decodable {
                let path: String
                let bytes: Int
            }
            let tiles: [Entry]
        }
        guard directory.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let folder = directory.resolvingSymlinksInPath().standardizedFileURL
        func read(_ path: String) throws -> Data {
            let url = folder.appendingPathComponent(path).resolvingSymlinksInPath().standardizedFileURL
            guard url.pathComponents.starts(with: folder.pathComponents) else { throw CocoaError(.fileReadInvalidFileName) }
            return try Data(contentsOf: url, options: .mappedIfSafe)
        }
        let manifest = try JSONDecoder().decode(Manifest.self, from: read("manifest.json"))
        var seen: Set<String> = []
        return try manifest.tiles.map { entry in
            let parts = entry.path.split(separator: "/")
            guard parts.count == 5, let z = Int(parts[2]), ModelTileContents.zooms.contains(z),
                  let x = Int(parts[3]), let y = Int(parts[4].dropLast(4)),
                  (0..<(1 << z)).contains(x), (0..<(1 << z)).contains(y),
                  entry.path == "buildings/2/\(z)/\(x)/\(y).mvt", seen.insert(entry.path).inserted
            else { throw ModelTileFormatError.malformed("invalid generated tile path") }
            let bytes = try read(entry.path)
            guard bytes.count == entry.bytes else { throw ModelTileFormatError.truncated }
            let fields = try BuildingTileModels.fields(of: bytes)
            guard let data = fields.models, fields.instances != nil else {
                throw ModelTileFormatError.malformed("missing generated model fields")
            }
            let contents = try CompactModelTile(decoding: data)
            guard contents.tile.z == z, contents.tile.x == x, contents.tile.y == y else {
                throw ModelTileFormatError.malformed("generated tile address mismatch")
            }
            var tile = ImmersiveMapLocalTile(z: z, x: x, y: y, data: bytes)
            tile.addsBuildingModels = true
            return tile
        }
    }
}
