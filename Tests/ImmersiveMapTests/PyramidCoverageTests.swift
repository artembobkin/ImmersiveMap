// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import ModelTileFormat
import simd
import XCTest

/// The tiles the buildings and the models show over the map's rings: each
/// ground in the tile of its own zoom, and no ground in two.
final class PyramidCoverageTests: XCTestCase {
    private let cell = Tile(x: 9908, y: 5140, z: 14)

    private func children(_ tile: Tile) -> [Tile] {
        (0..<4).map { TileQuarters.child(of: tile, quarter: $0) }
    }

    private func visible(_ tiles: [Tile], worldWrap: Int8 = 0) -> [VisibleTile] {
        tiles.map { VisibleTile(tile: $0, worldWrap: worldWrap) }
    }

    private func squares(_ targets: [VisibleTile], base: Int, camera: Double) -> [VisibleTile] {
        PyramidCoverage.squares(targets: targets, baseZoom: base, cameraZoom: camera, zooms: 13...16)
    }

    private func assertNoSharedGround(_ squares: [VisibleTile], file: StaticString = #filePath, line: UInt = #line) {
        for (index, square) in squares.enumerated() {
            for other in squares[(index + 1)...] where other.worldWrap == square.worldWrap {
                XCTAssertFalse(square.tile.sharesGround(with: other.tile), "\(square) and \(other)", file: file, line: line)
            }
        }
    }

