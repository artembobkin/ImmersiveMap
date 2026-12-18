// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
@testable import ImmersiveMap
import Metal
#if canImport(MvtTestSupport)
import MvtTestSupport
#endif
#if canImport(PMTilesTestSupport)
import PMTilesTestSupport
#endif
import XCTest

/// Building tiles made by the test: the features of one, a tile of the GPU
/// with no mesh of its own, and an archive of them on disk for a map to
/// read.
enum BuildingTileFixture {
    /// A building as its tiles spell it, a square of `size` from a corner
    /// in tile units (y down) unless the test gives the ring.
    /// `model` is a name with a letter in it: the tile's writer spells a
    /// string of digits as a number, which names no model.
    static func building(id: UInt64,
                         x: Int32 = 1024,
                         y: Int32 = 1024,
                         size: Int32 = 512,
                         ring: [(Int32, Int32)]? = nil,
                         kind: String = "building",
                         height: Int? = 30,
                         minHeight: Int? = nil,
                         model: String? = nil) -> VectorTileFixture.Feature {
        var properties = ["kind": kind]
        properties["height"] = height.map(String.init)
        properties["min_height"] = minHeight.map(String.init)
        properties["model"] = model
        let square = [(x, y), (x + size, y), (x + size, y + size), (x, y + size)]
        return VectorTileFixture.Feature(id: id, geometry: .polygon(ring: ring ?? square), properties: properties)
    }

    static func tileData(_ features: [VectorTileFixture.Feature]) -> Data {
        VectorTileFixture.layerTile(layerName: "buildings", features: features)
    }

    /// A tile on the GPU, parsed from `features` by the day's style.
    static func tile(_ tile: Tile,
                     features: [VectorTileFixture.Feature] = [building(id: 1)],
                     settings: ImmersiveMapSettings = .day) throws -> BuildingTile {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("Metal device is unavailable")
        }
        let parsed = try XCTUnwrap(BuildingTileParser.forTests(settings: settings).parse(tile: tile, mvtData: tileData(features)))
        return try XCTUnwrap(BuildingTile(parsed: parsed, device: device))
    }

    /// An archive of building tiles in a file of its own, for
    /// `buildingTiles(.archive(_:))`.
    static func writeArchive(_ tiles: [Tile: Data]) throws -> URL {
        var writer = PMTilesArchiveWriter()
        writer.tiles = tiles.map { .init(z: $0.key.z, x: $0.key.x, y: $0.key.y, data: $0.value) }
        writer.tileType = .mvt
        writer.minZoom = 14
        writer.maxZoom = 15
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("buildings-\(UUID().uuidString).pmtiles")
        try writer.serializedData().write(to: url)
        return url
    }
}
