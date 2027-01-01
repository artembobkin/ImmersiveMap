// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import simd
import XCTest

/// Which tiles stand next to the ones in view, for the models that reach
/// over their edges, and where a model tile stands.
final class ModelTileWantedTilesTests: XCTestCase {
    private func content(_ targets: [VisibleTile], center: (x: Int, y: Int), bands: [FlatRingBand]) -> VisibleContentState {
        VisibleContentState(centerWorldMercator: SIMD2(0.5, 0.5),
                            center: Center(tileX: Double(center.x) + 0.5, tileY: Double(center.y) + 0.5),
                            visibleTiles: targets,
                            tileZoomLevel: 15,
                            coverageVersion: 0,
                            flatRingBands: bands)
    }

    /// The tiles next to the view are of the zoom of the tile each is next
    /// to, and none stands past the last ring with model tiles.
    func testTheTilesBesideTheViewFollowTheRings() {
        let zooms = BuildingTile.coarsestZoom...16
        let near = VisibleTile(x: 19808, y: 10240, z: 15)
        let far = VisibleTile(x: 9905, y: 5120, z: 14)
        let neighbours = PyramidCoverage.neighbours(
            of: PyramidCoverage.pieces(targets: [near, far]),
            visibleContent: content([near, far], center: (near.x, near.y),
                                    bands: [FlatRingBand(zoom: 15, distance: 1, tileCount: 1),
                                            FlatRingBand(zoom: 14, distance: 3, tileCount: 1),
                                            FlatRingBand(zoom: BuildingTile.coarsestZoom - 1, distance: 13, tileCount: 1)]),
            zooms: zooms)

        let below = VisibleTile(x: far.x, y: far.y + 1, z: far.z)
        XCTAssertTrue(neighbours.contains(PyramidCoverage.Piece(square: below, tile: below)))
        XCTAssertEqual(Set(neighbours).count, neighbours.count)
        XCTAssertFalse(neighbours.contains { $0.square == near || $0.square == far }, "The view's own ground is not beside it")
        XCTAssertTrue(neighbours.allSatisfy { zooms.contains($0.tile.z) })
        XCTAssertFalse(neighbours.contains { $0.tile.z == far.z && $0.tile.x > far.x }, "Past the second ring")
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
