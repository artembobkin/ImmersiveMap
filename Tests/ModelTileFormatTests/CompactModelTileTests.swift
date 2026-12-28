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

    func testAModelThatStandsInForNoBuildingCastsByItsShadowMesh() throws {
        let tile = try CompactModelTile(decoding: Fixture.shadowTile)

        XCTAssertEqual(tile.models.map(\.id), ["house", "bridge", "statue"])
        // A piece with an empty list of replaced buildings is a model as
        // any other.
        XCTAssertEqual(tile.models.map(\.replacedBuildings.count), [1, 0, 0])
        XCTAssertEqual(tile.boundsMaximum, SIMD3(410, 5, 40))
        XCTAssertEqual(tile.models[1].boundsMaximum, SIMD3(230, 5, 40), "the box holds the shadow mesh")
        // The house casts nothing itself, the bridge by the mesh it
        // carries, and the statue, whose shadow mesh is empty, by the mesh
        // it is drawn by.
        XCTAssertEqual(tile.models.map { [$0.firstShadowIndex, $0.shadowIndexCount] }, [[0, 0], [0, 6], [6, 9]])
        XCTAssertEqual(Data(tile.shadowVertices), Fixture.shadowVertices)
        XCTAssertEqual(tile.shadowIndices, Fixture.shadowIndices)
        // What is drawn is as it was.
        XCTAssertEqual(tile.models.map { [$0.firstVertex, $0.vertexCount, $0.firstIndex, $0.indexCount] },
                       [[0, 7, 0, 9], [7, 7, 9, 9], [14, 7, 18, 9]])
        let statue = tile.models[2]
        for index in 0..<statue.indexCount {
            let drawn = Int(tile.indices[statue.firstIndex + index]) * CompactModelTile.vertexStride
            let cast = Int(tile.shadowIndices[statue.firstShadowIndex + index]) * CompactModelTile.shadowVertexStride
            XCTAssertEqual(tile.vertices[drawn..<(drawn + 6)].map { $0 }, tile.shadowVertices[cast..<(cast + 6)].map { $0 })
        }
    }

    func testATileWithNoShadowMeshCastsNone() throws {
        let tile = try CompactModelTile(decoding: Fixture.tile)

        XCTAssertTrue(tile.shadowVertices.isEmpty)
        XCTAssertTrue(tile.shadowIndices.isEmpty)
        XCTAssertEqual(tile.models.map { [$0.firstShadowIndex, $0.shadowIndexCount] }, [[0, 0], [0, 0]])
    }

    func testAShadowMeshThatIsNotOneIsRefused() {
        let mesh = Fixture.shadowPieceOffset + Fixture.shadowMeshOffset
        // Five indices are not whole triangles.
        var tile = Fixture.shadowTile
        tile[mesh + 4] = 5
        assertRefused(tile, "its shadow's counts are not a mesh's")
        // The first index of a mesh names its first vertex, and none before it.
        tile = Fixture.shadowTile
        tile[mesh + 8 + 3 * 6] = 1
        assertRefused(tile, "an index names a vertex there is not")
        // A piece that says it has a shadow mesh and ends before it.
        tile = Fixture.tile
        tile[CompactModelTile.headerByteCount + 59] |= 0x40
        XCTAssertThrowsError(try CompactModelTile(decoding: tile)) { error in
            XCTAssertEqual(error as? ModelTileFormatError, .truncated)
        }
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
                    let own = model.firstVertex..<(model.firstVertex + model.vertexCount)
                    XCTAssertTrue(indices.allSatisfy { own.contains(Int($0)) }, "byte \(offset) as \(value)")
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

    /// The grid over a tile is the core's: its cells by the tile's zoom,
    /// along the core's curve, every index in one of them.
    func testTheModelsLieInTheCellsOfTheTilesGrid() throws {
        XCTAssertEqual([13, 14, 15, 16, 20].map(CompactModelTile.cellsPerSide(zoom:)), [8, 4, 2, 2, 2])
        XCTAssertEqual([(0, 0), (1, 0), (0, 1), (1, 1), (2, 0), (3, 0), (3, 3)].map {
            CompactModelTile.cellOrder(column: $0.0, row: $0.1)
        }, [0, 1, 2, 3, 4, 5, 15])

        // A model lies in the cell of its origin: the middle of the tile
        // 14/9904/5121, and a place in its north-west corner.
        XCTAssertEqual(CompactModelTile.cellOfOrigin(latitude: 55.7602, longitude: 37.6186, zoom: 14, x: 9904, y: 5121), 8)
        XCTAssertEqual(CompactModelTile.cellOfOrigin(latitude: 55.76298, longitude: 37.61938, zoom: 14, x: 9904, y: 5121),
                       CompactModelTile.cellOrder(column: 0, row: 3))
        // The fixture's origin is just south of its tile: the nearest cell.
        let tile = try CompactModelTile(decoding: Fixture.shadowTile)
        XCTAssertEqual(tile.cellsPerSide, 4)
        XCTAssertEqual(tile.cells.count, 16)
        XCTAssertEqual([tile.cells[0].firstIndex, tile.cells[0].indexCount], [0, 27])
        XCTAssertEqual([tile.cells[0].boundsMinimum, tile.cells[0].boundsMaximum], [SIMD3(0, 0, 0), SIMD3(410, 5, 40)])
        XCTAssertTrue(tile.cells.dropFirst().allSatisfy { $0.firstIndex == 27 && $0.indexCount == 0 })
        // A vertex says how tall its model is: the house 7 metres, the bridge 13.
        let height = { (vertex: Int) in tile.vertices[vertex * CompactModelTile.vertexStride + CompactModelTile.heightOffset] }
        XCTAssertEqual([0, 6, 7, 13, 14].map(height), [7, 7, 13, 13, 7])
    }

    /// A wall's drawn windows come back as the core reads them, beside a
    /// piece that has none of their columns.
    func testAWallWithDrawnWindowsReadsBesideAPieceWithoutThem() throws {
        let tile = try CompactModelTile(decoding: Fixture.windowedTile)

        XCTAssertEqual(CompactModelTile.vertexStride, 24)
        XCTAssertEqual(Data(tile.vertices), Fixture.windowedVertices)
        XCTAssertEqual(tile.indices, Fixture.indices)
        XCTAssertEqual(tile.models.map(\.id), ["plain", "walled"])
        XCTAssertEqual(tile.models.map { [$0.firstVertex, $0.vertexCount, $0.firstIndex, $0.indexCount] },
                       [[0, 7, 0, 9], [7, 7, 9, 9]])

        struct Windows: Equatable {
            var light: UInt8
            var wall: [UInt16]
            var window: UInt8
            var glass: [UInt8]
        }
        func windows(_ vertex: Int) -> Windows {
            let at = vertex * CompactModelTile.vertexStride
            func short(_ offset: Int) -> UInt16 {
                UInt16(tile.vertices[at + offset]) | UInt16(tile.vertices[at + offset + 1]) << 8
            }
            return Windows(light: tile.vertices[at + CompactModelTile.lightOffset],
                           wall: [short(CompactModelTile.wallOffset), short(CompactModelTile.wallOffset + 2)],
                           window: tile.vertices[at + CompactModelTile.windowOffset],
                           glass: Array(tile.vertices[(at + CompactModelTile.glassOffset)..<(at + CompactModelTile.glassOffset + 3)]))
        }
        func none(light: UInt8) -> Windows {
            Windows(light: light, wall: [0, 0], window: 0, glass: [0, 0, 0])
        }
        // The plain model's vertices have no windows.
        XCTAssertEqual((0..<4).map(windows), Array(repeating: none(light: CompactModelTile.unlit), count: 4))
        XCTAssertEqual((4..<7).map(windows), Array(repeating: none(light: 3), count: 3))
        // The wall's two triangles, corner by corner.
        let corners = tile.indices[9..<15].map { windows(Int($0)) }
        XCTAssertEqual(corners, [[64, 0], [1344, 0], [1344, 768], [64, 0], [1344, 768], [64, 768]].map {
            Windows(light: 2, wall: $0, window: Fixture.windowedWindow, glass: Fixture.windowedGlass)
        })
        // The other face of the model has none.
        XCTAssertEqual(tile.indices[15..<18].map { windows(Int($0)) },
                       Array(repeating: none(light: 3), count: 3))
    }

    /// The mark of the windows' columns is the top bit of the colour count,
    /// and the count is the rest of it.
    func testTheWindowsColumnsAreCountedByTheirMark() throws {
        let piece = CompactModelTile.headerByteCount + Fixture.windowedPieceOffset - 24
        let columns = piece + Fixture.windowedVertexColumnsOffset
        let count = Fixture.vertexCount
        XCTAssertEqual([Fixture.windowedTile[piece + 58], Fixture.windowedTile[piece + 59]], [2, 0x80])
        XCTAssertEqual(CompactModelTile.windowsFlag, 0x8000)
        XCTAssertEqual(CompactModelTile.packedWindowedVertexByteCount - CompactModelTile.packedVertexByteCount, 8)

        // Without its mark the piece is eight bytes a vertex too long, and
        // a plain piece with the mark too short.
        var unmarked = Fixture.windowedTile
        unmarked[piece + 59] = 0
        assertRefused(unmarked, "bytes follow its indices")
        var marked = Fixture.tile
        marked[CompactModelTile.headerByteCount + 59] = 0x80
        XCTAssertThrowsError(try CompactModelTile(decoding: marked))

        // The colours are still counted under the mark.
        var colours = Fixture.windowedTile
        colours[piece + 59] = 0x81
        assertRefused(colours, "counts are not a model's")
        var colour = Fixture.windowedTile
        colour[columns + 8 * count] = 4
        assertRefused(colour, "a colour there is not")
        var light = Fixture.windowedTile
        light[columns + 10 * count] = 48
        assertRefused(light, "a light there is not")
        // The first index follows the nineteen columns.
        var index = Fixture.windowedTile
        index[columns + 19 * count] = 1
        assertRefused(index, "a vertex there is not")

        for cut in 0..<Fixture.windowedTile.count {
            XCTAssertThrowsError(try CompactModelTile(decoding: Fixture.windowedTile.prefix(cut)), "cut to \(cut)")
        }
    }

    func testASliceOfALargerBufferDecodes() throws {
        let buffer = Data(repeating: 0xAA, count: 101) + Fixture.tile
        XCTAssertEqual(ModelTileContents.formatVersion(of: buffer[101...]), CompactModelTile.version)
        XCTAssertEqual(try CompactModelTile(decoding: buffer[101...]), try CompactModelTile(decoding: Fixture.tile))
    }
}