    /// The models come in the building tiles, so the deepest of those has
    /// them. The buildings begin coarser, with the blocks, which carry no
    /// model.
    func testTheModelsZoomsAreAmongTheBuildings() {
        XCTAssertTrue(ModelTileContents.zooms.contains(BuildingTile.deepestZoom))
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

    /// The buildings and the models: the far tile stays, and draws the
    /// cells the near one leaves it. No tile of a zoom between is wanted.
    func testACoarseTileIsShownByTheCellsAFinerOneLeavesIt() {
        func cells(_ tiles: [Tile], base: Int) -> [Tile: UInt64] {
            let pieces = PyramidCoverage.pieces(targets: visible(tiles), baseZoom: base, cameraZoom: Double(base), zooms: BuildingTile.zooms,
                                                near: PyramidCoverage.Near(count: 4, footprint: [], eye: .zero, eyeHeight: 0))
            assertNoSharedGround(pieces.map(\.square))
            return Dictionary(pieces.map { ($0.tile.tile, $0.cells) }, uniquingKeysWith: |)
        }
        for near in [children(cell)[1], cell] {
            for depth in 1...3 where near.z - depth >= 11 && BuildingTileCells.depth(tileZoom: near.z - depth) >= depth {
                let far = near.findParentTile(atZoom: near.z - depth)!
                XCTAssertEqual(cells([near, far], base: near.z),
                               [near: BuildingTileCells.all, far: ~BuildingTileCells.mask(of: near, in: far)], "\(near) in \(far)")
            }
        }

        // Finer than the coarse tile's cells: the rest of the cell is bare.
        let near = children(children(cell)[0])[0]
        let far = near.findParentTile(atZoom: 13)!
        XCTAssertEqual(cells([near, far], base: 16),
                       [near: BuildingTileCells.all, far: ~BuildingTileCells.mask(of: near.findParentTile(atZoom: 15)!, in: far)])
    }

    /// Past the map's deepest zoom: the four tiles of each zoom largest on
    /// the screen, the rest of the ground in the map's own.
    func testTheZoomsPastTheMapsGoWhereTheCameraLooks() {
        let targets = visible((-1...1).flatMap { dy in (-1...1).map { Tile(x: 9650 + $0, y: 12314 + dy, z: 15) } })
        let world = 32768.0
        // The eye in the middle tile, the view a cone 1.5 tiles long.
        let eye = SIMD2(9650.5, 12314.5)
        func near(count: Int = 4, heading: Double, shown: Set<VisibleTile> = []) -> PyramidCoverage.Near {
            let ahead = SIMD2(sin(heading), -cos(heading)), side = SIMD2(-ahead.y, ahead.x)
            let footprint = [eye + ahead * 0.05, eye + ahead * 1.5 + side, eye + ahead * 1.5 - side].map { $0 / world }
            return PyramidCoverage.Near(count: count, footprint: footprint, eye: eye / world, eyeHeight: 0.2 / world, shown: shown)
        }
        func tiles(_ camera: Double, _ near: PyramidCoverage.Near) -> [Int: Set<VisibleTile>] {
            let pieces = PyramidCoverage.pieces(targets: targets, baseZoom: 15, cameraZoom: camera, zooms: BuildingTile.zooms, near: near)
            assertNoSharedGround(pieces.map(\.square))
            XCTAssertEqual(pieces.reduce(0) { $0 + exp2(-2 * Double($1.square.z)) }, 9 * exp2(-30), accuracy: 1e-15, "No bare ground")
            return Dictionary(grouping: Set(pieces.map(\.tile)), by: \.z).mapValues(Set.init)
        }
        for quarter in 0..<4 {
            let heading = Double(quarter) * .pi / 2
            let ahead = SIMD2(sin(heading), -cos(heading))
            let far = tiles(16.4, near(heading: heading))
            XCTAssertEqual(far[16]?.count, 4)
            for tile in far[16] ?? [] {
                let middle = SIMD2(Double(tile.x) + 0.5, Double(tile.y) + 0.5) / 2
                XCTAssertGreaterThan(simd_dot(middle - eye, ahead), 0, "\(tile) is behind a camera turned \(quarter)")
            }
            let close = tiles(17.6, near(heading: heading))
            XCTAssertEqual(close[16]?.count, 4)
            XCTAssertNil(close[17], "None deeper than the pyramid")
        }
        XCTAssertEqual(tiles(16.4, near(count: 0, heading: 0)).mapValues(\.count), [15: 9])
        XCTAssertEqual(tiles(15.9, near(heading: 0)).mapValues(\.count), [15: 9], "A camera of the map's own zoom")

        // A small turn keeps what the last frame showed.
        let north = tiles(16.4, near(heading: 0))[16]!
        XCTAssertEqual(tiles(16.4, near(heading: 0.02, shown: north))[16], north)

        // Beside the view no tile is deeper than the map's.
        let pieces = PyramidCoverage.pieces(targets: targets, baseZoom: 15, cameraZoom: 16.4, zooms: BuildingTile.zooms, near: near(heading: 0))
        let beside = PyramidCoverage.neighbours(of: pieces, baseZoom: 15, center: (9650, 12314), reach: nil)
        XCTAssertEqual(Set(beside.map(\.tile.z)), [15])
        XCTAssertEqual(beside.count, 16)
    }

    /// The tiles of a view over Lower Manhattan: the buildings' are the
    /// map's, tile for tile, and the ones next to the view are no finer
    /// than the tile they are next to.
    func testTheTilesAreTheMapsOwn() {
        let targets = visible([Tile(x: 4823, y: 6159, z: 14), Tile(x: 4823, y: 6160, z: 14), Tile(x: 4823, y: 6161, z: 14),
                               Tile(x: 4824, y: 6159, z: 14), Tile(x: 4824, y: 6160, z: 14),
                               Tile(x: 2411, y: 3079, z: 13), Tile(x: 2412, y: 3079, z: 13), Tile(x: 2412, y: 3080, z: 13),
                               Tile(x: 1205, y: 1539, z: 12), Tile(x: 1206, y: 1539, z: 12), Tile(x: 1206, y: 1540, z: 12),
                               Tile(x: 301, y: 384, z: 10)])
        let pieces = PyramidCoverage.pieces(targets: targets, baseZoom: 14, cameraZoom: 14.09, zooms: BuildingTile.zooms,
                                            near: PyramidCoverage.Near(count: 4, footprint: [], eye: .zero, eyeHeight: 0))
        assertNoSharedGround(pieces.map(\.square))
        XCTAssertEqual(Set(pieces.map(\.tile)), Set(targets.filter { $0.z >= 11 }))
        let neighbours = PyramidCoverage.neighbours(of: pieces, baseZoom: 14, center: (4823, 6160), reach: nil)
        XCTAssertFalse(neighbours.isEmpty)
        assertNoSharedGround(pieces.map(\.square) + neighbours.map(\.square))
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
