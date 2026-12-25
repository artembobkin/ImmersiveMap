// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import ModelTileFormat
import ModelTileFormatTestSupport
import simd
import XCTest

/// The reader of version 7 of the model tile: what the core wrote comes
/// back as the core reads it, and bytes that are not a tile are refused,
/// never drawn.
final class CompactModelTileTests: XCTestCase {
    private typealias Fixture = CompactModelTileFixture

    private func assertRefused(_ tile: Data,
                               _ reason: String,
                               file: StaticString = #filePath,
                               line: UInt = #line) {
        XCTAssertThrowsError(try CompactModelTile(decoding: tile), file: file, line: line) { error in
            guard case .malformed(let message) = error as? ModelTileFormatError else {
                return XCTFail("expected a malformed tile, got \(error)", file: file, line: line)
            }
            XCTAssertTrue(message.contains(reason), "\(message) does not say \(reason)", file: file, line: line)
        }
    }

    /// The tile with one byte of its first model's piece changed.
    private func tile(changing offset: Int, to value: UInt8) -> Data {
        var tile = Fixture.tile
        tile[CompactModelTile.headerByteCount + offset] = value
        return tile
    }

    func testATileOfTheCoreReadsAsTheCoreReadsIt() throws {
        let tile = try CompactModelTile(decoding: Fixture.tile)

        XCTAssertEqual([tile.zoom, tile.x, tile.y], [14, 9904, 5121])
        XCTAssertEqual(tile.boundsMinimum, SIMD3(0, 0, 0))
        XCTAssertEqual(tile.boundsMaximum, SIMD3(110, 5, 20))
        XCTAssertEqual(Data(tile.vertices), Fixture.vertices)
        XCTAssertEqual(tile.indices, Fixture.indices)
        XCTAssertEqual(tile.models.map(\.id), ["west", "east"])
        XCTAssertEqual(tile.models.map { [$0.firstVertex, $0.vertexCount, $0.firstIndex, $0.indexCount] },
                       [[0, 7, 0, 9], [7, 7, 9, 9]])
        let east = tile.models[1]
        XCTAssertEqual(east.latitude, 55.75)
        XCTAssertEqual(east.longitude, 37.62)
        XCTAssertEqual(east.altitudeMeters, 1.5)
        XCTAssertEqual(east.replacedBuildings, [.init(element: .way(77), mapTileZoom: 15)])
        XCTAssertEqual(east.boundsMinimum, SIMD3(100, 0, 0))
        XCTAssertEqual(east.boundsMaximum, SIMD3(110, 5, 20))
        XCTAssertEqual(tile.positionMatrix * SIMD4<Float>(1, 1, 1, 1), SIMD4<Float>(110, 5, 20, 1))
    }

    func testTheVersionTellsTheTwoFormatsApart() {
        XCTAssertEqual(ModelTileContents.formatVersion(of: Fixture.tile), CompactModelTile.version)
        XCTAssertEqual(ModelTileContents.formatVersion(of: ModelTileFixture().serialized()), ModelTileContents.version)
        XCTAssertNil(ModelTileContents.formatVersion(of: Data("IMMT".utf8)))
        XCTAssertNil(ModelTileContents.formatVersion(of: Data(repeating: 7, count: 64)))
        XCTAssertThrowsError(try CompactModelTile(decoding: ModelTileFixture().serialized())) { error in
            XCTAssertEqual(error as? ModelTileFormatError, .unsupportedVersion(6))
        }
        XCTAssertThrowsError(try CompactModelTile(decoding: Data(repeating: 7, count: 64))) { error in
            XCTAssertEqual(error as? ModelTileFormatError, .badMagic)
        }
    }

    func testATileOfNoModelsIsEmpty() throws {
        var tile = Fixture.tile.prefix(CompactModelTile.headerByteCount)
        tile[20] = 0
        let decoded = try CompactModelTile(decoding: tile)
        XCTAssertTrue(decoded.models.isEmpty && decoded.vertices.isEmpty && decoded.indices.isEmpty)
        XCTAssertEqual(decoded.boundsMaximum, .zero)
    }

    func testATileCutAnywhereIsRefused() {
        for count in 0..<Fixture.tile.count {
            XCTAssertThrowsError(try CompactModelTile(decoding: Fixture.tile.prefix(count)), "cut to \(count)")
        }
        assertRefused(Fixture.tile + [0], "bytes follow the tile's last model")
    }

    /// Any byte changed is another tile or an error, and an index never
    /// names a vertex past its model's, nor a vertex a light there is not.
    func testNoByteMakesItReadPastItsVertices() {
        for offset in 0..<Fixture.tile.count {
            for value: UInt8 in [0, 1, 127, 128, 255] {
                var changed = Fixture.tile
                changed[offset] = value
                guard let tile = try? CompactModelTile(decoding: changed) else { continue }
                for model in tile.models {
                    let indices = tile.indices[model.firstIndex..<(model.firstIndex + model.indexCount)]
                    XCTAssertTrue(indices.allSatisfy { Int($0) < model.vertexCount }, "byte \(offset) as \(value)")
                }
                let lights = stride(from: CompactModelTile.lightOffset, to: tile.vertices.count,
                                    by: CompactModelTile.vertexStride).map { tile.vertices[$0] }
                XCTAssertTrue(lights.allSatisfy { $0 < CompactModelTile.lightCount || $0 == CompactModelTile.unlit })
            }
        }
    }

    func testWhatIsWrongIsNamed() {
        let columns = Fixture.vertexColumnsOffset
        let count = Fixture.vertexCount
        // The tile's own word for where it lies.
        var elsewhere = Fixture.tile
        elsewhere[8] = 25
        assertRefused(elsewhere, "outside its zoom")
        assertRefused(tile(changing: 0, to: 63), "shorter than its header")
        // The top byte of the latitude, of the vertex and the index counts.
        assertRefused(tile(changing: 11, to: 0x7F), "placement is not a number")
        assertRefused(tile(changing: 50, to: 1), "counts are not a model's")
        assertRefused(tile(changing: 52, to: 8), "counts are not a model's")
        assertRefused(tile(changing: 64, to: 0xFF), "id is not text")
        // The kind of the replaced building's element, and its zoom.
        assertRefused(tile(changing: 68 + 7, to: 0x40), "an unknown kind")
        assertRefused(tile(changing: 68 + 8, to: 25), "a zoom no map tile has")
        // The first vertex's colour and light, zigzag coded.
        assertRefused(tile(changing: columns + 8 * count, to: 4), "a colour there is not")
        assertRefused(tile(changing: columns + 10 * count, to: 48), "a light there is not")
        // The first index can only name the first vertex.
        assertRefused(tile(changing: columns + 11 * count, to: 1), "a vertex there is not")
    }

    func testASliceOfALargerBufferDecodes() throws {
        let buffer = Data(repeating: 0xAA, count: 101) + Fixture.tile
        XCTAssertEqual(ModelTileContents.formatVersion(of: buffer[101...]), CompactModelTile.version)
        XCTAssertEqual(try CompactModelTile(decoding: buffer[101...]), try CompactModelTile(decoding: Fixture.tile))
    }
}
