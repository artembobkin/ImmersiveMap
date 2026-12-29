// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import CoreGraphics
import Foundation
import OSLog
import QuartzCore

/// Logic shared by the UIKit/AppKit host views for owning the runtime graph and `RenderFrameEngine`:
/// applying settings, syncing controllers, creating and recreating the renderer.
/// The platform view is responsible only for layer, layout, input, and lifecycle events.
@MainActor
final class ImmersiveMapHostRuntime {
    let runtimeGraph: ImmersiveMapRuntimeGraph
    private(set) var renderer: RenderFrameEngine?
    private let metalLayer: CAMetalLayer
    private weak var mapView: ImmersiveMapHostView?
    private let requestsLayout: () -> Void
    private weak var attachedTourVideoRecorder: ImmersiveMapTourVideoRecorder?
    /// Kept for the tour video recorder: the export rasterizes the current
    /// marker views into the video.
    private var currentAnnotationContent: AnnotationViewContent?
    private var powerStateObservers: NotificationObserverBag?
    /// Watches for the archive's depth turning out other than the one the
    /// map was planned by (`TileArchiveDepths.didChange`).
    private var archiveDepthObserver: NotificationObserverBag?
    /// The build of the shared resources the renderer waits for, while the
    /// process has none for the settings' sample count yet; see
    /// `createRenderer`.
    private var pendingRendererCreation: Task<Void, Never>?
    /// Shown in place of the map while no renderer could be built, see
    /// `showRendererUnavailable`.
    private var rendererUnavailableView: RendererUnavailableView?

    private static let logger = Logger(subsystem: "ImmersiveMap", category: "Renderer")

    init(mapView: ImmersiveMapHostView,
         layer: CAMetalLayer,
         settings: ImmersiveMapSettings,
         initialCameraPosition: ImmersiveMapCameraPosition?,
         requestsLayout: @escaping () -> Void) {
        // Planned by the archive's depth as last read (`TileArchiveDepths`).
        let settings = settings.resolvingArchiveDepth()
        self.metalLayer = layer
        self.mapView = mapView
        self.requestsLayout = requestsLayout
        self.runtimeGraph = ImmersiveMapRuntimeGraph(mapView: mapView,
                                                     layer: layer,
                                                     settings: settings,
                                                     initialCameraPosition: initialCameraPosition)
        mapView.applyBackgroundTransparency(settings.scene.space.isTransparent)

        createRenderer(settings: settings,
                       cameraPosition: initialCameraPosition)
        runtimeGraph.cameraRuntime.syncPitchControlValue()
        subscribeToPowerStateNotifications()
        subscribeToArchiveDepthChanges()
    }

