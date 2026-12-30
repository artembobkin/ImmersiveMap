// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import Metal
import QuartzCore
import XCTest

/// A headless `RenderFrameEngine` that draws into an `MTLTexture`: the shared
/// setup behind the tests that drive whole frames and assert on what the
/// engine reports of them (diagnostics, the tile store, published snapshots).
/// It never hands a frame's pixels to a test: a picture is judged by a person
/// in the app (see `.claude/rules/tests.md`).
///
/// Everything below the engine is the real thing (shaders, subsystem graph,
/// passes, tile store); only the four render sources are stand-ins, and they
/// are stand-ins that own real controllers, so a test adds content by talking
/// to `sceneModels` exactly as an app would.
///
/// Time comes from `RenderFrameScriptedClock` rather than the wall clock, so
/// a frame is rendered at a named instant.
///
/// A Metal device and the compiled Metal library are required, so
/// `makeOrSkip` skips where there is neither (see `MetalTestEnvironment`).
@MainActor
final class OffscreenFrameHarness {
    enum Failure: Error, CustomStringConvertible {
        case textureUnavailable
        case frameNotScheduled
        case frameFailedOnGPU
        case conditionNeverMet(frames: Int)

        var description: String {
            switch self {
            case .textureUnavailable:
                return "The offscreen color texture could not be created"
            case .frameNotScheduled:
                return "The engine refused to schedule the offscreen frame"
            case .frameFailedOnGPU:
                return "The offscreen frame failed on the GPU"
            case let .conditionNeverMet(frames):
                return "The awaited state was not reached after \(frames) frames"
            }
        }
    }

    // MARK: - Render sources

    private final class HarnessPinSource: PinRenderSource {
        let controller = ImmersiveMapPinsController()
        var currentPinController: ImmersiveMapPinsController? { controller }
    }

    private final class HarnessAnnotationSource: AnnotationRenderSource {
        var input: AnnotationProjectionInput = .empty
        var currentAnnotationProjectionInput: AnnotationProjectionInput { input }
    }

    private final class HarnessSceneModelSource: SceneModelRenderSource {
        let controller = ImmersiveMapSceneModelsController()
        var currentSceneModelsController: ImmersiveMapSceneModelsController? { controller }
    }

    private final class HarnessLayerSource: LayerRenderSource {
        /// Nothing is kept on disk: a test's layers must not be found
        /// again by the next test, or by the next run.
        let controller = ImmersiveMapLayersController([],
                                                      inputLimitBytes: ImmersiveMapLayersController.defaultInputLimitBytes,
                                                      meshCache: LayerMeshDiskCache(limitBytes: 0))
        var currentLayers: [ImmersiveMapLayer] { controller.layers }
        var sourceLibrary: LayerSourceLibrary? { controller.library }
    }

    // MARK: - Contents

    let engine: RenderFrameEngine
    let clock: RenderFrameScriptedClock
    let camera: FrameCameraStateResolver
    let tileTraceRecorder: TileTraceRecorder
    /// Frame side in pixels. Frames are square.
    let size: Int

    private let texture: MTLTexture
    private let pinSource: HarnessPinSource
    private let annotationSource: HarnessAnnotationSource
    private let sceneModelSource: HarnessSceneModelSource
    private let layerSource: HarnessLayerSource

    var sceneModels: ImmersiveMapSceneModelsController { sceneModelSource.controller }
    /// The tile store behind the engine, for tests that feed it tile bytes
    /// directly instead of going through the network loader.
    var tileRenderStore: TileRenderStore {
        engine.persistentContextForTesting.tileRenderStore
    }

    // MARK: - Setup

    /// - Parameter eventSink: pass a recording sink to inspect what the frame
    ///   publishes (selection snapshots, invalidations). The default discards
    ///   everything.
    /// - Throws: `XCTSkip` when this machine cannot run a headless frame.
    static func makeOrSkip(settings: ImmersiveMapSettings = .day,
                           size: Int = 160,
                           date: Date = Date(timeIntervalSinceReferenceDate: 0),
                           eventSink: RenderFrameEventSink = VideoExportRenderEventSink()) throws -> OffscreenFrameHarness {
        _ = try requireMetalDeviceOrSkip()
        // No frame this harness renders can contain a tile it was not handed
        // directly: every offscreen test states that it renders an empty map,
        // and `FixtureTiles.tilelessSettings` makes that true. A test that
        // wants tiles hands them to `tileRenderStore` itself.
        //
        // Note what this costs: the settings go through the `tileProvider`
        // builder, so anything a caller set in `tiles.network` or
        // `tiles.coverage` is overwritten here. Nothing does today. The
        // previous version assigned `settings.tileProvider` alone and left
        // `tiles.network` untouched, which read as more conservative and was
        // in fact the bug: the transport takes its URL from `tiles.network`,
        // so the dead port never applied and this harness streamed tiles from
        // the hosted service while claiming to be offline.
        return try OffscreenFrameHarness(settings: FixtureTiles.tilelessSettings(settings),
                                         size: size,
                                         date: date,
                                         eventSink: eventSink)
    }

