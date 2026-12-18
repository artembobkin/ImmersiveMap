// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import Metal
import XCTest

/// The trees a frame leaves out: the ones under the roofs it draws, quarter
/// by quarter, again when the buildings there change.
final class TreeBuildingClearanceTests: XCTestCase {
    private let tile = Tile(x: 19816, y: 10280, z: 15)

    private func tree(_ x: Float, _ y: Float) -> TreeInstance {
        TreeInstance(position: SIMD2(x, y), height: 10, rotation: 0, tint: 0)
    }

    func testTheQuartersStartAgainWithoutTheCoveredTrees() {
        let trees = (0..<6).map { tree(Float($0), 0) }
        let kept = trees.withUnsafeBufferPointer {
            TreeBuildingClearance.clear($0, quarterStarts: [0, 2, 2, 5, 6]) { [0, 3, 5].contains(Int($0.x)) }
        }
        XCTAssertEqual(kept.trees.map(\.position.x), [1, 2, 4])
        XCTAssertEqual(kept.quarterStarts, [0, 1, 1, 3, 3])
    }

    func testATreeUnderABuildingGoesAndComesBackWithTheGround() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("Metal device is unavailable")
        }
        // The building covers 1024 to 1536 in tile space (y down), and a
        // tree's place is in render space (y up).
        let trees = [tree(1200, 4096 - 1200), tree(3000, 3000)]
        let buffer = try XCTUnwrap(device.makeBuffer(bytes: trees, length: trees.count * MemoryLayout<TreeInstance>.stride))
        let mapTile = MetalTile(tile: tile, tileBuffers: try TileBuffersFixtures.makeEmptyTileBuffers(
            trees: TileBufferView(buffer: buffer, offset: 0, count: trees.count)))
        var roofs = BuildingRoofCoverage()
        roofs.add(BuildingPlacement(buildingTile: try BuildingTileFixture.tile(tile), placeIn: VisibleTile(tile: tile, worldWrap: 0)), rise: 0.2)
        let clearance = TreeBuildingClearance()

        let cleared = try XCTUnwrap(clearance.trees(of: mapTile, off: roofs))
        XCTAssertEqual(cleared.instances.count, 1)
        let left = cleared.instances.buffer.contents().assumingMemoryBound(to: TreeInstance.self)[0]
        XCTAssertEqual(left.position, SIMD2(3000, 3000))
        XCTAssertTrue(clearance.trees(of: mapTile, off: roofs)?.instances.buffer === cleared.instances.buffer, "Made once")
        XCTAssertEqual(clearance.trees(of: mapTile, off: .none)?.instances.count, 2)
    }
}
