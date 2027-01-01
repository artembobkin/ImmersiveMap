// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

#if canImport(UIKit)

import Metal
import QuartzCore
import UIKit

/// UIKit/Metal host view for ImmersiveMap.
/// Owns the `CAMetalLayer`, UIKit lifecycle, layout, and the bridge for updates
/// from SwiftUI; per-feature state and behavior live in `ImmersiveMapHostRuntime`
/// and its `ImmersiveMapRuntimeGraph`.
public class ImmersiveMapUIView: UIView {
    public override class var layerClass: AnyClass { return CAMetalLayer.self }

    // MARK: - Rendering

    private var hostRuntime: ImmersiveMapHostRuntime!
    // nonisolated(unsafe): written once on main; the nonisolated deinit only
    // removes it from NotificationCenter (removeObserver is thread-safe).
    nonisolated(unsafe) private var memoryWarningObserver: NSObjectProtocol?

    var metalLayer: CAMetalLayer {
        return layer as! CAMetalLayer
    }

    /// Transparent space needs the drawable composited over whatever is behind
    /// the map: UIKit must stop treating the view as fully covering its frame,
    /// otherwise the alpha the frame carries is ignored.
    func applyBackgroundTransparency(_ isTransparent: Bool) {
        isOpaque = isTransparent == false
        backgroundColor = isTransparent ? .clear : nil
        metalLayer.isOpaque = isTransparent == false
    }

    /// The touches lying on the map (`trackTouches`).
    private var touchesDown: Set<ObjectIdentifier> = []

    // MARK: - Controllers

    var runtimeGraph: ImmersiveMapRuntimeGraph { hostRuntime.runtimeGraph }
    var gestureController: MapGestureController { runtimeGraph.gestureController }
    var renderRuntime: ImmersiveMapRenderRuntime { runtimeGraph.renderRuntime }
    var viewportRuntime: ImmersiveMapViewportRuntime { runtimeGraph.viewportRuntime }
    var pinRuntime: ImmersiveMapPinRuntime { runtimeGraph.pinRuntime }
    var annotationRuntime: ImmersiveMapAnnotationRuntime { runtimeGraph.annotationRuntime }
    var controlsRuntime: ImmersiveMapControlsRuntime { runtimeGraph.controlsRuntime }
    var cameraRuntime: ImmersiveMapCameraRuntime { runtimeGraph.cameraRuntime }
    var cameraCommandHandler: ImmersiveMapCameraCommandHandler { runtimeGraph.cameraCommandHandler }
    var interactionRuntime: ImmersiveMapInteractionRuntime { runtimeGraph.interactionRuntime }
    var cameraAnimationRuntime: ImmersiveMapCameraAnimationRuntime { runtimeGraph.cameraAnimationRuntime }
    var selectionHandler: ImmersiveMapSelectionHandler { runtimeGraph.selectionHandler }
    var tapHandler: ImmersiveMapTapHandler { runtimeGraph.tapHandler }
    var rendererBuilder: ImmersiveMapRendererBuilder { runtimeGraph.rendererBuilder }

    // MARK: - Initialization

    /// A map view out of an archive (a storyboard, a nib) draws by the
    /// day's style file, the one the engine ships, and there is no view
    /// where that file cannot be read: a map has no settings but a file's.
    required init?(coder: NSCoder) {
        guard let settings = try? ImmersiveMapStyleFile.day.settings() else {
            return nil
        }
        super.init(coder: coder)
        setup(settings: settings,
              initialCameraPosition: nil)
    }

    public convenience init(frame: CGRect,
                            settings: ImmersiveMapSettings,
                            pinsController: ImmersiveMapPinsController? = nil,
                            cameraPosition: ImmersiveMapCameraPosition? = nil) {
        self.init(frame: frame,
                  settings: settings,
                  pinsController: pinsController,
                  cameraPosition: cameraPosition,
                  cameraController: nil,
                  selectionController: nil,
                  pinTapAction: nil)
    }

