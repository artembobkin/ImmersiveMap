// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// The globe surface drawn from tile geometry: a fixture tile fed to the
/// store is placed on the sphere and drawn by the frame.
final class GlobeVectorSurfaceOffscreenRenderTests: XCTestCase {
    private static let latitude = 55.75
    private static let longitude = 37.61

    /// Zoom 2.5 is spherical (the transition starts at 6).
    @MainActor
    func testAFixtureTileIsDrawnOnTheSphere() async throws {
        let harness = try OffscreenFrameHarness.makeOrSkip()
        harness.setCameraPosition(ImmersiveMapCameraPosition(latitudeDegrees: Self.latitude,
                                                              longitudeDegrees: Self.longitude,
                                                              zoom: 2.5))
        try await harness.renderFrame(at: OffscreenFrameHarness.frameTime(0))
        XCTAssertEqual(harness.engine.currentDiagnostics?.counterValue(.renderedTiles) ?? 0, 0,
                       "A frame with no tile in the store draws none")

        try await loadFixtureTiles(into: harness, maximumZoom: 3)
        try await harness.renderFrame(at: OffscreenFrameHarness.frameTime(1))
        XCTAssertGreaterThan(harness.engine.currentDiagnostics?.counterValue(.renderedTiles) ?? 0, 0,
                             "The frame must report the tiles it drew on the sphere")
    }

    // MARK: - Helpers

    @MainActor
    private func loadFixtureTiles(into harness: OffscreenFrameHarness,
                                  latitude: Double = GlobeVectorSurfaceOffscreenRenderTests.latitude,
                                  longitude: Double = GlobeVectorSurfaceOffscreenRenderTests.longitude,
                                  maximumZoom: Int) async throws {
        let data = VectorTileFixture.fullCoverageTile(layerName: "water", properties: ["kind": "ocean"])
        let tiles = WebMercatorTileScheme.neighbourhoodPyramid(latitude: latitude,
                                                               longitude: longitude,
                                                               maximumZoom: maximumZoom)
        for tile in tiles {
            let didMaterialize = await harness.tileRenderStore.parseTile(tile: tile, data: data)
            XCTAssertTrue(didMaterialize, "Fixture tile \(tile.z)/\(tile.x)/\(tile.y) must parse")
        }
    }
}
