// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import Metal
import MetalKit
import os
import QuartzCore

/// Only a tick requested solely by post-processing can reuse a scene.
enum RenderSceneDemand {
    /// A gesture, a scene animation or continuous rendering needs the full pipeline.
    case updating
    /// Something changed. Draw a new scene and keep it if an effect needs it.
    case invalidated
    /// Try to replay the previous scene. Rebuild it if it is unavailable.
    case unchanged
}

/// The `Render` folder: the frame engine and nothing feature-specific. It
/// owns the frame loop, the render graph and its passes, the frame context
/// and attachments, the subsystem registry, the shared GPU resources and
/// bootstrap, the shared shader headers, post-processing, the offscreen
/// export path and the debug overlay. Every feature's own drawing (its
/// pipelines, shaders, drawers and subsystem) lives in that feature's
/// folder, next to its model and its math, and reaches the frame only
/// through `RenderSubsystem`. No networking or disk cache policy, no style
/// or label policy, no views, gestures or host-app lifecycle.
///
/// Owns the map's Metal frame pipeline: resources, subsystem graph, frame attachments, and the render-loop workflow.
final class RenderFrameEngine {
    // MARK: - Dependencies

    private let persistentContext: RenderPersistentContext

    #if DEBUG
    var persistentContextForTesting: RenderPersistentContext {
        persistentContext
    }

    /// Camera state as the next frame would collect it. Read by
    /// `RenderPresentTimingProbe` so a recorded frame carries the state it was
    /// drawn from, which is what separates "the camera moved backwards" from
    /// "the picture moved backwards".
    var debugCameraSample: (zoom: Double, centerX: Double, centerY: Double) {
        let state = renderCamera.currentCameraState()
        return (state.zoom, state.centerWorldMercator.x, state.centerWorldMercator.y)
    }

    /// Frames the engine refused to render at all, by reason, counted since
    /// launch. Distinct from the skip reasons a rendered frame's diagnostics
    /// carry, which are per-layer ("this layer had nothing to draw") and say
    /// nothing about whether the frame reached the screen.
    private(set) var debugFrameSkipCounts: [String: Int] = [:]
    /// Frames the engine scheduled: the counterpart of the above.
    private(set) var debugScheduledFrameCount = 0
    #endif
    private let renderCamera: FrameCameraStateResolver
    private let presentationStateResolver: MapPresentationStateController
    private let renderGraph: RenderGraph
    private let eventSink: RenderFrameEventSink
    private let passEncoder: RenderFramePassEncoder
    private let postProcessing: PostProcessingSystem
    /// Retain only the textures and output draws, never a drawable, a
    /// command buffer or a frame slot's mutable scene buffers.
    private struct SettledScene {
        let plan: PostProcessingFramePlan
        let camera: ImmersiveMapCameraState
        let padding: ImmersiveMapCameraPadding
        let pixelsPerPoint: CGFloat
        let diagnostics: FrameDiagnostics
        #if DEBUG
        var hud: DebugOverlayHUDSnapshot?
        #endif
    }
    private var settledScene: SettledScene?
    private let visibilityResolver: RenderFrameVisibilityResolver
    private let debugOverlayControls: DebugOverlayControlState

    // MARK: - Settings State

    private var settings: ImmersiveMapSettings
    /// The camera's zoom followed over time (`FrameContext.animatedZoom`),
    /// and the camera jumps it has snapped to.
    private var animatedZoom = AnimatedZoom()
    private var animatedZoomCameraJumpCount = 0
    /// The zoom the relief's collapse reads: the zoom a drag over the
    /// terrain began at while the drag lasts, so the mountains stand
    /// however the arm rides the slopes the drag crosses, then the
    /// camera's zoom, followed over a few frames as `animatedZoom` is, so
    /// the drag's end settles the relief rather than drops it. The appear
    /// fade reads the camera's zoom as it is.

    // MARK: - Frame State

    private let attachments: FrameAttachmentStore
    private let inFlightFramePool = InFlightFramePool(slotsCount: InFlightFramePool.inFlightFramesCount)
    /// Keeps the rendered shadow map alive across frames; see the type.
    private let shadowMapReuse = ShadowMapReuseController()
    /// The country around the camera read off the terrain, smoothed over
    /// the frames (`GroundReliefSurroundings`), and the last frame's
    /// reading, which the render runtime hands to the app.
    private var groundReliefSurroundings = GroundReliefSurroundings()
    private(set) var currentTerrainSurroundings: ImmersiveMapTerrainSurroundings?
    /// The projection of the last frame handed to the GPU: what a point of
    /// the view is turned into a place on the map by, and back, between
    /// frames.
    private(set) var currentScreenProjection: GeoScreenProjectionMath.FrameConstants?
    private let clock: RenderFrameClock
    /// The loader's status last written to the tile trace: the trace takes
    /// a status once per change, not once per frame.
    private var lastTracedTileLoadingStatus: TileLoadingStatusSnapshot?
    /// GPU duration of the most recently completed frame, written on the Metal
    /// completion thread and read on the main thread when the next frame's
    /// diagnostics are built.
    private let lastCompletedGPUFrameDuration = OSAllocatedUnfairLock<TimeInterval>(initialState: 0)

