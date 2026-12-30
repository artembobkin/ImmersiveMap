// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// Real MVT bytes fed to the tile store of a headless engine: a tile that
/// parses is placed and drawn by the next frame, and bytes that are no tile
/// are rejected.
///
/// The stretch covered here is MVT decode, `TileMvtParser`, triangulation,
/// `PreparedTileCPU`, `MetalTileFactory`, the tile cache, and the placement
/// that draws the tile. What the frame looks like is not asserted: the frame
/// is asked what it drew.
///
/// The bytes are built in the test (see `VectorTileFixture`) rather than
/// downloaded: the pipeline runs offline and deterministically, and the
/// fixture's geometry is readable instead of being an opaque committed blob.
/// The network transport and the disk caches are the two stages deliberately
/// left out. Both are covered by `ImmersiveMapNeedsTileTests` and
/// `PreparedTileDiskCodecTests`.
final class TilePipelineOffscreenRenderTests: XCTestCase {
    /// Zoom 14 is past the flat transition (it saturates at zoom 7).
    private static let renderZoom = 14.0

    private static let camera = ImmersiveMapCameraPosition(latitudeDegrees: 55.75,
                                                           longitudeDegrees: 37.61,
                                                           zoom: renderZoom)

    @MainActor
    func testALoadedFixtureTileIsDrawnByTheFrame() async throws {
        let harness = try makeHarness()
        harness.setCameraPosition(Self.camera)

        try await harness.renderFrame(at: OffscreenFrameHarness.frameTime(0))
        XCTAssertEqual(harness.engine.currentDiagnostics?.counterValue(.renderedTiles) ?? 0,
                       0,
                       "A frame with no tile in the store draws none")

        try await loadFixtureTiles(into: harness, layerName: "water")
        try await harness.renderFrame(at: OffscreenFrameHarness.frameTime(1))

        XCTAssertGreaterThan(harness.engine.currentDiagnostics?.counterValue(.renderedTiles) ?? 0,
                             0,
                             "The frame must report the tiles it drew")
    }

    /// Geometry that fails to parse must not be materialized as an empty tile
    /// that then reads as ready forever: the store has to reject it.
    @MainActor
    func testCorruptTileBytesAreRejectedInsteadOfMaterialized() async throws {
        let harness = try makeHarness()
        harness.setCameraPosition(Self.camera)

        let tile = WebMercatorTileScheme.tile(latitude: Self.camera.latitudeDegrees,
                                              longitude: Self.camera.longitudeDegrees,
                                              z: Int(Self.renderZoom))
        let corrupt = Data([0xFF, 0xFE, 0xFD, 0xFC, 0x00, 0x01])
        let didMaterialize = await harness.tileRenderStore.parseTile(tile: tile, data: corrupt)

        XCTAssertFalse(didMaterialize, "Bytes that are not a vector tile must not become a tile")
        XCTAssertNil(harness.tileRenderStore.getMetalTile(tile: tile),
                     "A rejected tile must leave nothing in the cache")
    }

    // MARK: - Helpers

    @MainActor
    private func makeHarness() throws -> OffscreenFrameHarness {
        try OffscreenFrameHarness.makeOrSkip()
    }

    /// Feeds the fixture straight into the tile store, which is where the
    /// network loader would deliver it.
    ///
    /// The store is fed the neighbourhood at every zoom rather than one tile:
    /// which tiles a frame demands is the coverage policy's decision (source
    /// zoom, viewport reach, fallback ancestors), and a test that predicted it
    /// would be asserting on the policy instead of on the pipeline.
    @MainActor
    private func loadFixtureTiles(into harness: OffscreenFrameHarness,
                                  layerName: String,
                                  kind: String? = nil) async throws {
        let data = VectorTileFixture.fullCoverageTile(layerName: layerName,
                                                          properties: ["kind": kind ?? layerName])
        let tiles = WebMercatorTileScheme.neighbourhoodPyramid(latitude: Self.camera.latitudeDegrees,
                                                               longitude: Self.camera.longitudeDegrees,
                                                               maximumZoom: Int(Self.renderZoom))
        for tile in tiles {
            let didMaterialize = await harness.tileRenderStore.parseTile(tile: tile, data: data)
            XCTAssertTrue(didMaterialize,
                          "Fixture tile \(tile.z)/\(tile.x)/\(tile.y) must parse and reach the GPU")
        }
    }
}
