// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import simd
import XCTest

/// Which model tiles a frame asks for: the ones over the map tiles it draws
/// and the ring around them, nearest first.
final class ModelTileWantedTilesTests: XCTestCase {
    private typealias Wanted = ModelTileRenderSubsystem.WantedTile

    private func wanted(_ x: Int, _ y: Int, wrap: Int8 = 0) -> Wanted {
        Wanted(tile: Tile(x: x, y: y, z: 14), worldWrap: wrap)
    }

    func testAMapTileOfTheSameZoomWantsItselfAndItsRing() {
        let tiles = ModelTileRenderSubsystem.wantedTiles(visibleTiles: [VisibleTile(x: 9904, y: 5121, z: 14)], zoom: 14, baseMapZoom: 15)

        XCTAssertEqual(tiles.first, wanted(9904, 5121))
        XCTAssertEqual(tiles.count, 9)
        XCTAssertEqual(Set(tiles).count, 9)
        XCTAssertTrue(tiles.contains(wanted(9903, 5120)))
        XCTAssertTrue(tiles.contains(wanted(9905, 5122)))
    }

    /// Four map tiles of zoom 16 inside one model tile ask for it once.
    func testDeeperMapTilesWantTheModelTileOverThem() {
        let visible = [VisibleTile(x: 39616, y: 20484, z: 16),
                       VisibleTile(x: 39617, y: 20484, z: 16),
                       VisibleTile(x: 39616, y: 20485, z: 16),
                       VisibleTile(x: 39619, y: 20487, z: 16)]
        let tiles = ModelTileRenderSubsystem.wantedTiles(visibleTiles: visible, zoom: 14, baseMapZoom: 15)

        XCTAssertEqual(tiles.first, wanted(9904, 5121))
        XCTAssertEqual(tiles.count, 9)
    }

    /// A coarser map tile is far from the camera: its models are not asked for.
    func testCoarserMapTilesWantNothing() {
        let visible = [VisibleTile(x: 4952, y: 2560, z: 13), VisibleTile(x: 0, y: 0, z: 2)]
        XCTAssertTrue(ModelTileRenderSubsystem.wantedTiles(visibleTiles: visible, zoom: 14, baseMapZoom: 15).isEmpty)
    }

    /// A level may be finer than the frame's finest map tiles (the models
    /// of zoom 16 under the archive's deepest tiles of 15): a map tile of
    /// the frame's base zoom wants the four model tiles under it, and the
    /// ring around them.
    func testAMapTileOfTheBaseZoomWantsTheFinerTilesUnderIt() {
        let tiles = ModelTileRenderSubsystem.wantedTiles(visibleTiles: [VisibleTile(x: 19808, y: 10240, z: 15)],
                                                         zoom: 16,
                                                         baseMapZoom: 15)
        let under = (0..<4).map { Wanted(tile: Tile(x: 39616 + $0 % 2, y: 20480 + $0 / 2, z: 16), worldWrap: 0) }

        XCTAssertEqual(Set(tiles.prefix(4)), Set(under), "the tiles under it come first")
        XCTAssertEqual(tiles.count, 16, "four and the ring of twelve around them")
        XCTAssertEqual(Set(tiles).count, 16)
    }

    /// Only the base zoom's map tiles stand for the finer ground: a map
    /// tile coarser than that is far from the camera.
    func testAMapTileAboveTheBaseZoomWantsNoFinerTiles() {
        let shallow = [VisibleTile(x: 9904, y: 5120, z: 14)]
        XCTAssertTrue(ModelTileRenderSubsystem.wantedTiles(visibleTiles: shallow, zoom: 16, baseMapZoom: 15).isEmpty)

        let notBase = [VisibleTile(x: 19808, y: 10240, z: 15)]
        XCTAssertTrue(ModelTileRenderSubsystem.wantedTiles(visibleTiles: notBase, zoom: 16, baseMapZoom: 16).isEmpty)
    }