    private(set) var currentDiagnostics: FrameDiagnostics?

    // MARK: - Model and building tiles

    /// The model tiles asked for again
    /// (`ImmersiveMapModelTilesController.refresh()`).
    func refreshModelTiles(completion: @escaping @Sendable (VersionedTileRefreshOutcome) -> Void) {
        persistentContext.refreshModelTiles(completion: completion)
    }

    /// The app gave other tiles, or took its own back, at these addresses.
    func localTilesDidChange(models: [Tile],
                             buildings: [Tile],
                             completion: @escaping @Sendable (VersionedTileRefreshOutcome) -> Void) {
        persistentContext.localTilesDidChange(models: models, buildings: buildings, completion: completion)
    }

    // MARK: - Initialization

    /// `@MainActor`: renderer creation resolves the process-wide
    /// ``SharedRenderResources``, and every production and test creation path
    /// already runs on the main actor.
    @MainActor
    init(layer: CAMetalLayer,
         pinSource: PinRenderSource,
         annotationSource: AnnotationRenderSource,
         sceneModelSource: SceneModelRenderSource,
         layerSource: LayerRenderSource = FixedLayerRenderSource(),
         tileGridSource: TileGridRenderSource = EmptyTileGridRenderSource(),
         modelTileDarknessSource: ModelTileDarknessSource = EmptyModelTileDarknessSource(),
         hiddenModelTileModelsSource: HiddenModelTileModelsSource = EmptyHiddenModelTileModelsSource(),
         localTiles: LocalTileSources = LocalTileSources(),
         styleRuntime: MapStyleRuntime,
         settings: ImmersiveMapSettings,
         debugOverlayControls: DebugOverlayControlState = DebugOverlayControlState(),
         renderCamera: FrameCameraStateResolver,
         presentationStateResolver: MapPresentationStateController,
         eventSink: RenderFrameEventSink,
         tileTraceRecorder: TileTraceRecorder,
         baseLabelTraceRecorder: BaseLabelTraceRecorder,
         clock: RenderFrameClock = RenderFrameWallClock()) throws {
        let persistentContext = try RenderPersistentContext(layer: layer,
                                                            pinSource: pinSource,
                                                            annotationSource: annotationSource,
                                                            sceneModelSource: sceneModelSource,
                                                            layerSource: layerSource,
                                                            tileGridSource: tileGridSource,
                                                            modelTileDarknessSource: modelTileDarknessSource,
                                                            hiddenModelTileModelsSource: hiddenModelTileModelsSource,
                                                            localTiles: localTiles,
                                                            styleRuntime: styleRuntime,
                                                            config: settings,
                                                            eventSink: eventSink,
                                                            tileTraceRecorder: tileTraceRecorder,
                                                            baseLabelTraceRecorder: baseLabelTraceRecorder)
        let attachments = FrameAttachmentStore(metalDevice: persistentContext.metalContext.device,
                                               renderSampleCount: persistentContext.metalContext.renderSampleCount)

        let renderGraph = RenderGraphFactory.makeDefaultGraph(context: persistentContext,
                                                              settings: settings,
                                                              debugOverlayControls: debugOverlayControls,
                                                              shadowMapTextureProvider: { [attachments] in
                                                                  attachments.currentShadowMapTexture
                                                              },
                                                              groundShadowMaskTextureProvider: { [attachments] in
                                                                  attachments.currentGroundShadowMaskTexture
                                                              },
                                                              groundShadeHeightsTextureProvider: { [attachments] in
                                                                  attachments.currentGroundShadeHeightsTexture
                                                              },
                                                              groundShadeCoverageTextureProvider: { [attachments] in
                                                                  attachments.currentGroundShadeCoverageTexture
                                                              })

        self.settings = settings
        self.debugOverlayControls = debugOverlayControls
        self.clock = clock
        self.persistentContext = persistentContext
        self.renderCamera = renderCamera
        self.presentationStateResolver = presentationStateResolver
        self.attachments = attachments
        self.renderGraph = renderGraph
        self.eventSink = eventSink
        let postProcessing = PostProcessingSystem(metalDevice: persistentContext.metalContext.device,
                                                  shared: persistentContext.shared)
        self.postProcessing = postProcessing
        self.passEncoder = RenderFramePassEncoder(attachments: attachments,
                                                  renderGraph: renderGraph,
                                                  postProcessing: postProcessing)
        self.visibilityResolver = RenderFrameVisibilityResolver()
        // The HUD reads the loader's state between frames through this; the
        // reporter is held weakly so a discarded engine's reporter answers
        // nothing rather than living on in the sink.
        if let reporter = persistentContext.tileLoadingStatusReporter {
            eventSink.attachTileLoadingStatus(provider: { [weak reporter] in reporter?.snapshot() })
            reporter.onChange = { [weak eventSink] in eventSink?.tileLoadingStatusDidChange() }
        }
        // Over a terrain the camera looks at a point on it
        // (`GroundReliefFrameState.makeTerrainFollow`).
        followTerrain(settings: settings)
    }