    init(frame: CGRect,
         settings: ImmersiveMapSettings,
         pinsController: ImmersiveMapPinsController?,
         sceneModelsController: ImmersiveMapSceneModelsController? = nil,
         cameraPosition: ImmersiveMapCameraPosition?,
         cameraController: ImmersiveMapCameraController?,
         selectionController: ImmersiveMapSelectionController?,
         pinTapAction: ((ImmersiveMapPinTapEvent) -> Void)?,
         sceneModelTapAction: ((ImmersiveMapSceneModelTapEvent) -> Void)? = nil,
         layerTapAction: ((ImmersiveMapLayerTapEvent) -> Void)? = nil,
         frameRenderedAction: ((ImmersiveMapRenderedFrame) -> Void)? = nil,
         terrainSurroundingsAction: ((ImmersiveMapTerrainSurroundings?) -> Void)? = nil,
         annotationContent: AnnotationViewContent? = nil) {
        super.init(frame: frame)
        setup(settings: settings,
              initialCameraPosition: cameraPosition)
        hostRuntime.syncControllers(pinsController: pinsController,
                                    sceneModelsController: sceneModelsController,
                                    cameraController: cameraController,
                                    selectionController: selectionController,
                                    pinTapAction: pinTapAction,
                                    sceneModelTapAction: sceneModelTapAction,
                                    layerTapAction: layerTapAction,
                                    frameRenderedAction: frameRenderedAction,
                                    terrainSurroundingsAction: terrainSurroundingsAction)
        hostRuntime.updateAnnotationContent(annotationContent)
    }

