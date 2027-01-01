// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import Metal
import simd
import XCTest

/// How many of a tile's labels the working set takes at a camera zoom, and
/// the set packed from the heads.
final class LabelZoomHeadTests: XCTestCase {
    private let ownerKey = VisibleTile(x: 8, y: 8, z: 15)

    func testTheSetTakesTheZoomReachedAndTheOneAhead() {
        let labels = makeLabels(zooms: [0, 15, 16, 16, 17])
        XCTAssertEqual(count(of: labels, atZoom: 15.2), 2)
        XCTAssertEqual(count(of: labels, atZoom: 15.5), 4)
        XCTAssertEqual(count(of: labels, atZoom: 16.4), 4)
        XCTAssertEqual(count(of: labels, atZoom: 17), 5)
    }

    /// Whatever the set held before, no label the camera has reached is out.
    func testALabelTheCameraHasReachedIsAlwaysTaken() {
        let labels = makeLabels(zooms: [0, 15, 16, 17, 18])
        for zoom in stride(from: Float(14), through: 19, by: 0.05) {
            for held in 0...5 {
                XCTAssertGreaterThanOrEqual(count(of: labels, atZoom: zoom, held: held), labels.count(throughZoom: zoom))
            }
        }
    }

    func testALabelInTheSetLeavesFartherAheadThanItJoins() {
        let labels = makeLabels(zooms: [15, 16])
        XCTAssertEqual(count(of: labels, atZoom: 15.3, held: 1), 1)
        XCTAssertEqual(count(of: labels, atZoom: 15.3, held: 2), 2)
        XCTAssertEqual(count(of: labels, atZoom: 15.1, held: 2), 1)
    }

    func testALitLabelStaysUntilItHasFadedOut() {
        let labels = makeLabels(zooms: [15, 16, 16])
        let head = LabelZoomHead(cameraZoom: 15)
        var asked: [Range<Int>] = []
        XCTAssertEqual(head.count(of: labels, heldCount: 3) { asked.append($0); return true }, 3)
        XCTAssertEqual(asked, [1..<3])
        XCTAssertEqual(head.count(of: labels, heldCount: 3) { _ in false }, 1)
    }

    func testTheCachePacksTheHeadAlone() throws {
        let (cache, entry, allocator) = try makeCache()
        cache.rebuild(sourceEntries: [cut(entry, to: 2)], tileIndexAllocator: allocator)

        XCTAssertEqual(cache.labelKeys, [1, 2])
        XCTAssertEqual(cache.rankOrder, [1, 0], "The labels left out are in no order")
        XCTAssertEqual(cache.rankOrder, BaseLabelRankOrder.sorted(cache.labelRanks))
        XCTAssertEqual(cache.baseLabelsDrawBatches.first?.labelsByStyleRuns.first?.localGlyphVertexCount, 9,
                       "No vertex of a label left out is drawn")
        XCTAssertEqual(cache.run(of: entry), 0..<2)
    }

    /// The labels the tile keeps carry their fades, the rest arrive and leave
    /// as another tile's would.
    func testAChangeOfTheHeadCarriesTheLabelsThatStay() throws {
        let (cache, entry, allocator) = try makeCache()
        cache.rebuild(sourceEntries: [cut(entry, to: 2)], tileIndexAllocator: allocator)

        let grown = cache.rebuild(sourceEntries: [cut(entry, to: 4)], tileIndexAllocator: allocator)
        XCTAssertEqual(grown.moves, [LabelBlockMove(oldStart: 0, newStart: 0, count: 2)])
        XCTAssertEqual(grown.arrivedRuns, [2..<4])
        XCTAssertEqual(grown.departedRuns, [])
        XCTAssertEqual(cache.labelKeys, [1, 2, 3, 4])
        XCTAssertEqual(cache.baseLabelsDrawBatches.first?.labelsByStyleRuns.first?.localGlyphVertexCount, 15)

        let shrunk = cache.rebuild(sourceEntries: [cut(entry, to: 1)], tileIndexAllocator: allocator)
        XCTAssertEqual(shrunk.moves, [LabelBlockMove(oldStart: 0, newStart: 0, count: 1)])
        XCTAssertEqual(shrunk.arrivedRuns, [])
        XCTAssertEqual(shrunk.departedRuns, [1..<4])
    }

    func testAChangeOfTheHeadChangesTheSourceSet() throws {
        let (_, entry, _) = try makeCache()
        XCTAssertNotEqual(BaseLabelSourceEntry.makeHash([cut(entry, to: 1)]),
                          BaseLabelSourceEntry.makeHash([cut(entry, to: 2)]))
    }

    private func count(of labels: TileBuffers.TextLabelSet, atZoom zoom: Float, held: Int = 0) -> Int {
        LabelZoomHead(cameraZoom: zoom).count(of: labels, heldCount: held) { _ in false }
    }

    private func cut(_ entry: BaseLabelSourceEntry, to count: Int) -> BaseLabelSourceEntry {
        var cut = entry
        cut.labelCount = count
        return cut
    }

    /// One tile of four labels whose glyph run holds 6, 3, 0 and 6 vertices
    /// of them.
    private func makeCache() throws -> (BaseLabelCache, BaseLabelSourceEntry, VisibleTileIndexAllocator) {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("Metal device is required for BaseLabelCache test fixture.")
        }
        let vertices = [6, 3, 0, 6].enumerated().flatMap { label, count in
            Array(repeating: LabelVertex(position: .zero, uv: .zero, labelIndex: simd_int1(label)), count: count)
        }
        let buffer = try XCTUnwrap(device.makeBuffer(bytes: vertices,
                                                     length: vertices.count * MemoryLayout<LabelVertex>.stride))
        let run = LabelsByStyleRun(style: LabelTextStyle(key: 1,
                                                         fillColor: .testColor,
                                                         strokeColor: .testColor,
                                                         haloEm: 0,
                                                         sizePoints: 12,
                                                         weight: .bold),
                                   localGlyphVertices: TileBufferView(buffer: buffer, offset: 0, count: vertices.count))
        let labels = makeLabels(zooms: [15, 15, 16, 17], priorities: [3, 1, 0, 2], runs: [run])
        let tile = MetalTile(tile: ownerKey.tile,
                             tileBuffers: try TileBuffersFixtures.makeEmptyTileBuffers(textLabels: labels))
        return (BaseLabelCache(metalDevice: device),
                BaseLabelSourceEntry(ownerKey: ownerKey, metalTile: tile, inOwnSlot: true),
                VisibleTileIndexAllocator(indexedTiles: [ownerKey]))
    }

    private func makeLabels(zooms: [Float],
                            priorities: [Int]? = nil,
                            runs: [LabelsByStyleRun] = []) -> TileBuffers.TextLabelSet {
        let inputs = zooms.enumerated().map { index, zoom in
            TextLabelPlacementInput(pointInput: TilePointInput(uv: .zero, tile: SIMD3<Int32>(8, 8, 15)),
                                    placementMeta: LabelPlacementMeta(key: UInt64(index + 1),
                                                                      sortKey: index,
                                                                      collisionPriority: priorities?[index] ?? index,
                                                                      labelSizePoints: SIMD2<Float>(10, 6),
                                                                      minCameraZoom: zoom))
        }
        return TileBuffers.TextLabelSet(placementInputs: inputs, labelsByStyleRuns: runs, poiIconRuns: [])
    }
}
