// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import ModelTileFormat
import ModelTileFormatTestSupport
import simd
import XCTest

final class MeshVisibilityTests: XCTestCase {
    private let clip = MeshClip(matrix_identity_float4x4)

    func testOnlySidePlanesRejectABox() {
        XCTAssertTrue(clip.intersects(minimum: SIMD3(1, 0, -50), maximum: SIMD3(3, 1, -20)))
        XCTAssertTrue(clip.intersects(minimum: SIMD3(-2, -2, 10), maximum: SIMD3(2, 2, 20)))
        XCTAssertFalse(clip.intersects(minimum: SIMD3(-3, 0, 0), maximum: SIMD3(-2, 1, 1)))
        XCTAssertFalse(clip.intersects(minimum: SIMD3(0, 2, 0), maximum: SIMD3(1, 4, 1)))

        var projection = matrix_identity_float4x4
        projection.columns.2.w = -1
        let view = MeshClip(projection)
        XCTAssertTrue(view.intersects(minimum: SIMD3(2, 0, -2), maximum: SIMD3(3, 1, 4)))
        XCTAssertFalse(view.intersects(minimum: SIMD3(2, 0, 1), maximum: SIMD3(3, 1, 4)))
    }

    func testRunsIntersectTheSelectedQuarterAndMergeNeighbours() {
        let blocks = [false, true, true, false, true].enumerated().map { i, visible in
            let x: Float = visible ? 0 : 2
            return MeshVisibility.Block(end: (i + 1) * 12,
                                        minimum: SIMD3(x, 0, 0), maximum: SIMD3(x + 1, 1, 1))
        }
        func runs(_ range: Range<Int>, _ table: [MeshVisibility.Block]) -> [Range<Int>] {
            var result: [Range<Int>] = []
            MeshVisibility(table).forEachRun(in: range, clip: clip) { result.append($0) }
            return result
        }
        XCTAssertEqual(runs(0..<60, blocks), [12..<36, 48..<60])
        XCTAssertEqual(runs(18..<54, blocks), [18..<36, 48..<54])
        XCTAssertEqual(runs(36..<48, blocks), [])
        XCTAssertEqual(runs(0..<0, blocks), [])
        XCTAssertEqual(runs(12..<36, []), [12..<36])
    }

    func testModelRangesInVertexSpaceOrTheWholeTileOnAGap() throws {
        var fixture = ModelTileFixture()
        fixture.models = [.init(id: "one")]
        var contents = try ModelTileContents(decoding: fixture.serialized())
        contents.boundsMinimum = SIMD3(200, -10, 4)
        contents.boundsMaximum = SIMD3(300, 10, 4)
        contents.models[0].boundsMinimum = SIMD3(225, -10, 4)
        contents.models[0].boundsMaximum = SIMD3(250, 10, 4)
        let blocks = ModelTileMesh.visibility(of: contents).blocks
        let block = try XCTUnwrap(blocks.first)
        XCTAssertEqual(block.end, contents.indexCount)
        XCTAssertLessThan(block.minimum.x, 0.25)
        XCTAssertGreaterThan(block.maximum.x, 0.5)
        XCTAssertEqual(block.maximum.x, 0.5, accuracy: 0.0001)
        XCTAssertLessThan(block.minimum.z, 0)
        XCTAssertGreaterThan(block.maximum.z, 0)
        contents.models[0].firstIndex = 3
        XCTAssertTrue(ModelTileMesh.visibility(of: contents).blocks.isEmpty)
        contents.models[0].firstIndex = 0
        contents.indexCount += 3
        XCTAssertTrue(ModelTileMesh.visibility(of: contents).blocks.isEmpty)
    }

    func testBuildingBlocksPreserveQuartersPaddingAndOverlappingOrder() {
        var indices: [UInt32] = []
        var volumes: [BuildingDrawBlocks.Volume] = []
        func volume(_ value: UInt32, _ count: Int, _ x: Float, _ width: Float = 2) {
            let start = indices.count
            indices += Array(repeating: value, count: count)
            volumes.append(.init(indices: start..<indices.count, minimum: SIMD3(x, 0, 0),
                                 maximum: SIMD3(x + width, 5, 20)))
        }
        volume(1, 1539, 1600)
        volume(2, 1539, 0)
        volume(3, 3, 1500, 110)
        indices += [0, 0, 0]
        let second = indices.count
        volume(4, 1536, 40)
        let count = UInt32(indices.count)
        let before = indices
        let starts: [UInt32] = [0, UInt32(second), UInt32(second), count, count]
        let visibility = BuildingDrawBlocks.pack(volumes, quarterStarts: starts, indices: &indices)
        XCTAssertEqual(indices.first, 2)
        XCTAssertEqual(indices[1539], 1)
        XCTAssertEqual(Array(indices[(second - 6)..<second]), [3, 3, 3, 0, 0, 0])
        XCTAssertEqual(indices[second...], before[second...])
        XCTAssertEqual(visibility.blocks.map(\.end), [3078, second, Int(count)])
        XCTAssertTrue(visibility.blocks.allSatisfy { $0.end.isMultiple(of: 2) })
        var incomplete = before
        let fallback = BuildingDrawBlocks.pack(Array(volumes.dropFirst()), quarterStarts: starts, indices: &incomplete)
        XCTAssertTrue(fallback.blocks.isEmpty)
        XCTAssertEqual(before, incomplete)
    }

    func testTreeSelectionKeepsPrioritySpeciesAndOffscreenShadows() {
        let view = TreeVisibility(projection: matrix_identity_float4x4, lightDirection: SIMD3(1, 0, 0.2))
        var source = [Float(0), 0.25, 3, 10, 0.75].map {
            TreeInstance(position: SIMD2($0, 0), height: 0.5, rotation: 0, tint: 0)
        }
        source[1].packed = 1
        var result: [TreeInstance] = []
        source.withUnsafeBufferPointer { trees in
            let a = view.append(trees, ranges: [0..<4], share: .side0, reach: 1, into: &result)
            let b = view.append(trees, ranges: [0..<2, 2..<4], share: .side1, reach: 1, into: &result)
            XCTAssertEqual(a, 0..<2)
            XCTAssertEqual(b, 2..<3)
        }
        XCTAssertEqual(result, [source[0], source[2], source[1]])
    }
}