    /// Over a terrain the camera looks at a point on it, by the relief's
    /// clearance and the render world's scale: made with the engine and
    /// again when the settings change.
    private func followTerrain(settings: ImmersiveMapSettings) {
        guard let groundRelief = persistentContext.groundRelief else { return }
        renderCamera.setTerrainFollow(groundRelief.makeTerrainFollow(
            tileSettings: settings.tiles,
            globeRadiusScale: settings.presentation.globeRadiusScale,
            cameraZoom: { [weak renderCamera] in renderCamera?.currentCameraState().zoom ?? 0 }))
    }

    // MARK: - Rendering

    /// Renders one live frame into the drawable the display link delivered
    /// with its update. The drawable arrives pre-acquired and already sized,
    /// so the frame is measured against the texture it actually renders into
    /// and never blocks in `nextDrawable()` mid-encode.
    @discardableResult
    func render(to layer: CAMetalLayer, drawable: any CAMetalDrawable,
                sceneDemand: RenderSceneDemand = .updating) -> Bool {
        updatePresentationSyncMode(layer: layer)
        guard let frameSlotIndex = inFlightFramePool.tryAcquire() else {
            recordSkippedFrame(reason: .inFlightSlotsExhausted)
            return false
        }

        let didSchedule = renderFrame(drawSize: CGSize(width: drawable.texture.width,
                                                       height: drawable.texture.height),
                                      pixelsPerPoint: layer.contentsScale,
                                      frameSlotIndex: frameSlotIndex,
                                      sceneDemand: sceneDemand,
                                      target: FrameRenderTarget(drawable: drawable),
                                      onGPUComplete: nil)
        if didSchedule == false {
            inFlightFramePool.release(slot: frameSlotIndex)
            #if DEBUG
            debugFrameSkipCounts["notScheduled", default: 0] += 1
            #endif
        }
        #if DEBUG
        if didSchedule {
            debugScheduledFrameCount += 1
        }
        #endif
        return didSchedule
    }

    /// SwiftUI annotations are platform views above the Metal layer: their frames
    /// commit with the main-thread CATransaction, while a free-running drawable
    /// presents on its own once the GPU finishes, typically one vsync apart, so
    /// markers visibly detach from their geo points while the camera moves.
    /// While markers exist, the drawable must present inside the transaction
    /// (see `presentFrame`) so map and markers reach the screen in the same
    /// commit; without markers the cheaper free-running present stays.
    private func updatePresentationSyncMode(layer: CAMetalLayer) {
        let needsTransactionSync = persistentContext.annotationSource
            .currentAnnotationProjectionInput.entries.isEmpty == false
        if layer.presentsWithTransaction != needsTransactionSync {
            layer.presentsWithTransaction = needsTransactionSync
        }
    }

    /// Renders one frame into a caller-supplied offscreen texture. Used by the
    /// offline video export; nothing is presented. `onGPUComplete` fires on the
    /// Metal completion thread only when this call returned `true`.
    @discardableResult
    func render(offscreen request: RenderFrameOffscreenRequest) -> Bool {
        guard let frameSlotIndex = inFlightFramePool.tryAcquire() else {
            recordSkippedFrame(reason: .inFlightSlotsExhausted)
            return false
        }

        let didSchedule = renderFrame(drawSize: request.drawSize,
                                      pixelsPerPoint: request.pixelsPerPoint,
                                      frameSlotIndex: frameSlotIndex,
                                      target: FrameRenderTarget(texture: request.texture),
                                      onGPUComplete: request.onGPUComplete)
        if didSchedule == false {
            inFlightFramePool.release(slot: frameSlotIndex)
        }
        return didSchedule
    }

    // MARK: - Settings

    /// An existing animation already has a tick scheduled. Its controls
    /// can change without discarding the textures it will draw over.
    func updatePostProcessingAnimation(_ next: ImmersiveMapSettings.PostProcessingSettings) -> Bool {
        guard settledScene != nil, settings.postProcessing.canUpdateAnimation(to: next) else { return false }
        settings.postProcessing = next
        return true
    }

