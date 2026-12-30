// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import Metal
import XCTest

/// MSAA as a setting: the sample count the device can render with, and the
/// overlay staying out of a multisampled world pass, in a frame that renders
/// at 4x.
final class MultisampleRenderTests: XCTestCase {
    func testTheResolvedSampleCountNeverExceedsTheRequest() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("Metal device is unavailable")
        }
        for requested in [0, 1, 2, 3, 4, 5, 8, 16] {
            let resolved = RendererSetup.resolvedRenderSampleCount(requested: requested, metalDevice: device)
            XCTAssertLessThanOrEqual(resolved, max(requested, 1), "requested \(requested)")
            XCTAssertTrue(RendererSetup.supportedRenderSampleCounts.contains(resolved), "requested \(requested)")
            XCTAssertTrue(resolved == 1 || device.supportsTextureSampleCount(resolved), "requested \(requested)")
        }
        XCTAssertEqual(RendererSetup.resolvedRenderSampleCount(requested: 1, metalDevice: device), 1)
    }

    /// One shared set per sample count, and the same set for two requests
    /// the device resolves alike.
    @MainActor
    func testSharedResourcesAreCachedPerSampleCount() throws {
        guard let device = MTLCreateSystemDefaultDevice(),
              (try? device.makeDefaultLibrary(bundle: ImmersiveMapResourceBundle.bundle())) != nil else {
            throw XCTSkip("Compiled Metal library is unavailable in this test environment")
        }
        let one = try SharedRenderResources.shared(sampleCount: 1)
        XCTAssertTrue(try one === SharedRenderResources.shared(sampleCount: 1))
        XCTAssertEqual(one.renderSampleCount, 1)
        let four = try SharedRenderResources.shared(sampleCount: 4)
        XCTAssertEqual(four.renderSampleCount,
                       RendererSetup.resolvedRenderSampleCount(requested: 4, metalDevice: device))
        XCTAssertTrue(try four === SharedRenderResources.shared(sampleCount: 4))
        if four.renderSampleCount > 1 {
            XCTAssertFalse(one === four)
        }
    }

    /// Labels on a 4x frame: the overlay pipelines are single-sample, so
    /// they draw in their own pass over the resolved image, and the frame
    /// completes with the label counted.
    @MainActor
    func testLabelsDrawOverAMultisampledFrame() async throws {
        let settings = ImmersiveMapSettings.day.msaa()
        let harness = try OffscreenFrameHarness.makeOrSkip(settings: settings)
        let camera = ImmersiveMapCameraPosition(latitudeDegrees: 55.75, longitudeDegrees: 37.61, zoom: 14)
        harness.setCameraPosition(camera)
        try await harness.renderFrame(at: OffscreenFrameHarness.frameTime(0))
        let tiles = WebMercatorTileScheme.neighbourhoodPyramid(latitude: camera.latitudeDegrees,
                                                               longitude: camera.longitudeDegrees,
                                                               maximumZoom: 14)
        for tile in tiles {
            let point = WebMercatorTileScheme.tileLocalPoint(latitude: camera.latitudeDegrees,
                                                             longitude: camera.longitudeDegrees,
                                                             in: tile)
            let containsCamera = (0..<4096).contains(point.0) && (0..<4096).contains(point.1)
            let peaks = containsCamera
                ? [VectorTileFixture.Feature.poi(id: 1, at: point, kind: "peak", name: "Peak", minZoom: 0)]
                : []
            let data = VectorTileFixture.layerTile(layerName: "pois", features: peaks)
            let loaded = await harness.tileRenderStore.parseTile(tile: tile, data: data)
            XCTAssertTrue(loaded, "The fixture tile \(tile) must parse")
        }
        // The label's glyphs are drawn behind the tile, so the frame counts
        // it some frames after the tile is in.
        try await harness.renderFrames(startingAt: OffscreenFrameHarness.frameTime(1)) {
            (harness.engine.currentDiagnostics?.counterValue(.baseLabelCount) ?? 0) > 0
        }
        XCTAssertGreaterThan(harness.engine.currentDiagnostics?.counterValue(.baseLabelCount) ?? 0, 0,
                             "The label must be counted in the 4x frame")
    }
}
