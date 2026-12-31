// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import simd
import XCTest

/// The cells a building tile is cut into: their numbers, their masks and
/// the runs a mask draws, and a tile's volumes cut at their edges.
final class BuildingTileCellsTests: XCTestCase {
    private let tile = Tile(x: 1205, y: 1539, z: 12)

    func testTheFarTilesAreCutFinest() {
        XCTAssertEqual((BuildingTile.coarsestZoom...BuildingTile.closerZoom).map(BuildingTileCells.depth(tileZoom:)), [3, 3, 2, 2, 1, 0])
    }

    /// The squares of a depth share the tile's bits between them, and each
    /// square's bits are the ones of the squares in it.
    func testTheMasksOfADepthCutTheTile() {
        for depth in 1...3 {
            var all: UInt64 = 0
            for y in 0..<(1 << depth) {
                for x in 0..<(1 << depth) {
                    let square = Tile(x: tile.x << depth + x, y: tile.y << depth + y, z: tile.z + depth)
                    let mask = BuildingTileCells.mask(of: square, in: tile)
                    XCTAssertEqual(mask.nonzeroBitCount, 64 >> (2 * depth))
                    XCTAssertEqual(all & mask, 0)
                    XCTAssertEqual(mask & ~BuildingTileCells.mask(of: square.findParentTile(atZoom: 13)!, in: tile), 0)
                    all |= mask
                }
            }
            XCTAssertEqual(all, BuildingTileCells.all)
        }
        XCTAssertEqual(BuildingTileCells.mask(of: tile, in: tile), BuildingTileCells.all)
        XCTAssertEqual(BuildingTileCells.mask(of: Tile(x: tile.x * 2 + 2, y: tile.y * 2, z: 13), in: tile), 0, "Another tile's")
        XCTAssertEqual(BuildingTileCells.mask(of: Tile(x: tile.x * 16, y: tile.y * 16, z: 16), in: tile), 0, "Finer than a cell")
    }

    /// The number of a cell, its square and the cell of a point agree.
    func testTheSquareOfACellHoldsItsPoints() {
        for index in 0..<64 {
            let square = BuildingTileCells.square(of: index, depth: 3)
            let middle = (square.minimum + square.maximum) / 2
            XCTAssertEqual(BuildingTileCells.cell(at: SIMD2<Double>(middle / TileCoordinateSpace.tileExtent)), index)
            XCTAssertEqual(BuildingTileCells.cells(depth: 3, minimum: middle, maximum: middle), [index])
        }
        XCTAssertEqual(BuildingTileCells.cell(at: SIMD2(-1, 2)), BuildingTileCells.cell(at: SIMD2(0, 0.99)))
    }

    func testATileDrawsTheCellsItHasWhole() {
        let half = BuildingTileCells.mask(of: 0, depth: 3)
        XCTAssertEqual(BuildingTileCells.whole(half, depth: 3), half)
        XCTAssertEqual(BuildingTileCells.whole(half, depth: 2), 0)
        XCTAssertEqual(BuildingTileCells.covering(half, depth: 2), BuildingTileCells.mask(of: 0, depth: 2))
        XCTAssertEqual(BuildingTileCells.quarters(of: half | 1 << 63), 0b1001)
    }

    func testTheRunsOfAMask() {
        let starts = [0, 6, 6, 18, 30]
        func runs(_ quarters: UInt8) -> [Range<Int>] {
            BuildingTileCells.runs(starts: starts, whole: 0..<30, mask: BuildingTileCells.mask(ofQuarters: quarters))
        }
        XCTAssertEqual(runs(0b1111), [0..<30])
        XCTAssertEqual(runs(0b1001), [0..<6, 18..<30])
        XCTAssertEqual(runs(0b0010), [], "An empty cell")
        XCTAssertEqual(runs(0b0111), [0..<18], "Joined over an empty one")
        XCTAssertEqual(BuildingTileCells.runs(starts: [], whole: 0..<30, mask: BuildingTileCells.all), [0..<30])
        XCTAssertEqual(BuildingTileCells.runs(starts: [], whole: 0..<30, mask: 1), [], "A whole tile draws whole or not at all")
    }

    /// A volume that crosses a cell's edge has a piece in each cell, and
    /// every vertex of a cell's volumes lies in that cell.
    func testATileCutsItsVolumesAtTheCellsEdges() throws {
        let across: [(Int32, Int32)] = [(1536, 512), (2560, 512), (2560, 1000), (1536, 1000)]
        let data = VectorTileFixture.layerTile(layerName: "buildings", features: [
            BuildingTileFixture.building(id: 1, ring: across, height: 30, model: "across")
        ])
        let parser = BuildingTileParser.forTests(settings: .day)
        for (zoom, pieces) in [(12, 2), (14, 2), (15, 2), (16, 1)] {
            let mesh = try XCTUnwrap(parser.parse(tile: Tile(x: 1 << (zoom - 1), y: 1 << (zoom - 2), z: zoom), mvtData: data)).mesh
            let depth = BuildingTileCells.depth(tileZoom: zoom)
            XCTAssertEqual(mesh.modelRanges["across"]?.count, pieces, "Zoom \(zoom)")
            guard depth > 0 else {
                XCTAssertTrue(mesh.cellIndexStarts.isEmpty)
                continue
            }
            let starts = mesh.cellIndexStarts.map(Int.init)
            XCTAssertEqual(starts.count, BuildingTileCells.count(depth: depth) + 1)
            XCTAssertEqual(starts.last, mesh.indices.count)
            XCTAssertTrue(starts.allSatisfy { $0 % 2 == 0 }, "Each cell starts at an even index")
            for cell in 0..<(starts.count - 1) {
                let square = BuildingTileCells.square(of: cell, depth: depth)
                for index in mesh.indices[starts[cell]..<starts[cell + 1]] {
                    let vertex = mesh.vertices[Int(index)]
                    let position = SIMD2<Float>(Float(vertex.positionX), Float(vertex.positionY)) / ExtrudedVertexIn.positionScale
                    let point = TileCoordinateSpace.renderPoint(position)
                    XCTAssertTrue(all(point .>= square.minimum - 1) && all(point .<= square.maximum + 1), "A vertex of cell \(cell) at \(point)")
                }
            }
        }
    }
}
