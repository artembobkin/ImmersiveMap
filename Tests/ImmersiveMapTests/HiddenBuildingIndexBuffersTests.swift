// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import Metal
import XCTest

/// The working index buffer a tile's buildings draw from while models
/// stand in for some of them: a copy of the tile's indices without the
/// hidden buildings, drawn in one call, built when the hidden buildings
/// change and kept for the tile's life.
final class HiddenBuildingIndexBuffersTests: XCTestCase {
    /// A tile of three buildings, the first naming model 1, the second
    /// model 2 and the third model 3.
    private func makeTile() throws -> BuildingTile {
        try BuildingTileFixture.tile(Tile(x: 9904, y: 5121, z: 15), features: (1...3).map {
            BuildingTileFixture.building(id: UInt64($0), x: Int32($0) * 1000, model: "model-\($0)")
        })
    }

    /// What the tile draws from with the buildings of `models` hidden, as a
    /// frame asks: the drawn models first, then the tile.
    private func indices(_ buffers: HiddenBuildingIndexBuffers,
                         _ tile: BuildingTile,
                         hiding models: Set<String>) -> HiddenBuildingIndexBuffers.Indices {
        buffers.update(hidingModels: models)
        return buffers.indices(of: tile)
    }

    /// The tile's own indices of the buildings of `models`, in order.
    private func own(_ tile: BuildingTile, _ models: [String]) throws -> [UInt16] {
        XCTAssertEqual(tile.indexType, .uint16)
        let pointer = (tile.indices.buffer.contents() + tile.indices.offset).assumingMemoryBound(to: UInt16.self)
        return try models.flatMap { try XCTUnwrap(tile.modelRanges[$0]) }
            .sorted { $0.lowerBound < $1.lowerBound }
            .flatMap { range in range.map { pointer[$0] } }
    }

    private func contents(_ indices: HiddenBuildingIndexBuffers.Indices,
                          file: StaticString = #filePath,
                          line: UInt = #line) throws -> (buffer: MTLBuffer, indices: [UInt16]) {
        guard case .working(let buffer, let indexCount, _) = indices else {
            XCTFail("expected a working buffer, got \(indices)", file: file, line: line)
            throw XCTSkip("no working buffer")
        }
        let pointer = buffer.contents().bindMemory(to: UInt16.self, capacity: indexCount)
        return (buffer, Array(UnsafeBufferPointer(start: pointer, count: indexCount)))
    }

    func testTheRunsAreCopiedOneAfterAnother() {
        let source: [UInt32] = Array(100..<112)
        var destination = [UInt32](repeating: 0, count: 6)
        source.withUnsafeBytes { sourceBytes in
            destination.withUnsafeMutableBytes { destinationBytes in
                HiddenBuildingIndexBuffers.copy(runs: [0..<2, 5..<8, 11..<12],
                                                indexByteCount: 4,
                                                from: sourceBytes.baseAddress!,
                                                to: destinationBytes.baseAddress!)
            }
        }
        XCTAssertEqual(destination, [100, 101, 105, 106, 107, 111])
    }

    func testNothingHiddenDrawsTheTilesOwnBuffer() throws {
        let tile = try makeTile()
        let buffers = HiddenBuildingIndexBuffers()

        guard case .whole = indices(buffers, tile, hiding: []) else {
            return XCTFail("with nothing hidden the tile draws whole")
        }
        guard case .whole = indices(buffers, tile, hiding: ["model-77"]) else {
            return XCTFail("a building of another tile changes nothing here")
        }
    }

    /// The working buffer holds the tile's indices without the hidden
    /// building's.
    func testAHiddenBuildingIsLeftOutOfTheWorkingBuffer() throws {
        let tile = try makeTile()
        let buffers = HiddenBuildingIndexBuffers()

        XCTAssertEqual(try contents(indices(buffers, tile, hiding: ["model-2"])).indices, try own(tile, ["model-1", "model-3"]))
        XCTAssertEqual(try contents(indices(buffers, tile, hiding: ["model-1", "model-3"])).indices, try own(tile, ["model-2"]))
    }

    func testATileWithEveryBuildingHiddenDrawsNothing() throws {
        let tile = try makeTile()
        guard case .none = indices(HiddenBuildingIndexBuffers(), tile, hiding: ["model-1", "model-2", "model-3"]) else {
            return XCTFail("every building is hidden")
        }
    }

    /// The buffer is built once and answers every frame after, in the world
    /// pass and in the shadow casters alike.
    func testTheWorkingBufferIsBuiltOnce() throws {
        let tile = try makeTile()
        let buffers = HiddenBuildingIndexBuffers()

        let first = try contents(indices(buffers, tile, hiding: ["model-2"])).buffer
        let second = try contents(indices(buffers, tile, hiding: ["model-2"])).buffer
        XCTAssertTrue(first === second)
    }

    /// The models gone (the camera has pulled back, or their tile was
    /// released), the tile draws its own buffer again, with every building.
    /// The working buffer waits, and the models' return costs nothing.
    func testTheWorkingBufferWaitsWhileNothingIsHidden() throws {
        let tile = try makeTile()
        let buffers = HiddenBuildingIndexBuffers()

        let first = try contents(indices(buffers, tile, hiding: ["model-2"])).buffer
        guard case .whole = indices(buffers, tile, hiding: []) else {
            return XCTFail("with nothing hidden the tile draws whole")
        }
        let afterReturn = try contents(indices(buffers, tile, hiding: ["model-2"])).buffer
        XCTAssertTrue(first === afterReturn)
    }

    /// Another tile of models loading changes the hidden set, and most map
    /// tiles hold none of its buildings: their working buffers stand.
    func testAChangeElsewhereKeepsTheWorkingBuffer() throws {
        let tile = try makeTile()
        let buffers = HiddenBuildingIndexBuffers()

        let first = try contents(indices(buffers, tile, hiding: ["model-2"])).buffer
        let afterChange = try contents(indices(buffers, tile, hiding: ["model-2", "model-500", "model-600"])).buffer
        XCTAssertTrue(first === afterChange)

        let rebuilt = try contents(indices(buffers, tile, hiding: ["model-2", "model-3", "model-500"]))
        XCTAssertFalse(rebuilt.buffer === first, "a change in this tile's buildings builds the buffer again")
        XCTAssertEqual(rebuilt.indices, try own(tile, ["model-1"]))
    }

    /// A released tile's entry never answers for a later tile, even one
    /// that took its address: the entry is checked against the tile itself.
    func testEachTileHasItsOwnWorkingBuffer() throws {
        let buffers = HiddenBuildingIndexBuffers()
        let first = try makeTile()
        let second = try makeTile()

        let firstBuffer = try contents(indices(buffers, first, hiding: ["model-2"])).buffer
        let secondBuffer = try contents(indices(buffers, second, hiding: ["model-2"])).buffer
        XCTAssertFalse(firstBuffer === secondBuffer)
    }
}