    private func setup(settings: ImmersiveMapSettings,
                       initialCameraPosition: ImmersiveMapCameraPosition?) {
        metalLayer.contentsScale = UIScreen.main.scale
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.hostRuntime?.handleMemoryPressure()
            }
        }

        hostRuntime = ImmersiveMapHostRuntime(mapView: self,
                                              layer: metalLayer,
                                              settings: settings,
                                              initialCameraPosition: initialCameraPosition,
                                              requestsLayout: { [weak self] in
                                                  self?.setNeedsLayout()
                                              })
        hostRuntime.start()
    }

    // MARK: - Layout

    /// A finger coming down stops the map where it glides, as a list stops
    /// under a finger, and keeps the frames coming while it lies on the map
    /// (`RenderLoopPacing.Activity.touchDown`). The recognizers see the touch
    /// as ever.
    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        gestureController.touchCameDown()
        trackTouches(touches, areDown: true)
        super.touchesBegan(touches, with: event)
    }

    public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        trackTouches(touches, areDown: false)
        super.touchesEnded(touches, with: event)
    }

    /// A recognizer that takes the touch cancels it here, and the gesture
    /// keeps the frames coming from then on (`updateTouchDownRendering`).
    public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        trackTouches(touches, areDown: false)
        super.touchesCancelled(touches, with: event)
    }

    private func trackTouches(_ touches: Set<UITouch>, areDown: Bool) {
        for touch in touches {
            if areDown {
                touchesDown.insert(ObjectIdentifier(touch))
            } else {
                touchesDown.remove(ObjectIdentifier(touch))
            }
        }
        updateTouchDownRendering()
    }

    /// Keeps the frames coming while fingers lie on the map: the touches the
    /// view still has, or two fingers a recognizer took from it. Those move
    /// the camera only once they show what they do, and a display link
    /// paused for that wait would lose the first frame of the movement.
    func updateTouchDownRendering() {
        renderRuntime.setTouchDownRenderingActive(touchesDown.isEmpty == false
            || gestureController.isTwoFingerTouchUnderWay)
    }

    public override func layoutSubviews() {
        super.layoutSubviews()

        let didChangeDrawableSize = viewportRuntime.layout(layer: metalLayer,
                                                           bounds: bounds,
                                                           contentsScale: metalLayer.contentsScale)
        if didChangeDrawableSize {
            requestFrame()
        }

        controlsRuntime.layout(in: bounds,
                               safeAreaInsets: safeAreaInsets)
        runtimeGraph.debugPanelRuntime?.layout(in: bounds,
                                               safeAreaTopInset: safeAreaInsets.top)
        annotationRuntime.layout(in: bounds)
    }

    // MARK: - Updates

    /// Synchronizes fresh parameters from SwiftUI `updateUIView` with the already created UIKit/Metal view.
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
        hostRuntime.update(settings: settings,
                           pinsController: pinsController,
                           sceneModelsController: sceneModelsController,
                           layersController: layersController,
                           tileGridController: tileGridController,
                           darknessController: darknessController,
                           modelTilesController: modelTilesController,
                           cameraController: cameraController,
                           selectionController: selectionController,
                           pinTapAction: pinTapAction,
                           sceneModelTapAction: sceneModelTapAction,
                           layerTapAction: layerTapAction,
                           frameRenderedAction: frameRenderedAction,
                           terrainSurroundingsAction: terrainSurroundingsAction,
                           annotationContent: annotationContent,
                           cameraPosition: cameraPosition,
                           tourVideoRecorder: tourVideoRecorder,
                           debugPanel: debugPanel)
    }

    func dismantle() {
        hostRuntime.dismantle()
    }

    /// Dismantle driven by SwiftUI teardown: detaches app-owned state and, when
    /// view reuse is enabled, parks this view for the next `ImmersiveMapView`
    /// to adopt warm instead of releasing the renderer.
    func dismantleForReuse() {
        let viewReuse = cameraRuntime.currentSettings.viewReuse
        // Animations are cancelled BEFORE the controllers detach: a flight
        // completion fired after detach would queue any follow-up command in
        // the app's controller and replay it onto the next screen.
        cameraAnimationRuntime.cancelAnimations()
        dismantle()
        guard viewReuse.isEnabled else {
            return
        }
        // A parked view must idle. Interaction sources stuck by an interrupted
        // gesture are cleared, the declared camera position is forgotten (the
        // adopting screen's declaration must re-apply even when equal), and
        // the render loop is gated off so the display link stays paused no
        // matter what invalidations arrive.
        interactionRuntime.resetForParking()
        touchesDown.removeAll()
        renderRuntime.setTouchDownRenderingActive(false)
        cameraRuntime.clearAppliedCameraPositionForReuse()
        renderRuntime.setParked(true)
        ImmersiveMapHostViewPool.shared.park(self, timeToLive: viewReuse.parkedTimeToLive)
    }

    /// Rewires an adopted (previously parked) view for a new `ImmersiveMapView`:
    /// the regular update path reconciles settings and controllers, so adoption
    /// behaves like an update of a live view rather than a fresh build.
    func prepareForAdoption(settings: ImmersiveMapSettings,
                            pinsController: ImmersiveMapPinsController?,
                            sceneModelsController: ImmersiveMapSceneModelsController?,
                            cameraPosition: ImmersiveMapCameraPosition?,
                            cameraController: ImmersiveMapCameraController?,
                            selectionController: ImmersiveMapSelectionController?,
                            pinTapAction: ((ImmersiveMapPinTapEvent) -> Void)?,
                            sceneModelTapAction: ((ImmersiveMapSceneModelTapEvent) -> Void)? = nil,
                            layerTapAction: ((ImmersiveMapLayerTapEvent) -> Void)? = nil,
                            frameRenderedAction: ((ImmersiveMapRenderedFrame) -> Void)? = nil,
                            terrainSurroundingsAction: ((ImmersiveMapTerrainSurroundings?) -> Void)? = nil,
                            annotationContent: AnnotationViewContent?) {
        hostRuntime.update(settings: settings,
                           pinsController: pinsController,
                           sceneModelsController: sceneModelsController,
                           cameraController: cameraController,
                           selectionController: selectionController,
                           pinTapAction: pinTapAction,
                           sceneModelTapAction: sceneModelTapAction,
                           layerTapAction: layerTapAction,
                           frameRenderedAction: frameRenderedAction,
                           terrainSurroundingsAction: terrainSurroundingsAction,
                           annotationContent: annotationContent,
                           cameraPosition: cameraPosition)
        renderRuntime.setParked(false)
        setNeedsLayout()
        requestFrame()
    }

    func requestFrame() {
        hostRuntime.requestFrame()
    }

    #if DEBUG
    var hostRuntimeForTesting: ImmersiveMapHostRuntime {
        hostRuntime
    }
    #endif


    // MARK: - Cleanup

    deinit {
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
    }
}

#endif