    /// When the archive's header names a depth other than the one the map
    /// was planned by, the settings are applied again with it, and the
    /// planner rebuilds what the depth decides.
    private func subscribeToArchiveDepthChanges() {
        archiveDepthObserver = NotificationObserverBag(observers: [
            NotificationCenter.default.addObserver(forName: TileArchiveDepths.didChange,
                                                   object: nil,
                                                   queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.applySettings(self.runtimeGraph.cameraRuntime.currentSettings)
                }
            }
        ])
    }

    /// Thermal pressure and Low Power Mode cap the display-link rates for the
    /// whole lifetime of the host: serious heat drops rendering to 60, critical
    /// to 30, and both (as well as Low Power Mode) revoke ProMotion headroom.
    /// The on-demand pacing contract is untouched: an idle map still renders
    /// nothing at all.
    private func subscribeToPowerStateNotifications() {
        let center = NotificationCenter.default
        powerStateObservers = NotificationObserverBag(observers: [
            center.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification,
                               object: nil,
                               queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.applyCurrentPowerConstraintState()
                }
            },
            center.addObserver(forName: Notification.Name.NSProcessInfoPowerStateDidChange,
                               object: nil,
                               queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.applyCurrentPowerConstraintState()
                }
            }
        ])
        applyCurrentPowerConstraintState()
    }

    private func applyCurrentPowerConstraintState() {
        let processInfo = ProcessInfo.processInfo
        let constraints = RenderLoopPacing.PowerConstraintState.resolve(thermalState: processInfo.thermalState,
                                                                    isLowPowerModeEnabled: processInfo.isLowPowerModeEnabled)
        runtimeGraph.renderRuntime.applyPowerConstraintState(constraints)
    }

    /// Starts the render loop. The `CAMetalDisplayLink` is created from the
    /// host layer here, after `init` has already built the renderer and
    /// stamped the layer's Metal device.
    func start() {
        runtimeGraph.renderRuntime.start(frameDelegate: runtimeGraph.frameRenderDelegate,
                                         layer: metalLayer)
    }

    func requestFrame() {
        runtimeGraph.renderRuntime.requestFrame()
    }

    func handleMemoryPressure() {
        renderer?.handleMemoryWarning()
        // The warning cancels in-flight loads and resets the demand gate;
        // the on-demand loop is asleep at that point, and without an explicit frame
        // the cancelled tiles stay holes until the next gesture - a frame restarts demand.
        requestFrame()
    }

    /// Syncs new parameters from the SwiftUI update hook with the already created host view.
    func update(settings: ImmersiveMapSettings,
                pinsController: ImmersiveMapPinsController?,
                sceneModelsController: ImmersiveMapSceneModelsController? = nil,
                layersController: ImmersiveMapLayersController? = nil,
                tileGridController: ImmersiveMapTileGridController? = nil,
                darknessController: ImmersiveMapDarknessController? = nil,
                modelTilesController: ImmersiveMapModelTilesController? = nil,
                cameraController: ImmersiveMapCameraController?,
                selectionController: ImmersiveMapSelectionController?,
                pinTapAction: ((ImmersiveMapPinTapEvent) -> Void)?,
                sceneModelTapAction: ((ImmersiveMapSceneModelTapEvent) -> Void)? = nil,
                layerTapAction: ((ImmersiveMapLayerTapEvent) -> Void)? = nil,
                frameRenderedAction: ((ImmersiveMapRenderedFrame) -> Void)? = nil,
                terrainSurroundingsAction: ((ImmersiveMapTerrainSurroundings?) -> Void)? = nil,
                annotationContent: AnnotationViewContent?,
                cameraPosition: ImmersiveMapCameraPosition?,
                tourVideoRecorder: ImmersiveMapTourVideoRecorder? = nil,
                debugPanel: ImmersiveMapDebugPanel? = nil) {
        if let debugPanel {
            installDebugPanel(debugPanel)
        }
        applySettings(settings)
        syncControllers(pinsController: pinsController,
                        sceneModelsController: sceneModelsController,
                        cameraController: cameraController,
                        selectionController: selectionController,
                        pinTapAction: pinTapAction,
                        sceneModelTapAction: sceneModelTapAction,
                        layerTapAction: layerTapAction,
                        frameRenderedAction: frameRenderedAction,
                        terrainSurroundingsAction: terrainSurroundingsAction)
        syncLayersController(layersController)
        syncTileGridController(tileGridController)
        syncDarknessController(darknessController)
        syncModelTilesController(modelTilesController)
        syncTourVideoRecorder(tourVideoRecorder)
        updateAnnotationContent(annotationContent)
        runtimeGraph.cameraCommandHandler.applyCameraPosition(cameraPosition)
    }

    /// Attaches the app's layers (`ImmersiveMapLayersController`), nil for
    /// a map that draws none.
    func syncLayersController(_ layersController: ImmersiveMapLayersController?) {
        runtimeGraph.layerRuntime.attachController(layersController,
                                                   selectionHandler: runtimeGraph.selectionHandler,
                                                   renderRuntime: runtimeGraph.renderRuntime)
    }

    /// Attaches the tile grid's controller
    /// (`ImmersiveMapTileGridController`), nil for a map that shows no
    /// grid.
    func syncTileGridController(_ tileGridController: ImmersiveMapTileGridController?) {
        runtimeGraph.tileGridRuntime.attachController(tileGridController,
                                                      renderRuntime: runtimeGraph.renderRuntime)
    }

    /// Attaches the app's darkness (`ImmersiveMapDarknessController`), nil
    /// for a map that takes it from its style.
    func syncDarknessController(_ darknessController: ImmersiveMapDarknessController?) {
        runtimeGraph.darknessRuntime.attachController(darknessController,
                                                      settings: runtimeGraph.cameraRuntime.currentSettings,
                                                      renderRuntime: runtimeGraph.renderRuntime)
    }

    /// Attaches the app's handle on the model tiles
    /// (`ImmersiveMapModelTilesController`), nil for a map that hides none
    /// of their models.
    func syncModelTilesController(_ modelTilesController: ImmersiveMapModelTilesController?) {
        runtimeGraph.modelTilesRuntime.attachController(modelTilesController,
                                                        renderRuntime: runtimeGraph.renderRuntime)
    }

    func updateAnnotationContent(_ annotationContent: AnnotationViewContent?) {
        currentAnnotationContent = annotationContent
        runtimeGraph.annotationRuntime.update(content: annotationContent)
    }

    /// Installs the debug panel over the map, the first time one is given
    /// (`ImmersiveMapRuntimeGraph.installDebugPanel`). The panel edits
    /// live settings (the shadow group), and they take the same road as
    /// any other change.
    func installDebugPanel(_ panel: ImmersiveMapDebugPanel) {
        guard let runtime = runtimeGraph.installDebugPanel(panel) else {
            return
        }
        runtime.onSettingsChangeRequested = { [weak self] requested in
            self?.applySettings(requested)
        }
        runtime.apply(settings: runtimeGraph.cameraRuntime.currentSettings)
        requestsLayout()
    }

    func dismantle() {
        // Parking cancels camera flights, so a path animation cannot outlive the
        // view either: its completion resolves here instead of hanging until the
        // parked view is finally dropped.
        runtimeGraph.sceneModelRuntime.cancelAllPathAnimations()
        syncControllers(pinsController: nil,
                        sceneModelsController: nil,
                        cameraController: nil,
                        selectionController: nil,
                        pinTapAction: nil,
                        sceneModelTapAction: nil,
                        layerTapAction: nil,
                        frameRenderedAction: nil,
                        terrainSurroundingsAction: nil)
        syncLayersController(nil)
        syncTileGridController(nil)
        syncDarknessController(nil)
        syncTourVideoRecorder(nil)
        updateAnnotationContent(nil)
    }


    /// Applies new settings to the map runtime and, via the planner, chooses whether
    /// to update the existing renderer in place or recreate it for changes
    /// that affect caches, prepared data, or GPU resources.
    func applySettings(_ settings: ImmersiveMapSettings) {
        // The debug panel's live edits ride on top: SwiftUI re-sends the app's
        // own value on every update of the hierarchy, which would otherwise
        // revert a slider as soon as anything else on screen changed.
        let settings = (runtimeGraph.debugPanelRuntime?.applyingOverrides(to: settings) ?? settings)
            .resolvingArchiveDepth()
        let currentSettings = runtimeGraph.cameraRuntime.currentSettings
        guard currentSettings != settings else {
            return
        }

        // A slider driving a live effect needs neither a new layout nor a
        // scene invalidation. The display link will pick it up on its next tick.
        if currentSettings.postProcessing != settings.postProcessing,
           currentSettings.postProcessingSettings(settings.postProcessing) == settings,
           renderer?.updatePostProcessingAnimation(settings.postProcessing) == true {
            runtimeGraph.cameraRuntime.updateSettings(settings, notifiesCameraPositionChanged: false)
            runtimeGraph.debugPanelRuntime?.apply(settings: settings)
            return
        }

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: currentSettings,
                                                                   to: settings)
        if currentSettings.scene.space.isTransparent != settings.scene.space.isTransparent {
            mapView?.applyBackgroundTransparency(settings.scene.space.isTransparent)
        }
        runtimeGraph.cameraRuntime.updateSettings(settings,
                                                  notifiesCameraPositionChanged: plan.requiresRendererRecreation == false)
        runtimeGraph.cameraAnimationRuntime.updateSettings()
        runtimeGraph.controlsRuntime.applyAttribution(settings.resolvedAttribution,
                                                      settings: settings.attribution)
        runtimeGraph.controlsRuntime.applyControlZones(settings.camera.controlZones,
                                                       isHidden: settings.controls.isHidden)
        runtimeGraph.debugPanelRuntime?.apply(settings: settings)
        runtimeGraph.darknessRuntime.apply(settings: settings)
        requestsLayout()
        runtimeGraph.renderRuntime.updateRenderLoopSettings(settings.renderLoop)
        if plan.requiresRendererRecreation {
            recreateRenderer(with: settings)
        } else {
            renderer?.applySettings(settings)
        }

        runtimeGraph.cameraRuntime.syncPitchControlValue()
        requestFrame()
    }

    func syncControllers(pinsController newPinsController: ImmersiveMapPinsController?,
                         sceneModelsController newSceneModelsController: ImmersiveMapSceneModelsController? = nil,
                         cameraController newCameraController: ImmersiveMapCameraController?,
                         selectionController newSelectionController: ImmersiveMapSelectionController?,
                         pinTapAction newPinTapAction: ((ImmersiveMapPinTapEvent) -> Void)?,
                         sceneModelTapAction newSceneModelTapAction: ((ImmersiveMapSceneModelTapEvent) -> Void)? = nil,
                         layerTapAction newLayerTapAction: ((ImmersiveMapLayerTapEvent) -> Void)? = nil,
                         frameRenderedAction newFrameRenderedAction: ((ImmersiveMapRenderedFrame) -> Void)? = nil,
                         terrainSurroundingsAction newTerrainSurroundingsAction: ((ImmersiveMapTerrainSurroundings?) -> Void)? = nil) {
        runtimeGraph.pinSelection.tapAction = newPinTapAction
        runtimeGraph.sceneModelSelection.tapAction = newSceneModelTapAction
        runtimeGraph.layerSelection.tapAction = newLayerTapAction
        runtimeGraph.layerRuntime.shapesWanted = newLayerTapAction != nil || newSelectionController != nil
        runtimeGraph.renderRuntime.setFrameRenderedAction(newFrameRenderedAction)
        runtimeGraph.renderRuntime.setTerrainSurroundingsAction(newTerrainSurroundingsAction)
        let shouldUpdatePinsController = runtimeGraph.pinRuntime.isAttachedController(newPinsController) == false
        let shouldUpdateSceneModelsController = runtimeGraph.sceneModelRuntime.isAttachedController(newSceneModelsController) == false
        let shouldUpdateCameraController = runtimeGraph.cameraRuntime.isAttachedController(newCameraController) == false
        guard shouldUpdatePinsController
            || shouldUpdateSceneModelsController
            || shouldUpdateCameraController else {
            runtimeGraph.selectionHandler.syncController(newSelectionController)
            return
        }

        if shouldUpdatePinsController {
            runtimeGraph.pinRuntime.attachController(newPinsController,
                                                        selectionHandler: runtimeGraph.selectionHandler,
                                                        renderRuntime: runtimeGraph.renderRuntime)
        }
        if shouldUpdateSceneModelsController {
            runtimeGraph.sceneModelRuntime.attachController(newSceneModelsController,
                                                            selectionHandler: runtimeGraph.selectionHandler,
                                                            renderRuntime: runtimeGraph.renderRuntime)
        }
        if shouldUpdateCameraController {
            runtimeGraph.cameraRuntime.attachController(newCameraController,
                                                        commandHandler: runtimeGraph.cameraCommandHandler)
        }
        runtimeGraph.selectionHandler.syncController(newSelectionController)
    }

    /// Attaches the tour video recorder with owner-scoped semantics matching
    /// the other controllers: a stale host view's detach never clears the
    /// binding a newer host view has installed.
    func syncTourVideoRecorder(_ newRecorder: ImmersiveMapTourVideoRecorder?) {
        guard attachedTourVideoRecorder !== newRecorder else {
            return
        }
        attachedTourVideoRecorder?.detachRuntime(owner: self)
        attachedTourVideoRecorder = newRecorder
        guard let newRecorder else {
            return
        }
        let runtimeGraph = runtimeGraph
        newRecorder.attachRuntime(
            owner: self,
            context: ImmersiveMapVideoExportAttachContext(
                currentSettings: {
                    runtimeGraph.darknessRuntime.applyingDarkness(to: runtimeGraph.cameraRuntime.currentSettings)
                },
                currentCameraPosition: { runtimeGraph.cameraRuntime.currentCameraPosition() },
                currentPinsController: { runtimeGraph.pinRuntime.currentPinController },
                currentLayersController: { runtimeGraph.layerRuntime.currentLayersController },
                currentAnnotationContent: { [weak self] in self?.currentAnnotationContent }
            )
        )
    }

    /// Creates the renderer for the settings: at once when the process
    /// already holds the shared GPU resources for their sample count (a
    /// prewarm, an earlier map view, a recreation), otherwise after they
    /// are built on a background task, so the first map view of a process
    /// never blocks the main thread on shader pipelines and atlases. Until
    /// the renderer exists the view shows nothing, the camera keeps every
    /// position it is given, and the first frame follows the creation. When
    /// the engine's resources cannot be loaded, the view shows why in place
    /// of the map (`RendererUnavailableView`), and the next creation, on a
    /// settings change that recreates the renderer, tries again.
    private func createRenderer(settings: ImmersiveMapSettings,
                                cameraPosition: ImmersiveMapCameraPosition?) {
        pendingRendererCreation?.cancel()
        pendingRendererCreation = nil
        let sampleCount = settings.postProcessing.multisampleCount
        guard SharedRenderResources.isAvailable(sampleCount: sampleCount) == false else {
            createRendererNow(settings: settings, cameraPosition: cameraPosition)
            return
        }
        pendingRendererCreation = Task { @MainActor [weak self] in
            let failure: (any Error)?
            do {
                _ = try await SharedRenderResources.resources(sampleCount: sampleCount)
                failure = nil
            } catch {
                failure = error
            }
            guard let self, Task.isCancelled == false else {
                return
            }
            self.pendingRendererCreation = nil
            if let failure {
                self.showRendererUnavailable(failure)
                return
            }
            // The settings and the camera may have moved on while the
            // resources were building; the renderer starts from the latest.
            self.createRendererNow(settings: self.runtimeGraph.cameraRuntime.currentSettings,
                                   cameraPosition: self.runtimeGraph.cameraRuntime.cameraPositionForRendererRecreation())
        }
    }

    private func createRendererNow(settings: ImmersiveMapSettings,
                                   cameraPosition: ImmersiveMapCameraPosition?) {
        // A fresh renderer starts with an empty presentation store, so any
        // path animation it would have finished is gone: resolve the app's
        // completions now instead of leaving chains waiting forever.
        runtimeGraph.sceneModelRuntime.cancelAllPathAnimations()
        let renderer: RenderFrameEngine
        do {
            renderer = try runtimeGraph.rendererBuilder.makeRenderer(layer: metalLayer,
                                                                     settings: settings,
                                                                     cameraPosition: cameraPosition)
        } catch {
            showRendererUnavailable(error)
            return
        }
        hideRendererUnavailable()
        self.renderer = renderer
        runtimeGraph.renderRuntime.attachRenderer(renderer)
        runtimeGraph.pinRuntime.markSnapshotDirty()
        runtimeGraph.sceneModelRuntime.markSnapshotDirty()
        requestFrame()
    }

    /// The map cannot draw: says why over the view and in the log, once per
    /// failed creation. The view stays until a renderer is built.
    private func showRendererUnavailable(_ error: any Error) {
        Self.logger.error("ImmersiveMap: the map cannot draw: \(error.localizedDescription, privacy: .public)")
        rendererUnavailableView?.removeFromSuperview()
        guard let mapView else {
            rendererUnavailableView = nil
            return
        }
        let view = RendererUnavailableView(error: error)
        view.frame = mapView.bounds
        mapView.addSubview(view)
        rendererUnavailableView = view
    }

    private func hideRendererUnavailable() {
        rendererUnavailableView?.removeFromSuperview()
        rendererUnavailableView = nil
    }

    private func recreateRenderer(with settings: ImmersiveMapSettings) {
        // An active fly-to is cancelled WITH completion (success == false): a silently
        // swallowed completion hangs fly chains forever (e.g. a camera tour waits
        // on a continuation that would otherwise never resume).
        runtimeGraph.cameraAnimationRuntime.cancelAnimations()
        let cameraPosition = runtimeGraph.cameraRuntime.cameraPositionForRendererRecreation()
        pendingRendererCreation?.cancel()
        pendingRendererCreation = nil
        renderer?.prepareForDiscard()
        runtimeGraph.renderRuntime.detachRenderer()
        renderer = nil
        runtimeGraph.cameraRuntime.clearRenderCamera()
        runtimeGraph.selectionHandler.resetPickDataForRendererRecreation()
        createRenderer(settings: settings,
                       cameraPosition: cameraPosition)
    }

    deinit {
        pendingRendererCreation?.cancel()
        let detachedGraph = runtimeGraph
        Task { @MainActor in
            detachedGraph.cameraAnimationRuntime.reset()
            detachedGraph.pinRuntime.detachController()
            detachedGraph.sceneModelRuntime.cancelAllPathAnimations()
            detachedGraph.sceneModelRuntime.detachController()
            detachedGraph.layerRuntime.detachController()
            detachedGraph.tileGridRuntime.detachController()
            detachedGraph.darknessRuntime.detachController()
            detachedGraph.modelTilesRuntime.detachController()
            detachedGraph.cameraRuntime.detachController()
            detachedGraph.selectionHandler.syncController(nil)
            detachedGraph.renderRuntime.stop()
        }
    }
}

/// Removes its notification observers when deallocated, so a `@MainActor`
/// owner does not have to touch the non-Sendable tokens from its nonisolated
/// deinit.
private final class NotificationObserverBag {
    private let observers: [NSObjectProtocol]

    init(observers: [NSObjectProtocol]) {
        self.observers = observers
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}
