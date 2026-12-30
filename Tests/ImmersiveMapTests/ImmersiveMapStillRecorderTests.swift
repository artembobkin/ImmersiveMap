// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import CoreGraphics
import XCTest

/// The public still capture: geometry validation, one capture at a time, and
/// a captured frame of the requested size.
final class ImmersiveMapStillRecorderTests: XCTestCase {
    // MARK: - Configuration

    func testDefaultConfigurationValidates() throws {
        XCTAssertNoThrow(try ImmersiveMapStillConfiguration.default.validate())
    }

    func testValidationNamesTheFieldThatIsOutOfRange() {
        func reason(_ configuration: ImmersiveMapStillConfiguration) -> String? {
            do {
                try configuration.validate()
                return nil
            } catch let error as ImmersiveMapStillCaptureError {
                guard case let .invalidConfiguration(field) = error else {
                    return nil
                }
                return field
            } catch {
                return nil
            }
        }

        XCTAssertEqual(reason(ImmersiveMapStillConfiguration(width: 0))?.contains("width"), true)
        XCTAssertEqual(reason(ImmersiveMapStillConfiguration(height: 20_000))?.contains("height"), true)
        XCTAssertEqual(reason(ImmersiveMapStillConfiguration(pixelsPerPoint: 0))?.contains("pixelsPerPoint"), true)
        XCTAssertEqual(reason(ImmersiveMapStillConfiguration(settleTimeout: -1))?
            .contains("settleTimeout"), true)
    }

    /// Odd sizes are allowed, unlike video: there is no encoder demanding even
    /// dimensions, and a caller asking for a 375 point wide share image should
    /// get one.
    func testOddDimensionsAreAllowed() {
        XCTAssertNoThrow(try ImmersiveMapStillConfiguration(width: 375, height: 667).validate())
    }

    @MainActor
    func testCaptureRejectsAnInvalidConfigurationBeforeTouchingTheGPU() async {
        let recorder = ImmersiveMapStillRecorder()
        do {
            _ = try await recorder.capture(settings: FixtureTiles.tilelessSettings(),
                                           configuration: ImmersiveMapStillConfiguration(width: 0))
            XCTFail("A zero width must not be captured")
        } catch let error as ImmersiveMapStillCaptureError {
            guard case .invalidConfiguration = error else {
                return XCTFail("Expected an invalid configuration, got \(error)")
            }
        } catch {
            XCTFail("Expected ImmersiveMapStillCaptureError, got \(error)")
        }
        XCTAssertFalse(recorder.isCapturing, "A rejected capture must not leave the recorder busy")
    }

    /// One recorder captures one frame at a time. The second caller is told so
    /// rather than being handed a frame from an engine another capture is
    /// still driving.
    @MainActor
    func testASecondCaptureOnABusyRecorderIsRefused() async throws {
        try MetalTestEnvironment.requireDevice()
        let recorder = ImmersiveMapStillRecorder()
        let configuration = ImmersiveMapStillConfiguration(width: 64,
                                                           height: 64,
                                                           pixelsPerPoint: 1,
                                                           settleTimeout: 0,
                                                           sceneDate: Date(timeIntervalSinceReferenceDate: 0))

        // Settings spelled out rather than left to the default argument: the
        // capture that gets through builds a whole runtime, and `capture`
        // defaults to `ImmersiveMapSettings.day`, which streams from the
        // hosted tile service.
        let settings = FixtureTiles.tilelessSettings()

        // Both run on the main actor, so the second call gets its turn while
        // the first is suspended awaiting the GPU, which is exactly the window
        // the guard exists for.
        async let first: CGImage = recorder.capture(settings: settings, configuration: configuration)
        async let second: CGImage = recorder.capture(settings: settings, configuration: configuration)

        var failures: [ImmersiveMapStillCaptureError] = []
        do {
            _ = try await first
        } catch let error as ImmersiveMapStillCaptureError {
            failures.append(error)
        }
        do {
            _ = try await second
        } catch let error as ImmersiveMapStillCaptureError {
            failures.append(error)
        }

        XCTAssertEqual(failures, [.captureAlreadyInProgress],
                       "Exactly one of two overlapping captures must be refused")
        XCTAssertFalse(recorder.isCapturing, "The recorder must be free again afterwards")
    }

    // MARK: - Rendering

    /// A capture runs to its end and the frame comes back at the requested
    /// size.
    @MainActor
    func testCaptureReturnsAFrameOfTheRequestedSize() async throws {
        try MetalTestEnvironment.requireDevice()
        let recorder = ImmersiveMapStillRecorder()
        let configuration = ImmersiveMapStillConfiguration(width: 160,
                                                           height: 160,
                                                           pixelsPerPoint: 1,
                                                           settleTimeout: 0,
                                                           sceneDate: Date(timeIntervalSinceReferenceDate: 0))

        let image = try await recorder.capture(settings: FixtureTiles.tilelessSettings(.day.transparentSpace()),
                                               camera: ImmersiveMapCameraPosition(latitudeDegrees: 0,
                                                                                  longitudeDegrees: 0,
                                                                                  zoom: 1),
                                               configuration: configuration)

        XCTAssertEqual(image.width, 160)
        XCTAssertEqual(image.height, 160)
    }
}
