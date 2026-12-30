// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// `.labels(isPrepared:)` end to end: the same fixture tiles, carrying one
/// named peak, are fed to an engine with labels on and to one with labels
/// off. The first counts the label and draws the label layer. The second,
/// whose parser baked no text, counts no label content and plans the label
/// layer out. The switch is a parse-time decision, so it is two engines rather
/// than one flipped in place.
final class LabelsEnabledOffscreenRenderTests: XCTestCase {
    private static let renderZoom = 14.0

    private static let camera = ImmersiveMapCameraPosition(latitudeDegrees: 55.75,
                                                           longitudeDegrees: 37.61,
                                                           zoom: renderZoom)

    @MainActor
    func testLabelsOffBakesNoTextAndPlansTheLabelLayerOut() async throws {
        let labelled = try await renderPeak(labelsEnabled: true)
        XCTAssertGreaterThan(labelled.labelCount, 0,
                             "With labels on the named peak must reach the frame as a base label")
        XCTAssertFalse(labelled.skipReasons.contains(.noLabelContent),
                       "With a label on screen the label layer must be drawn")

        let unlabelled = try await renderPeak(labelsEnabled: false)
        XCTAssertEqual(unlabelled.labelCount, 0, "Labels off must bake and publish no label content")
        XCTAssertTrue(unlabelled.skipReasons.contains(.noLabelContent),
                      "Labels off must plan the label layer out of the frame")
    }

    private struct PeakRender {
        let labelCount: Int
        let skipReasons: Set<RenderSkipReason>
    }

    /// How many frames the engine with labels off is given: there is nothing
    /// to wait on when nothing is to appear, and a label that was baked after
    /// all would be counted within them, as it is with labels on.
    private static let unlabelledFrames = 12

    @MainActor
    private func renderPeak(labelsEnabled: Bool) async throws -> PeakRender {
        let harness = try OffscreenFrameHarness.makeOrSkip(
            settings: ImmersiveMapSettings.day.labels(isPrepared: labelsEnabled))
        harness.setCameraPosition(Self.camera)
        try await harness.renderFrame(at: OffscreenFrameHarness.frameTime(0))
        try await loadPeakTiles(into: harness)
        if labelsEnabled {
            // The label's glyphs are drawn behind the tile, so the frame
            // counts it some frames after the tile is in.
            try await harness.renderFrames(startingAt: OffscreenFrameHarness.frameTime(1)) {
                (harness.engine.currentDiagnostics?.counterValue(.baseLabelCount) ?? 0) > 0
            }
        } else {
            for frameIndex in 1 ... Self.unlabelledFrames {
                try await harness.renderFrame(at: OffscreenFrameHarness.frameTime(frameIndex))
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        return PeakRender(labelCount: harness.engine.currentDiagnostics?.counterValue(.baseLabelCount) ?? 0,
                          skipReasons: harness.engine.currentDiagnostics?.skipReasons ?? [])
    }

    /// One named peak right under the camera in every tile of the
    /// neighbourhood that contains it (the frame is small, so a peak at a
    /// tile's centre could fall outside it): the peak layer includes any
    /// named feature at any zoom, so nothing but the switch decides whether
    /// it is baked. The other tiles carry the layer empty.
    @MainActor
    private func loadPeakTiles(into harness: OffscreenFrameHarness) async throws {
        let tiles = WebMercatorTileScheme.neighbourhoodPyramid(latitude: Self.camera.latitudeDegrees,
                                                               longitude: Self.camera.longitudeDegrees,
                                                               maximumZoom: Int(Self.renderZoom))
        for tile in tiles {
            let point = WebMercatorTileScheme.tileLocalPoint(latitude: Self.camera.latitudeDegrees,
                                                             longitude: Self.camera.longitudeDegrees,
                                                             in: tile)
            let containsCamera = (0..<4096).contains(point.0) && (0..<4096).contains(point.1)
            let peaks = containsCamera
                ? [VectorTileFixture.Feature.poi(id: 1, at: point, kind: "peak", name: "Peak", minZoom: 0)]
                : []
            let data = VectorTileFixture.layerTile(layerName: "pois", features: peaks)
            let didMaterialize = await harness.tileRenderStore.parseTile(tile: tile, data: data)
            XCTAssertTrue(didMaterialize,
                          "Fixture tile \(tile.z)/\(tile.x)/\(tile.y) must parse and reach the GPU")
        }
    }
}