    /// A coarser level of detail is in coarser tiles: the same map tile
    /// wants the tile of the level's zoom it lies in, and that level
    /// reaches the map tiles the finer one is too deep for.
    func testACoarserLevelWantsTheTilesOfItsOwnZoom() {
        let tiles = ModelTileRenderSubsystem.wantedTiles(visibleTiles: [VisibleTile(x: 9904, y: 5121, z: 14),
                                                                         VisibleTile(x: 4960, y: 2560, z: 13)],
                                                         zoom: 12,
                                                         baseMapZoom: 15)

        XCTAssertEqual(tiles.first, Wanted(tile: Tile(x: 2476, y: 1280, z: 12), worldWrap: 0))
        XCTAssertEqual(tiles[1], Wanted(tile: Tile(x: 2480, y: 1280, z: 12), worldWrap: 0))
        XCTAssertTrue(tiles.allSatisfy { $0.tile.z == 12 })
    }

    /// The tiles in view come first, in the coverage's order, and the ring
    /// after them: the store starts loading in this order.
    func testTheTilesInViewComeBeforeTheirRing() {
        let visible = [VisibleTile(x: 9904, y: 5121, z: 14), VisibleTile(x: 9910, y: 5121, z: 14)]
        let tiles = ModelTileRenderSubsystem.wantedTiles(visibleTiles: visible, zoom: 14, baseMapZoom: 15)

        XCTAssertEqual(Array(tiles.prefix(2)), [wanted(9904, 5121), wanted(9910, 5121)])
        XCTAssertEqual(tiles.count, 18)
    }

    /// The world wraps in x and ends in y: a neighbour across the seam is
    /// the far column of the copy of the world next to this one, which is
    /// where it draws.
    func testTheRingCrossesTheSeamIntoTheNextCopyAndStopsAtTheEdge() {
        let tiles = ModelTileRenderSubsystem.wantedTiles(visibleTiles: [VisibleTile(x: 0, y: 0, z: 14)], zoom: 14, baseMapZoom: 15)

        XCTAssertEqual(tiles.count, 6, "no row above the top one")
        XCTAssertTrue(tiles.contains(wanted(16383, 0, wrap: -1)))
        XCTAssertTrue(tiles.contains(wanted(16383, 1, wrap: -1)))
        XCTAssertTrue(tiles.contains(wanted(1, 1)))
        XCTAssertFalse(tiles.contains { $0.tile.y < 0 })
    }

    /// A tile seen in two copies of the world draws in both.
    func testATileKeepsTheCopyOfTheWorldItIsSeenIn() {
        let visible = [VisibleTile(x: 9904, y: 5121, z: 14, worldWrap: 0),
                       VisibleTile(x: 9904, y: 5121, z: 14, worldWrap: 1)]
        let tiles = ModelTileRenderSubsystem.wantedTiles(visibleTiles: visible, zoom: 14, baseMapZoom: 15)

        XCTAssertEqual(Array(tiles.prefix(2)), [wanted(9904, 5121), wanted(9904, 5121, wrap: 1)])
        XCTAssertEqual(tiles.count, 18)
    }

    /// A model tile stands in the flat world where the map's own tile of
    /// the same coordinates does, a tile extent to its edge.
    func testAModelTileIsPlacedWhereTheMapTileIs() {
        let flat = FlatRenderState(pan: SIMD2(0.1, -0.2), renderMapSize: 4096)
        let tile = Tile(x: 9904, y: 5121, z: 14)
        let expected = ImmersiveMapProjection.flatTileOriginAndSize(x: tile.x, y: tile.y, z: tile.z,
                                                                   worldWrap: 1,
                                                                   flatRenderPan: flat.pan,
                                                                   renderMapSize: flat.renderMapSize)
        let placement = ModelTileRenderSubsystem.placement(of: tile, worldWrap: 1, flatRenderState: flat)

        XCTAssertEqual(placement.origin, SIMD3(expected.x, expected.y, 0))
        XCTAssertEqual(placement.scale, expected.z / 4096)
        let farCorner = placement.modelMatrix * SIMD4<Float>(4096, 4096, 0, 1)
        XCTAssertEqual(farCorner.x, expected.x + expected.z, accuracy: expected.z * 1e-4)
        XCTAssertEqual(farCorner.y, expected.y + expected.z, accuracy: expected.z * 1e-4)
        let lifted = placement.modelMatrix * SIMD4<Float>(0, 0, 4096, 1)
        XCTAssertEqual(lifted.z, expected.z, accuracy: expected.z * 1e-4, "heights take the same scale")
    }
}