    func applySettings(_ settings: ImmersiveMapSettings) {
        settledScene = nil
        renderCamera.applyCameraSettings(settings.camera)
        presentationStateResolver.applySettings(settings)
        persistentContext.applySettings(settings)
        if settings.tiles.groundRelief != self.settings.tiles.groundRelief
            || settings.presentation.globeRadiusScale != self.settings.presentation.globeRadiusScale {
            persistentContext.groundRelief?.apply(settings: settings.tiles.groundRelief)
            followTerrain(settings: settings)
        }
        self.settings = settings
    }

    // MARK: - Teardown

    /// Called when this engine is being discarded while the process lives on
    /// (renderer recreation, view-reuse pool drop, export teardown): stops the
    /// tile loader and cuts late event deliveries from in-flight GPU frames,
    /// which would otherwise resurrect state a successor has just reset.
    func prepareForDiscard() {
        persistentContext.tileRenderStore.cancelLoading()
        eventSink.attachTileLoadingStatus(provider: nil)
        persistentContext.tileLoadingStatusReporter?.onChange = nil
        eventSink.invalidateDelivery()
    }

    // MARK: - Memory

    func handleMemoryWarning() {
        settledScene = nil
        renderGraph.handleMemoryWarning()
        attachments.reset()
        postProcessing.releaseResources()
    }

    // MARK: - Frame Workflow

    private func renderFrame(drawSize: CGSize,
                             pixelsPerPoint: CGFloat,
                             frameSlotIndex: Int,
                             sceneDemand: RenderSceneDemand = .updating,
                             target: FrameRenderTarget,
                             onGPUComplete: (@Sendable (Bool) -> Void)?) -> Bool {
        let signposter = MapSignposts.render
        let frameSignpostState = signposter.beginInterval("frame")
        defer { signposter.endInterval("frame", frameSignpostState) }

        let tick = clock.nextFrameTick()
        if sceneDemand == .unchanged, let scene = settledScene,
           scene.camera == renderCamera.currentCameraState(),
           scene.padding == renderCamera.cameraPadding,
           scene.pixelsPerPoint == pixelsPerPoint,
           scene.plan.input.width == target.texture.width,
           scene.plan.input.height == target.texture.height,
           scene.plan.input.pixelFormat == target.texture.pixelFormat {
            return renderAnimation(scene, tick: tick, target: target, frameSlotIndex: frameSlotIndex)
        }
        settledScene = nil
        let collectSignpostState = signposter.beginInterval("stage", "collectInput")
        let collectStart = CACurrentMediaTime()
        let collectedContext = collectInput(drawSize: drawSize,
                                            pixelsPerPoint: pixelsPerPoint,
                                            frameSlotIndex: frameSlotIndex,
                                            frameTick: tick)
        signposter.endInterval("stage", collectSignpostState)
        guard let frameContext = collectedContext else {
            return false
        }
        frameContext.diagnostics.recordStage(.collectInput, duration: CACurrentMediaTime() - collectStart)

        RenderFrameStageMeasurer.measure(.updateScene, diagnostics: frameContext.diagnostics) {
            renderGraph.update(frameContext: frameContext)
        }
        publishDisplayedTilesForDebug(frameContext: frameContext)
        RenderFrameStageMeasurer.measure(.prepareGPU, diagnostics: frameContext.diagnostics) {
            prepareGPU(frameContext: frameContext)
        }
        let encodeSignpostState = signposter.beginInterval("stage", "encodePasses")
        let encodeStart = CACurrentMediaTime()
        let encoded = passEncoder.encode(frameContext: frameContext,
                                         target: target,
                                         settings: settings,
                                         cacheScene: sceneDemand != .updating)
        frameContext.diagnostics.recordStage(.encodePasses, duration: CACurrentMediaTime() - encodeStart)
        signposter.endInterval("stage", encodeSignpostState)

        let presentSignpostState = signposter.beginInterval("stage", "presentFrame")
        let presentStart = CACurrentMediaTime()
        let didSchedule = encoded.didEncode && presentFrame(
            commandBuffer: frameContext.commandBuffer,
            target: target,
            selectionPickData: frameContext.state[SelectionFrameState.self].pickData,
            frameSlotIndex: frameSlotIndex,
            onGPUComplete: onGPUComplete)
        if didSchedule {
            renderGraph.frameCommitted()
            if let plan = encoded.postProcessing, plan.canReplay {
                settledScene = SettledScene(plan: plan, camera: frameContext.mapCameraState,
                                            padding: renderCamera.cameraPadding, pixelsPerPoint: pixelsPerPoint,
                                            diagnostics: frameContext.diagnostics)
            }
        }
        frameContext.diagnostics.recordStage(.presentFrame, duration: CACurrentMediaTime() - presentStart)
        signposter.endInterval("stage", presentSignpostState)

        // The terrain still on its way, for whoever waits for a settled
        // scene (the still capture): the tiles the frame asked the relief
        // for this frame, less the ones in.
        frameContext.diagnostics.setCounter(.pendingTerrainTiles,
                                            value: persistentContext.groundRelief?.pendingTerrainTileCount ?? 0)
        let hasActiveLabelFadeAnimations = frameContext.state[BaseLabelState.self].hasActiveFadeAnimations
            || frameContext.state[RoadLabelState.self].hasActiveFadeAnimations
        let hasActivePinAnimations = frameContext.state[PinState.self].hasActiveAnimations
        let hasActiveSceneModelAnimations = frameContext.state[SceneModelFrameState.self].hasActiveAnimations
        eventSink.applyActivityState(RenderActivityState(labelFadeRenderingActive: hasActiveLabelFadeAnimations,
                                                         pinAnimationRenderingActive: hasActivePinAnimations,
                                                         sceneModelAnimationRenderingActive: hasActiveSceneModelAnimations,
                                                         // A shadow window put off a frame is drawn on the next.
                                                         extrusionRiseRenderingActive: frameContext.state[ExtrusionRiseFrameState.self].isRising
                                                             || frameContext.state[ShadowRenderFrameState.self].isRenderDeferred,
                                                         animatedZoomRenderingActive: animatedZoom.isSettling
                                                             || (persistentContext.groundRelief?.isTransitioning ?? false),
                                                         postProcessingActive: encoded.postProcessing?.isAnimated == true))
        // Independent of `didSchedule`: the animation advanced in `update`
        // whether or not this frame reached a drawable.
        let pathAnimationResults = frameContext.state[SceneModelFrameState.self].pathAnimationResults
        if pathAnimationResults.isEmpty == false {
            eventSink.completeSceneModelPathAnimations(pathAnimationResults)
        }
        // Synchronously and within the same frame: SwiftUI annotation positions must
        // land in the same CA transaction as this frame's present. When didSchedule
        // == false the screen shows the old frame and there is nothing to publish.
        if didSchedule, let annotationProjectionSnapshot = frameContext.state[AnnotationFrameState.self].snapshot {
            eventSink.updateAnnotationProjectionSnapshot(annotationProjectionSnapshot)
        }
        publishDebugOverlayHUDSnapshot(frameContext: frameContext)

        currentDiagnostics = frameContext.diagnostics
        currentTerrainSurroundings = frameContext.terrainSurroundings
        if didSchedule {
            currentScreenProjection = frameContext.screenProjection
        }
        return didSchedule
    }