    /// The device a headless frame needs, or the way out: a skip normally, a
    /// failure when the run declared it requires Metal (see
    /// ``MetalTestEnvironment``).
    ///
    @discardableResult
    static func requireMetalDeviceOrSkip() throws -> MTLDevice {
        try MetalTestEnvironment.requireDevice()
    }

    private init(settings: ImmersiveMapSettings,
                 size: Int,
                 date: Date,
                 eventSink: RenderFrameEventSink) throws {
        self.size = size
        self.clock = RenderFrameScriptedClock(date: date)
        self.camera = FrameCameraStateResolver(settings: settings)
        self.tileTraceRecorder = TileTraceRecorder()

        let pinSource = HarnessPinSource()
        let annotationSource = HarnessAnnotationSource()
        let sceneModelSource = HarnessSceneModelSource()
        self.pinSource = pinSource
        self.annotationSource = annotationSource
        self.sceneModelSource = sceneModelSource
        let layerSource = HarnessLayerSource()
        self.layerSource = layerSource

        let layer = CAMetalLayer()
        self.engine = try RenderFrameEngine(layer: layer,
                                            pinSource: pinSource,
                                            annotationSource: annotationSource,
                                            sceneModelSource: sceneModelSource,
                                            layerSource: layerSource,
                                            styleRuntime: MapStyleRuntime(settings: settings),
                                            settings: settings,
                                            renderCamera: camera,
                                            presentationStateResolver: MapPresentationStateController(settings: settings),
                                            eventSink: eventSink,
                                            tileTraceRecorder: tileTraceRecorder,
                                            baseLabelTraceRecorder: BaseLabelTraceRecorder(),
                                            clock: clock)

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm,
                                                                  width: size,
                                                                  height: size,
                                                                  mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        guard let device = layer.device, let texture = device.makeTexture(descriptor: descriptor) else {
            throw Failure.textureUnavailable
        }
        self.texture = texture
    }

    // MARK: - Camera

    var cameraPosition: ImmersiveMapCameraPosition {
        camera.currentCameraPosition()
    }

    func setCameraPosition(_ position: ImmersiveMapCameraPosition) {
        camera.setCameraPosition(position)
    }

    // MARK: - Rendering

    /// Renders one frame with scene time at `time` and waits for the GPU to
    /// finish it.
    ///
    /// The scripted clock is monotonic, so `time` must never go backwards
    /// across calls on the same harness.
    func renderFrame(at time: TimeInterval = 0) async throws {
        clock.setTime(time)
        let didComplete = await withCheckedContinuation { (continuation: CheckedContinuation<Bool?, Never>) in
            let request = RenderFrameOffscreenRequest(texture: texture,
                                                      drawSize: CGSize(width: size, height: size),
                                                      pixelsPerPoint: 1) { success in
                continuation.resume(returning: success)
            }
            if engine.render(offscreen: request) == false {
                continuation.resume(returning: nil)
            }
        }
        guard let didComplete else {
            throw Failure.frameNotScheduled
        }
        guard didComplete else {
            throw Failure.frameFailedOnGPU
        }
    }

    /// Renders frames until `condition` holds, for content that reaches the
    /// frame asynchronously (mesh loading, tile materialization, glyphs): the
    /// frame that requested the work does not yet contain it.
    ///
    /// The condition is read after each frame, from what the engine reports
    /// of it. A wait that runs out throws, so a test never asserts on a state
    /// it did not reach.
    ///
    /// - Parameter startingAt: scene time of the first frame in the wait.
    func renderFrames(startingAt startTime: TimeInterval = 0,
                      frameInterval: TimeInterval = 1.0 / 60.0,
                      maximumFrames: Int = 200,
                      pollInterval: Duration = .milliseconds(20),
                      until condition: () -> Bool) async throws {
        for frameIndex in 0 ..< maximumFrames {
            try await renderFrame(at: startTime + TimeInterval(frameIndex) * frameInterval)
            if condition() {
                return
            }
            try await Task.sleep(for: pollInterval)
        }
        throw Failure.conditionNeverMet(frames: maximumFrames)
    }

    /// Scene time of the frame `index` frames into a 60 fps sequence, for tests
    /// that render a handful of frames and want them evenly spaced.
    nonisolated static func frameTime(_ index: Int) -> TimeInterval {
        TimeInterval(index) / 60.0
    }
}
