// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import simd
import XCTest

/// Which model tiles a frame asks for, and where one stands.
final class ModelTileWantedTilesTests: XCTestCase {
    private func content(_ targets: [VisibleTile], center: (x: Int, y: Int), bands: [FlatRingBand]) -> VisibleContentState {
        VisibleContentState(centerWorldMercator: SIMD2(0.5, 0.5),
                            center: Center(tileX: Double(center.x) + 0.5, tileY: Double(center.y) + 0.5),
                            visibleTiles: targets,
                            tileZoomLevel: 15,
                            coverageVersion: 0,
                            flatRingBands: bands)
    }

    /// The near ring's models in zoom 16, the far ring's in zoom 14, the ones
    /// in view first, and none past the last ring with model tiles.
    func testTheModelsFollowTheRings() {
        let near = VisibleTile(x: 19808, y: 10240, z: 15)
        let far = VisibleTile(x: 9905, y: 5120, z: 14)
        let beyond = VisibleTile(x: 620, y: 320, z: BuildingTile.coarsestZoom - 1)
        let tiles = PyramidCoverage.wantedTiles(
            visibleContent: content([near, far, beyond], center: (near.x, near.y),
                                    bands: [FlatRingBand(zoom: 15, distance: 1, tileCount: 1),
                                            FlatRingBand(zoom: 14, distance: 3, tileCount: 1),
                                            FlatRingBand(zoom: beyond.z, distance: 13, tileCount: 1)]),
            cameraZoom: 16.2,
            distance: PyramidCoverage.Distance(eye: SIMD3(0, 0, 1),
                                               flatRenderState: FlatRenderState(pan: .zero, renderMapSize: 65536),
                                               zoomDrop: 0,
                                               coarsest: BuildingTile.coarsestZoom),
            last: [],
            zooms: BuildingTile.zooms)

        XCTAssertEqual(Set(tiles.prefix(4)), Set((0..<4).map { VisibleTile(tile: TileQuarters.child(of: near.tile, quarter: $0)) }))
        XCTAssertEqual(tiles[4], far)
        XCTAssertEqual(Set(tiles).count, tiles.count)
        XCTAssertTrue(tiles.allSatisfy { BuildingTile.zooms.contains($0.z) })
        XCTAssertFalse(tiles.contains { $0.z == 14 && $0.x > 9905 }, "Past the third ring")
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
