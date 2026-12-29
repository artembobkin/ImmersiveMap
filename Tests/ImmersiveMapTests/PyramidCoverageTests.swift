// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import ModelTileFormat
import XCTest

/// The tiles the buildings and the models show over the map's rings: each
/// ground in the tile of its own zoom, and no ground in two.
final class PyramidCoverageTests: XCTestCase {
    private let cell = Tile(x: 9908, y: 5140, z: 14)

    /// The rings' own zooms, the distance taking nothing.
    private let ringsAlone = PyramidCoverage.Distance(eye: SIMD3(0, 0, 1),
                                                                flatRenderState: FlatRenderState(pan: .zero, renderMapSize: 65536),
                                                                zoomDrop: 0,
                                                                coarsest: 13)

    private func children(_ tile: Tile) -> [Tile] {
        (0..<4).map { TileQuarters.child(of: tile, quarter: $0) }
    }

    private func visible(_ tiles: [Tile], worldWrap: Int8 = 0) -> [VisibleTile] {
        tiles.map { VisibleTile(tile: $0, worldWrap: worldWrap) }
    }

    private func squares(_ targets: [VisibleTile], base: Int, camera: Double) -> [VisibleTile] {
        PyramidCoverage.squares(targets: targets, baseZoom: base, cameraZoom: camera, zooms: 13...16,
                                distance: ringsAlone, last: [])
    }

    private func assertNoSharedGround(_ squares: [VisibleTile], file: StaticString = #filePath, line: UInt = #line) {
        for (index, square) in squares.enumerated() {
            for other in squares[(index + 1)...] where other.worldWrap == square.worldWrap {
                XCTAssertFalse(square.tile.sharesGround(with: other.tile), "\(square) and \(other)", file: file, line: line)
            }
        }
    }

    /// Zoom 15 tiles 2 units wide round the point looked at, the eye 2
    /// units from it: the far ground goes to coarser tiles, and none twice.
    func testTheDetailFallsWithTheDistanceFromTheEye() {
        let ground = visible((-16..<16).flatMap { y in (-16..<16).map { x in Tile(x: 16384 + x, y: 16384 + y, z: 15) } })
        var tilted = ringsAlone
        tilted.eye = SIMD3(0, -1.6, 1.2)
        tilted.zoomDrop = 1
        let result = PyramidCoverage.squares(targets: ground, baseZoom: 15, cameraZoom: 16.5, zooms: 13...16,
                                             distance: tilted, last: [])
        assertNoSharedGround(result)
        XCTAssertEqual(Set(result.map(\.z)), [13, 14, 15, 16])
        tilted.coarsest = 15
        XCTAssertTrue(PyramidCoverage.squares(targets: ground, baseZoom: 15, cameraZoom: 16.5, zooms: 13...16,
                                              distance: tilted, last: []).allSatisfy { $0.z >= 15 })
    }

    /// The finer tiles come as soon as they are wanted and stay a little
    /// past the change.
    func testATremblingCameraKeepsTheTilesItHas() {
        let cell = Tile(x: 8192, y: 8191, z: 14)
        var above = ringsAlone
        above.eye = SIMD3(0.5, 0.5, 2)
        above.zoomDrop = 1
        let edge = 15 - 0.5 * log2(4.5 / 4.0)
        func isSplit(_ offset: Double, last: [Tile]) -> Bool {
            PyramidCoverage.squares(targets: visible(children(cell)), baseZoom: 15, cameraZoom: edge + offset, zooms: 13...16,
                                    distance: above, last: visible(last)).count > 1
        }
        XCTAssertTrue(isSplit(0.02, last: [cell]))
        XCTAssertFalse(isSplit(-0.02, last: [cell]))
        XCTAssertTrue(isSplit(-0.02, last: children(cell)))
        XCTAssertFalse(isSplit(-0.06, last: children(cell)))
    }

    /// The models come in the building tiles, so their zooms are among
    /// the buildings' and end with them. The buildings begin coarser, with
    /// the blocks, which carry no model.
    func testTheModelsZoomsAreAmongTheBuildings() {
        XCTAssertEqual(ModelTileContents.zooms.upperBound, BuildingTile.deepestZoom)
        XCTAssertGreaterThanOrEqual(ModelTileContents.zooms.lowerBound, BuildingTile.coarsestZoom)
    }