    private func renderAnimation(_ scene: SettledScene, tick: RenderFrameTick,
                                 target: FrameRenderTarget, frameSlotIndex: Int) -> Bool {
        let diagnostics = FrameDiagnostics(frameIndex: tick.index, frameDeltaTime: tick.deltaTime)
        diagnostics.reuseSceneCounters(from: scene.diagnostics)
        diagnostics.setMeasurement(.gpuFrameDurationMs,
                                   value: lastCompletedGPUFrameDuration.withLock { $0 } * 1000.0)
        currentDiagnostics = diagnostics
        let start = CACurrentMediaTime()
        let effectTick = PostProcessingTick(time: tick.time, settings: settings.postProcessing)
        guard let commandBuffer = persistentContext.metalContext.makeCommandBuffer(),
              passEncoder.encodeAnimation(scene.plan, tick: effectTick, commandBuffer: commandBuffer, target: target) else {
            settledScene = nil
            return false
        }
        let present = CACurrentMediaTime()
        diagnostics.recordStage(.encodePasses, duration: present - start)
        diagnostics.recordMetalPass(.postProcessing, duration: present - start)
        let scheduled = presentFrame(commandBuffer: commandBuffer, target: target, selectionPickData: [],
                                     frameSlotIndex: frameSlotIndex, onGPUComplete: nil)
        diagnostics.recordStage(.presentFrame, duration: CACurrentMediaTime() - present)
        #if DEBUG
        if let hud = scene.hud, eventSink.debugOverlayHUDContentRequest().contains(.stats) {
            eventSink.updateDebugOverlayHUDSnapshot(hud.replacingDiagnostics(diagnostics))
        }
        #endif
        return scheduled
    }

