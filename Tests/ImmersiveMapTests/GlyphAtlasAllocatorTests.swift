// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import XCTest
@testable import ImmersiveMap

final class GlyphAtlasAllocatorTests: XCTestCase {
    func testCellsNeverOverlapAndStayInsideTheSquare() {
        var allocator = GlyphAtlasAllocator(side: 256, maximumSide: 256)
        var cells: [GlyphAtlasAllocator.Cell] = []
        let sizes = [(10, 14), (31, 40), (7, 7), (52, 60), (10, 14), (20, 33)]
        var index = 0
        while let cell = allocator.allocate(width: sizes[index % sizes.count].0,
                                            height: sizes[index % sizes.count].1) {
            cells.append(cell)
            index += 1
        }

        XCTAssertGreaterThan(cells.count, 20)
        for (offset, cell) in cells.enumerated() {
            XCTAssertGreaterThanOrEqual(cell.x, 0)
            XCTAssertLessThanOrEqual(cell.x + cell.width, 256)
            XCTAssertLessThanOrEqual(cell.y + cell.height, 256)
            for other in cells[(offset + 1)...] {
                let apart = cell.x + cell.width <= other.x || other.x + other.width <= cell.x
                    || cell.y + cell.height <= other.y || other.y + other.height <= cell.y
                XCTAssertTrue(apart, "\(cell) and \(other) share texels")
            }
        }
    }

    func testTheTopBandIsNeverGivenOut() {
        var allocator = GlyphAtlasAllocator(side: 64, maximumSide: 64)
        while let cell = allocator.allocate(width: 9, height: 9) {
            XCTAssertGreaterThanOrEqual(cell.y, GlyphAtlasAllocator.granule)
        }
    }

    func testACellLeavesAGutterAroundItsPicture() throws {
        var allocator = GlyphAtlasAllocator(side: 64, maximumSide: 64)
        let cell = try XCTUnwrap(allocator.allocate(width: 12, height: 8))
        XCTAssertGreaterThan(cell.width, 12)
        XCTAssertGreaterThan(cell.height, 8)
    }

    func testAReleasedCellIsTakenByTheNextPictureOfItsSize() throws {
        var allocator = GlyphAtlasAllocator(side: 32, maximumSide: 32)
        var cells: [GlyphAtlasAllocator.Cell] = []
        while let cell = allocator.allocate(width: 10, height: 10) {
            cells.append(cell)
        }
        XCTAssertNil(allocator.allocate(width: 10, height: 10))

        let released = try XCTUnwrap(cells.first)
        allocator.release(released)

        XCTAssertEqual(allocator.allocate(width: 9, height: 11), released)
        XCTAssertNil(allocator.allocate(width: 10, height: 10))
    }

    func testGrowingKeepsThePlacesAndMakesRoom() throws {
        var allocator = GlyphAtlasAllocator(side: 32, maximumSide: 64)
        var before: [GlyphAtlasAllocator.Cell] = []
        while let cell = allocator.allocate(width: 10, height: 10) {
            before.append(cell)
        }

        XCTAssertTrue(allocator.grow())
        XCTAssertEqual(allocator.side, 64)
        let after = try XCTUnwrap(allocator.allocate(width: 10, height: 10))
        XCTAssertFalse(before.contains(after))
        XCTAssertFalse(allocator.grow(), "The square stops at its largest side")
    }

    func testAPictureLargerThanTheSquareHasNoCell() {
        var allocator = GlyphAtlasAllocator(side: 32, maximumSide: 32)
        XCTAssertNil(allocator.allocate(width: 40, height: 8))
        XCTAssertNil(allocator.allocate(width: 8, height: 40))
        XCTAssertNil(allocator.allocate(width: 0, height: 8))
    }
}