    func testEachTargetShowsTheTileOfItsOwnZoom() {
        let near = Tile(x: 19900, y: 10300, z: 15)
        let far = Tile(x: 4000, y: 2000, z: 13)
        let farther = Tile(x: 1000, y: 1000, z: 12)
        XCTAssertEqual(squares(visible([near, cell, far, farther]), base: 15, camera: 15.4),
                       visible([near, cell, far]), "Nothing under zoom 13, and nothing in its place")
        XCTAssertEqual(squares(visible([cell]) + visible([cell], worldWrap: 1), base: 14, camera: 14).count, 2)
    }

    /// The map's tiles end at zoom 15 and are stretched from there on. The
    /// pyramid has zoom 16, and only the finest targets stand for it.
    func testTheFinestTargetsShowTheCamerasZoom() {
        let near = Tile(x: 19900, y: 10300, z: 15)
        XCTAssertEqual(squares(visible([near, cell]), base: 15, camera: 16), visible(children(near) + [cell]))
        XCTAssertEqual(squares(visible([near]), base: 15, camera: 19), visible(children(near)), "None deeper than the pyramid")
    }

    /// A tileset deeper than the pyramid: its tiles share the deepest one.
    func testTargetsDeeperThanThePyramidShareItsDeepestTile() {
        let deepest = Tile(x: 39616, y: 20480, z: 16)
        XCTAssertEqual(squares(visible(children(deepest)), base: 17, camera: 17.5), visible([deepest]))
    }

    /// A far ring's tile partly under a nearer ring's: the ground left to it
    /// goes to its children.
    func testACoarseTileGivesItsGroundToItsChildrenWhereAFinerOneIs() {
        let quarters = children(cell)
        XCTAssertEqual(Set(squares(visible([quarters[0], cell]), base: 15, camera: 15)), Set(visible(quarters)))

        let parent = Tile(x: cell.x / 2, y: cell.y / 2, z: 13)
        let result = squares(visible([quarters[0], parent]), base: 15, camera: 17)
        assertNoSharedGround(result)
        XCTAssertEqual(result.count, 4 + 3 + 3, "The near tile in zoom 16, its siblings, and the siblings of the tile over them")
    }

    /// The rings of a tilted camera, as the map lays them, at each zoom.
    func testNoGroundIsInTwoTilesWhateverTheRings() {
        for baseZoom in 13...15 {
            for offset in 0..<4 {
                let x = (19830 >> (15 - baseZoom)) + offset
                let y = (10242 >> (15 - baseZoom)) + offset / 2
                var targets: [VisibleTile] = []
                for (zoomDrop, rings) in [(0, 1), (1, 3), (2, 5)] {
                    for dy in -rings...rings {
                        for dx in -rings...rings {
                            targets.append(VisibleTile(x: (x + dx) >> zoomDrop, y: (y + dy) >> zoomDrop, z: baseZoom - zoomDrop))
                        }
                    }
                }
                let result = squares(targets, base: baseZoom, camera: Double(baseZoom) + 1.5)
                assertNoSharedGround(result)
                let neighbours = PyramidCoverage.neighbours(of: result, baseZoom: baseZoom, center: (x, y), reach: nil)
                XCTAssertFalse(neighbours.isEmpty)
                assertNoSharedGround(result + neighbours)
            }
        }
    }

    func testTheNeighboursAreTheRingAroundTheSquares() {
        let alone = VisibleTile(tile: cell)
        let ring = PyramidCoverage.neighbours(of: [alone], baseZoom: 14, center: (cell.x, cell.y), reach: nil)
        XCTAssertEqual(ring.count, 8)
        XCTAssertFalse(ring.contains(alone))
        XCTAssertTrue(PyramidCoverage.neighbours(of: [alone], baseZoom: 14, center: (cell.x, cell.y), reach: 0).isEmpty,
                      "Nothing stands past the last ring")
        let edge = PyramidCoverage.neighbours(of: [alone], baseZoom: 14, center: (cell.x - 1, cell.y), reach: 1)
        XCTAssertEqual(edge.count, 5, "The column past the ring is left out")
    }

    /// The world wraps in x and ends in y: a neighbour across the seam is the
    /// far column of the copy of the world next to this one.
    func testTheNeighboursCrossTheSeamIntoTheNextCopyAndStopAtTheEdge() {
        let ring = PyramidCoverage.neighbours(of: [VisibleTile(x: 0, y: 0, z: 14)], baseZoom: 14, center: (0, 0), reach: 1)
        XCTAssertEqual(Set(ring), [VisibleTile(x: 16383, y: 0, z: 14, worldWrap: -1), VisibleTile(x: 16383, y: 1, z: 14, worldWrap: -1),
                                   VisibleTile(x: 1, y: 0, z: 14), VisibleTile(x: 0, y: 1, z: 14), VisibleTile(x: 1, y: 1, z: 14)])
    }
}