    private func collectInput(drawSize: CGSize,
                              pixelsPerPoint: CGFloat,
                              frameSlotIndex: Int,
                              frameTick: RenderFrameTick) -> FrameContext? {
        let diagnostics = FrameDiagnostics(frameIndex: frameTick.index, frameDeltaTime: frameTick.deltaTime)
        diagnostics.setMeasurement(.gpuFrameDurationMs,
                                   value: lastCompletedGPUFrameDuration.withLock { $0 } * 1000.0)
        let groundRelief = persistentContext.groundRelief

        // The presentation depends on the semantic camera state alone, and
        // the render camera's pose depends on the presentation's phase (the
        // globe proximity), so the presentation resolves first.
        let resolvedPresentation = presentationStateResolver.resolve(cameraState: renderCamera.currentCameraState())
        guard let cameraFrameState = renderCamera.makeFrameState(drawSize: drawSize,
                                                                 pixelsPerPoint: pixelsPerPoint,
                                                                 diagnostics: diagnostics,
                                                                 transition: resolvedPresentation.presentationState.transition) else {
            currentDiagnostics = diagnostics
            return nil
        }

        var services = FrameContextServices(diagnostics: diagnostics,
                                            settings: settings,
                                            baseColors: FrameBaseColors(settings.mapStyle.baseColors,
                                                                        atZoom: cameraFrameState.planningZoom),
                                            now: clock.currentDate())

        // The animated zoom: the camera's followed over a few frames, or
        // snapped to a camera set outright.
        let cameraJumpCount = renderCamera.cameraJumpCount
        let cameraJumped = cameraJumpCount != animatedZoomCameraJumpCount
        animatedZoomCameraJumpCount = cameraJumpCount
        let animatedZoomValue = animatedZoom.advance(toward: cameraFrameState.mapCameraState.zoom,
                                                     deltaTime: frameTick.deltaTime,
                                                     halfLife: settings.camera.animatedZoomHalfLife,
                                                     snap: cameraJumped)
        // The terrain tiles' edges welded to their neighbours' since the
        // last frame, written before this frame's command buffer, on the
        // same queue (`GroundReliefFrameState.beginFrame`).
        groundRelief?.beginFrame(commandQueue: persistentContext.metalContext.commandQueue)
        guard let commandBuffer = persistentContext.metalContext.makeCommandBuffer() else {
            diagnostics.recordSkipReason(.missingCommandBuffer)
            currentDiagnostics = diagnostics
            return nil
        }

        // The ring rules are the debug panel's: an edited rule re-runs
        // the coverage like a camera change would.
        // How far the relief falls and rises about the plane this frame,
        // in world units from the last frame's datum: the coverage reaches
        // the tiles the relief lifts into view (`CoveragePolygonBuilder`).
        var reliefHeights: ClosedRange<Float>?
        // The relief's thresholds read the planning zoom, which a drag
        // over the terrain never moves: through a drag the drawn relief
        // must stand still.
        groundRelief?.setFrame(zoom: cameraFrameState.planningZoom,
                               centerWorldMercator: cameraFrameState.mapCameraState.centerWorldMercator,
                               deltaTime: frameTick.deltaTime,
                               snap: cameraJumped)
        // One rise a metre for every tile this frame, the latitude of the
        // point the camera looks at.
        groundRelief?.setWorldScale(centerWorldMercator: cameraFrameState.mapCameraState.centerWorldMercator,
                                                           renderMapSize: resolvedPresentation.flatRenderState.renderMapSize)
        // The slopes are shaded by the scene's light, which the settings
        // change live, and fade with the distance from the eye, in metres
        // at the frame's zoom. The debug panel drags the fade's curves and
        // the amounts over the style's.
        // The style's hillshade and occlusion are read every frame, so a
        // style changed on an open map shades the slopes at once.
        groundRelief?.setStyle(hillshade: settings.mapStyle.frameLook.hillshade,
                               occlusion: settings.mapStyle.frameLook.terrainOcclusion)
        groundRelief?.setLight(direction: settings.scene.light.direction,
                                                      cameraEye: cameraFrameState.cameraEye,
                                                      fade: debugOverlayControls.hillshadeFade(),
                                                      amounts: debugOverlayControls.hillshadeAmounts())
        // The darkening where the terrain hides the sky, the style's or the
        // debug panel's over it, and the panel's view of it alone.
        groundRelief?.setOcclusion(debugOverlayControls.terrainOcclusion(),
                                                          debugView: debugOverlayControls.terrainOcclusionDebugView())
        // The mountains' shadows, as the settings and the debug panel say.
        groundRelief?.setCastsShadows(settings.tiles.groundRelief.castsShadows
            && debugOverlayControls.reliefCastsShadows() != false)
        // On the terrain and at the datum as the last frame left them, at
        // this frame's rise.
        if let relief = groundRelief?.frame, relief.isActive,
           resolvedPresentation.renderSurfaceMode == .flat,
           let range = relief.heightRangeMetres {
            // At the strength of a mountain: the most any point rises.
            let unitsPerMetre = relief.worldUnitsPerMetre * relief.strength
            reliefHeights = ((range.lowerBound - relief.datumMetres) * unitsPerMetre)
                ... ((range.upperBound - relief.datumMetres) * unitsPerMetre)
        }
        let visibleContent = visibilityResolver.resolve(cameraFrameState: cameraFrameState,
                                                        resolvedPresentation: resolvedPresentation,
                                                        tileSettings: settings.tiles,
                                                        ruleSets: debugOverlayControls.snapshot().ringRuleSets,
                                                        reliefHeights: reliefHeights,
                                                        diagnostics: diagnostics)
        // The relief is drawn from under the point the camera looks at:
        // the terrain there is the frame's datum, so the point lies on the
        // ground at the origin and the pose holds as it is. The clearance
        // over a ridge under the eye is the camera's own business, kept
        // through the zoom (`CameraStateController`), never a lift here.
        // After the coverage, which the camera's own pose decides.
        let cameraMatrices = cameraFrameState.cameraMatrices
        let cameraEye = cameraFrameState.cameraEye
        if let groundRelief {
            // The terrain each ring reads is its rule's, resolved with the
            // coverage (`FlatRingBand.terrainZoom`).
            groundRelief.setBands(resolvedPresentation.renderSurfaceMode == .flat ? visibleContent.flatRingBands : [])
            if resolvedPresentation.renderSurfaceMode == .flat {
                groundRelief.setActive(visibleContent.tileZoomLevel >= groundRelief.fromTileZoom
                                       && groundRelief.isVisible(atZoom: cameraFrameState.planningZoom))
                if let datum = GroundReliefCameraLift.datumMetres(relief: groundRelief.frame,
                                                                  centerWorldMercator: cameraFrameState.mapCameraState.centerWorldMercator,
                                                                  tileZoom: visibleContent.tileZoomLevel) {
                    groundRelief.setDatum(metres: datum)
                }
            } else {
                groundRelief.setActive(false)
                groundRelief.setDatum(metres: 0)
            }
            // Settled: every feature of the frame reads this one relief.
            services.groundRelief = groundRelief.frame
        }
        // How opaque the names and the POIs are at the zoom the labels are
        // planned by: the style's curves, or the debug panel's over them.
        services.labelOpacity = (debugOverlayControls.labelOpacity() ?? settings.mapStyle.frameLook.labelOpacity)
            .frame(atZoom: cameraFrameState.planningZoom)
        // Mountains or a plain around the point the camera looks at, read
        // off the terrain now that the frame knows whether it is on it. A
        // few dozen height lookups on the CPU, nil off the terrain.
        let terrainSurroundings: ImmersiveMapTerrainSurroundings?
        if let relief = services.groundRelief {
            terrainSurroundings = groundReliefSurroundings.update(relief: relief,
                                                                  centerWorldMercator: cameraFrameState.mapCameraState.centerWorldMercator,
                                                                  settings: settings.tiles.groundRelief.surroundings,
                                                                  deltaTime: frameTick.deltaTime)
        } else {
            groundReliefSurroundings.reset()
            terrainSurroundings = nil
        }
        // Resolved once here, so the pass injection and every receiver bind
        // site take the same answer from `ShadowPassGateResolver`.
        let shadowFrameState = shadowMapReuse.resolveFrameState(
            renderSurfaceMode: resolvedPresentation.renderSurfaceMode,
            projectionView: cameraMatrices.projectionView,
            cameraEye: cameraEye,
            centerWorldMercator: cameraFrameState.mapCameraState.centerWorldMercator,
            flatRenderPan: resolvedPresentation.flatRenderState.pan,
            renderMapSize: resolvedPresentation.flatRenderState.renderMapSize,
            // The relief's heights as the coverage reads them: the window
            // reaches the valleys and the summits.
            groundHeights: reliefHeights,
            // The shadow map is no finer than the drawable asks for.
            drawableLongEdge: Int(max(cameraFrameState.drawSize.width, cameraFrameState.drawSize.height)),
            // The strength and the coverages read the zoom the eye sees,
            // so a zoom gesture plays them.
            zoom: animatedZoomValue,
            scene: settings.scene
        )

        return FrameContext(frameIndex: frameTick.index,
                            frameSlotIndex: frameSlotIndex,
                            time: frameTick.time,
                            deltaTime: frameTick.deltaTime,
                            drawSize: cameraFrameState.drawSize,
                            pixelsPerPoint: pixelsPerPoint,
                            viewport: cameraFrameState.viewport,
                            cameraMatrices: cameraMatrices,
                            cameraEye: cameraEye,
                            commandBuffer: commandBuffer,
                            services: services,
                            animatedZoom: animatedZoomValue,
                            planningZoom: cameraFrameState.planningZoom,
                            terrainFollowReport: renderCamera.lastTerrainFollowReport,
                            terrainSurroundings: terrainSurroundings,
                            resolvedPresentation: resolvedPresentation,
                            visibleContent: visibleContent,
                            shadowFrameState: shadowFrameState,
                            shadowMapReuse: shadowMapReuse,
                            diagnostics: diagnostics)
    }

