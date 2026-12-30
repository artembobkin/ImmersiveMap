// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import AVFoundation
import Metal
import XCTest

/// Full-pipeline export smoke test: recorder → headless engine → tile gate →
/// pixel-buffer render → AVAssetWriter.
/// Tiles come from the in-process fixture service, so the tile gate is
/// exercised against bytes that are always there and never against a CDN.
final class TourVideoExportEndToEndTests: XCTestCase {
    private final class Owner {}

    @MainActor
    func testExportsTinyTourToPlayableMovie() async throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("Metal device is unavailable")
        }
        guard (try? device.makeDefaultLibrary(bundle: ImmersiveMapResourceBundle.bundle())) != nil else {
            throw XCTSkip("Compiled Metal library is unavailable in this test environment")
        }

        let recorder = ImmersiveMapTourVideoRecorder()
        let owner = Owner()
        recorder.attachRuntime(owner: owner,
                               context: ImmersiveMapVideoExportAttachContext(
                                   currentSettings: { FixtureTiles.settings() },
                                   currentCameraPosition: { nil },
                                   currentPinsController: { nil },
                                   currentLayersController: { nil },
                                   currentAnnotationContent: { nil }))

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("immersive-map-e2e-export-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }

        let establish = ImmersiveMapCameraPosition(latitudeDegrees: 55.75,
                                                   longitudeDegrees: 37.61,
                                                   zoom: 2.0,
                                                   bearing: 0,
                                                   pitch: 0)
        let shot = ImmersiveMapCameraTourShot(position: ImmersiveMapCameraPosition(latitudeDegrees: 35.68,
                                                                                   longitudeDegrees: 139.76,
                                                                                   zoom: 2.5,
                                                                                   bearing: 0,
                                                                                   pitch: 0.2),
                                              options: CameraFlightOptions(duration: 0.2,
                                                                           routeStyle: .automatic,
                                                                           altitudeStyle: .direct),
                                              holdAfter: 0.05)
        let configuration = ImmersiveMapVideoExportConfiguration(width: 128,
                                                                 height: 128,
                                                                 framesPerSecond: 30,
                                                                 codec: .hevc,
                                                                 tileReadinessTimeout: 1)

        var lastProgress: ImmersiveMapVideoExportProgress?
        recorder.onProgress = { lastProgress = $0 }

        try await recorder.export(shots: [shot],
                                  establish: establish,
                                  configuration: configuration,
                                  to: url)

        XCTAssertFalse(recorder.isExporting)
        // totalDuration 0.25 s at 30 fps → ceil(7.5) + 1 = 9 frames → 0.3 s.
        XCTAssertEqual(lastProgress?.phase, .finishing)
        XCTAssertEqual(lastProgress?.framesCompleted, 9)

        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        let summary = try await ExportedVideoProbe.summary(url: url)
        XCTAssertEqual(summary.durationSeconds, 9.0 / 30.0, accuracy: 1.0 / 30.0)
        XCTAssertEqual(summary.videoTrackCount, 1)
        XCTAssertEqual(summary.naturalSize, CGSize(width: 128, height: 128))
        XCTAssertEqual(summary.codec, kCMVideoCodecType_HEVC)
    }
}