    private func prepareGPU(frameContext: FrameContext) {
        renderGraph.prepareGPU(frameContext: frameContext)

    }

    /// Every rendered frame, for the content the panel shows: the panel is
    /// in step with the frame, one to one, and the frame pays for one
    /// tab's data.
    private func publishDebugOverlayHUDSnapshot(frameContext: FrameContext) {
        // A panel hidden with the map's controls reads nothing.
        guard settings.debug.enableDebugPanel, settings.controls.isHidden == false else {
            return
        }
        let content = eventSink.debugOverlayHUDContentRequest()
        #if DEBUG
        let diagnosticsOverlay: FrameDiagnostics? = content.contains(.stats) ? frameContext.diagnostics : nil
        #else
        let diagnosticsOverlay: FrameDiagnostics? = nil
        #endif
        let tileLoadingStatus = content.contains(.tiles) ? persistentContext.tileLoadingStatusReporter?.snapshot() : nil
        if let tileLoadingStatus, tileLoadingStatus != lastTracedTileLoadingStatus {
            lastTracedTileLoadingStatus = tileLoadingStatus
            persistentContext.tileTraceRecorder.record(
                .tileLoadingStatusSnapshot(frameIndex: frameContext.frameIndex,
                                           snapshot: tileLoadingStatus)
            )
        }
        let snapshot = DebugOverlayHUDSnapshot.make(settings: settings.debug,
                                                    frameContext: frameContext,
                                                    diagnostics: diagnosticsOverlay,
                                                    tileLoadingStatus: tileLoadingStatus,
                                                    buildingTileStore: persistentContext.buildingTileStore,
                                                    residentTiles: persistentContext.tileRenderStore.residentTiles,
                                                    content: content)
        #if DEBUG
        if content.contains(.stats) { settledScene?.hud = snapshot }
        #endif
        eventSink.updateDebugOverlayHUDSnapshot(snapshot)
    }

    private func publishDisplayedTilesForDebug(frameContext: FrameContext) {
        guard let tileLoadingStatusReporter = persistentContext.tileLoadingStatusReporter else {
            return
        }
        let displayedTiles = frameContext.state[TilePlacementState.self].placeTilesContext.tilePlacements
            .map(\.metalTile.tile)
        tileLoadingStatusReporter.recordDisplayedTiles(displayedTiles)
    }

    private func presentFrame(commandBuffer: MTLCommandBuffer?,
                              target: FrameRenderTarget,
                              selectionPickData: [any SelectionPickData],
                              frameSlotIndex: Int,
                              onGPUComplete: (@Sendable (Bool) -> Void)?) -> Bool {
        guard let commandBuffer else {
            return false
        }

        let isLive = target.drawable != nil
        // The handler runs on a Metal thread, so it takes the engine's
        // thread-safe parts and never the engine itself.
        commandBuffer.addCompletedHandler { [lastCompletedGPUFrameDuration, inFlightFramePool, eventSink] completedBuffer in
            // Read the timestamps before entering the lock: withLock takes a
            // @Sendable closure, and MTLCommandBuffer is not Sendable.
            let gpuFrameDuration = completedBuffer.gpuEndTime - completedBuffer.gpuStartTime
            lastCompletedGPUFrameDuration.withLock { $0 = gpuFrameDuration }
            inFlightFramePool.release(slot: frameSlotIndex)
            if isLive, completedBuffer.error != nil {
                // A failed command buffer may have left cached textures unwritten.
                eventSink.invalidate(.externalStateChanged)
            }
            eventSink.updateSelectionPickData(selectionPickData)
            onGPUComplete?(completedBuffer.error == nil)
        }
        if let drawable = target.drawable {
            if drawable.layer.presentsWithTransaction {
                // Markers are on screen: commit, wait until the buffer is
                // scheduled, then present, so the drawable rides the current
                // CATransaction together with the marker view frames set right
                // after `presentFrame` (Apple's transaction-synced pattern).
                commandBuffer.commit()
                commandBuffer.waitUntilScheduled()
                drawable.present()
            } else {
                commandBuffer.present(drawable)
                commandBuffer.commit()
            }
        } else {
            commandBuffer.commit()
        }
        return true
    }

    // MARK: - Diagnostics

    private func recordSkippedFrame(reason: RenderSkipReason) {
        #if DEBUG
        debugFrameSkipCounts[reason.rawValue, default: 0] += 1
        #endif
        let frameTick = clock.nextFrameTick()
        let diagnostics = FrameDiagnostics(frameIndex: frameTick.index, frameDeltaTime: frameTick.deltaTime)
        diagnostics.recordSkipReason(reason)
        diagnostics.recordStage(.collectInput, duration: 0)
        diagnostics.recordStage(.updateScene, duration: 0)
        diagnostics.recordStage(.prepareGPU, duration: 0)
        diagnostics.recordStage(.encodePasses, duration: 0)
        diagnostics.recordStage(.presentFrame, duration: 0)
        currentDiagnostics = diagnostics
    }
}
