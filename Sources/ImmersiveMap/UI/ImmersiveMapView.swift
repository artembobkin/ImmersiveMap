// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// The `UI` folder: the public SwiftUI surface, the platform host views
// (`ImmersiveMapUIView` on iOS, `ImmersiveMapNSView` on macOS, unified as
// `ImmersiveMapHostView`) and, under `Runtime`, the runtimes that connect
// gestures, camera commands, selection, settings, tiles and the render
// driver to the engine. A feature's public handle (the pins', the scene
// models' and the layers' controllers, the selection's) lives in that
// feature's folder, and `Runtime` holds only the view's side of it: the
// runtime that attaches the controller to this view. Platform code lives in per-platform files under `#if
// canImport(UIKit)` and `#if os(macOS)`, never `targetEnvironment(macCatalyst)`.
// No Metal pipelines or render graph internals (`Render`), no tile parsing,
// styling or caching, no label policy, no host-app delegates or
// launch environment, no keys or secrets.

public struct ImmersiveMapView: View {
    /// The settings the map draws by: a style file's, changed by the
    /// modifiers. Nil where the file gave none (`styleFileError`), and the
    /// view then says why in the map's place.
    var settings: ImmersiveMapSettings?
    /// Why there are no settings: a file the engine ships whose resource
    /// could not be read.
    private var styleFileError: ImmersiveMapStyleFileError?
    private var cameraPosition: ImmersiveMapCameraPosition?
    private var pinsController: ImmersiveMapPinsController?
    private var sceneModelsController: ImmersiveMapSceneModelsController?
    private var layersController: ImmersiveMapLayersController?
    private var tileGridController: ImmersiveMapTileGridController?
    private var darknessController: ImmersiveMapDarknessController?
    private var modelTilesController: ImmersiveMapModelTilesController?
    private var cameraController: ImmersiveMapCameraController?
    private var cameraUIControls: CameraUIControls?
    /// The controller the camera buttons drive when the app attaches none:
    /// a controller is the app's handle on the camera from code, the
    /// buttons are a modifier of their own (`enableCameraUIControls`), and
    /// one must not need the other.
    @State private var builtInCameraController = ImmersiveMapCameraController()
    private var selectionController: ImmersiveMapSelectionController?
    private var pinTapAction: ((ImmersiveMapPinTapEvent) -> Void)?
    private var sceneModelTapAction: ((ImmersiveMapSceneModelTapEvent) -> Void)?
    private var layerTapAction: ((ImmersiveMapLayerTapEvent) -> Void)?
    private var frameRenderedAction: ((ImmersiveMapRenderedFrame) -> Void)?
    private var terrainSurroundingsAction: ((ImmersiveMapTerrainSurroundings?) -> Void)?
    private var annotationContent: AnnotationViewContent?
    private var tourVideoRecorder: ImmersiveMapTourVideoRecorder?
    /// The debug panel to install over the map (`debugPanel(_:zoomBadge:)`).
    private var debugPanel: ImmersiveMapDebugPanel?

    /// A map drawn by a style file: the day or the night the engine ships
    /// (`.day`, `.night`), or a file of the app's own. The file is the one
    /// source of the map's settings, so a map is always made from one, and
    /// the modifiers change its values from the app's code. Everything
    /// else is a modifier too: the camera (`cameraPosition(_:)`,
    /// `cameraController(_:)`), the pins (`pins(_:)`) and the selection
    /// (`selection(_:)`) among them.
    ///
    /// A file of the engine's whose resource cannot be read leaves the map
    /// without settings, and the view says so in the map's place.
    public init(styleFile: ImmersiveMapStyleFile = .day) {
        switch styleFile.contents {
        case .success(let settings):
            self.settings = settings
        case .failure(let error):
            styleFileError = error
        }
    }

    /// A map with `settings`, which came from a style file
    /// (`ImmersiveMapSettings(styleFile:)`).
    public init(settings: ImmersiveMapSettings) {
        self.settings = settings
    }

    /// The body tree is identity-stable under any combination of modifiers:
    /// toggling `enableCameraUIControls` must not change the tree type,
    /// otherwise SwiftUI destroys and recreates the entire platform map view
    /// (renderer, caches, controller bindings).
    @ViewBuilder
    public var body: some View {
        StyleFileGate(settings: settings, error: styleFileError) { settings in
            map(settings: settings)
        }
    }

    private func map(settings: ImmersiveMapSettings) -> some View {
        let cameraController = resolvedCameraController
        return ImmersiveMapUIViewRepresentable(settings: settings,
                                        pinsController: pinsController,
                                        sceneModelsController: sceneModelsController,
                                        layersController: layersController,
                                        tileGridController: tileGridController,
                                        darknessController: darknessController,
                                        modelTilesController: modelTilesController,
                                        cameraPosition: cameraPosition,
                                        cameraController: cameraController,
                                        selectionController: selectionController,
                                        pinTapAction: pinTapAction,
                                        sceneModelTapAction: sceneModelTapAction,
                                        layerTapAction: layerTapAction,
                                        frameRenderedAction: frameRenderedAction,
                                        terrainSurroundingsAction: terrainSurroundingsAction,
                                        annotationContent: annotationContent,
                                        tourVideoRecorder: tourVideoRecorder,
                                        debugPanel: debugPanel)
            .immersiveMapCameraControlsOverlay(
                isEnabled: isCameraUIControlsEnabled && settings.controls.isHidden == false,
                camera: cameraController,
                initialCameraPosition: cameraPosition ?? Self.defaultCameraControlsPosition,
                maximumPitch: cameraUIControls?.maximumPitch ?? settings.camera.maximumPitch
            )
    }

    private var isCameraUIControlsEnabled: Bool {
        cameraUIControls?.isEnabled ?? false
    }

    /// The app's controller, or with the camera buttons on and no
    /// controller of the app's the built-in one, so the buttons work on
    /// a bare `ImmersiveMapView().enableCameraUIControls()`. Without the
    /// buttons and without a controller none is attached, as before.
    private var resolvedCameraController: ImmersiveMapCameraController? {
        cameraController ?? (isCameraUIControlsEnabled ? builtInCameraController : nil)
    }

}

#if canImport(UIKit)
private struct ImmersiveMapUIViewRepresentable: UIViewRepresentable {
    let settings: ImmersiveMapSettings
    let pinsController: ImmersiveMapPinsController?
    let sceneModelsController: ImmersiveMapSceneModelsController?
    let layersController: ImmersiveMapLayersController?
    let tileGridController: ImmersiveMapTileGridController?
    let darknessController: ImmersiveMapDarknessController?
    let modelTilesController: ImmersiveMapModelTilesController?
    let cameraPosition: ImmersiveMapCameraPosition?
    let cameraController: ImmersiveMapCameraController?
    let selectionController: ImmersiveMapSelectionController?
    let pinTapAction: ((ImmersiveMapPinTapEvent) -> Void)?
    let sceneModelTapAction: ((ImmersiveMapSceneModelTapEvent) -> Void)?
    let layerTapAction: ((ImmersiveMapLayerTapEvent) -> Void)?
    let frameRenderedAction: ((ImmersiveMapRenderedFrame) -> Void)?
    let terrainSurroundingsAction: ((ImmersiveMapTerrainSurroundings?) -> Void)?
    let annotationContent: AnnotationViewContent?
    let tourVideoRecorder: ImmersiveMapTourVideoRecorder?
    let debugPanel: ImmersiveMapDebugPanel?

    public func makeUIView(context: Context) -> ImmersiveMapUIView {
        // Adopt a parked view when reuse is on: renderer and tile cache come
        // back warm, and the update path reconciles the settings.
        if settings.viewReuse.isEnabled,
           let adopted = ImmersiveMapHostViewPool.shared.adopt() {
            adopted.prepareForAdoption(settings: settings,
                                       pinsController: pinsController,
                                       sceneModelsController: sceneModelsController,
                                       cameraPosition: cameraPosition,
                                       cameraController: cameraController,
                                       selectionController: selectionController,
                                       pinTapAction: pinTapAction,
                                       sceneModelTapAction: sceneModelTapAction,
                                       layerTapAction: layerTapAction,
                                       frameRenderedAction: frameRenderedAction,
                                       terrainSurroundingsAction: terrainSurroundingsAction,
                                       annotationContent: annotationContent)
            return adopted
        }
        let uiView = ImmersiveMapUIView(frame: .zero,
                                        settings: settings,
                                        pinsController: pinsController,
                                        sceneModelsController: sceneModelsController,
                                        cameraPosition: cameraPosition,
                                        cameraController: cameraController,
                                        selectionController: selectionController,
                                        pinTapAction: pinTapAction,
                                        sceneModelTapAction: sceneModelTapAction,
                                        layerTapAction: layerTapAction,
                                        frameRenderedAction: frameRenderedAction,
                                        terrainSurroundingsAction: terrainSurroundingsAction,
                                        annotationContent: annotationContent)
        return uiView
    }

    public func updateUIView(_ uiView: ImmersiveMapUIView, context: Context) {
        uiView.update(settings: settings,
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

    public static func dismantleUIView(_ uiView: ImmersiveMapUIView, coordinator: ()) {
        uiView.dismantleForReuse()
    }
}
#elseif canImport(AppKit)
private struct ImmersiveMapUIViewRepresentable: NSViewRepresentable {
    let settings: ImmersiveMapSettings
    let pinsController: ImmersiveMapPinsController?
    let sceneModelsController: ImmersiveMapSceneModelsController?
    let layersController: ImmersiveMapLayersController?
    let tileGridController: ImmersiveMapTileGridController?
    let darknessController: ImmersiveMapDarknessController?
    let modelTilesController: ImmersiveMapModelTilesController?
    let cameraPosition: ImmersiveMapCameraPosition?
    let cameraController: ImmersiveMapCameraController?
    let selectionController: ImmersiveMapSelectionController?
    let pinTapAction: ((ImmersiveMapPinTapEvent) -> Void)?
    let sceneModelTapAction: ((ImmersiveMapSceneModelTapEvent) -> Void)?
    let layerTapAction: ((ImmersiveMapLayerTapEvent) -> Void)?
    let frameRenderedAction: ((ImmersiveMapRenderedFrame) -> Void)?
    let terrainSurroundingsAction: ((ImmersiveMapTerrainSurroundings?) -> Void)?
    let annotationContent: AnnotationViewContent?
    let tourVideoRecorder: ImmersiveMapTourVideoRecorder?
    let debugPanel: ImmersiveMapDebugPanel?

    public func makeNSView(context: Context) -> ImmersiveMapNSView {
        // Adopt a parked view when reuse is on: renderer and tile cache come
        // back warm, and the update path reconciles the settings.
        if settings.viewReuse.isEnabled,
           let adopted = ImmersiveMapHostViewPool.shared.adopt() {
            adopted.prepareForAdoption(settings: settings,
                                       pinsController: pinsController,
                                       sceneModelsController: sceneModelsController,
                                       cameraPosition: cameraPosition,
                                       cameraController: cameraController,
                                       selectionController: selectionController,
                                       pinTapAction: pinTapAction,
                                       sceneModelTapAction: sceneModelTapAction,
                                       layerTapAction: layerTapAction,
                                       frameRenderedAction: frameRenderedAction,
                                       terrainSurroundingsAction: terrainSurroundingsAction,
                                       annotationContent: annotationContent)
            return adopted
        }
        let nsView = ImmersiveMapNSView(frame: .zero,
                                        settings: settings,
                                        pinsController: pinsController,
                                        sceneModelsController: sceneModelsController,
                                        cameraPosition: cameraPosition,
                                        cameraController: cameraController,
                                        selectionController: selectionController,
                                        pinTapAction: pinTapAction,
                                        sceneModelTapAction: sceneModelTapAction,
                                        layerTapAction: layerTapAction,
                                        frameRenderedAction: frameRenderedAction,
                                        terrainSurroundingsAction: terrainSurroundingsAction,
                                        annotationContent: annotationContent)
        return nsView
    }

    public func updateNSView(_ nsView: ImmersiveMapNSView, context: Context) {
        nsView.update(settings: settings,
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

    public static func dismantleNSView(_ nsView: ImmersiveMapNSView, coordinator: ()) {
        nsView.dismantleForReuse()
    }
}
#endif

public extension ImmersiveMapView {

    /// Builds the GPU resources every map view in the process shares (the
    /// shader library and its pipeline states, which is where the device
    /// compiles the shaders on the first launch after an install or an
    /// update, the text atlases, the marker and globe geometry) ahead of
    /// the first map view, off the main thread. Call it once at app
    /// launch, before a screen with a map is likely: the first map view
    /// then appears with its renderer at once instead of waiting for it,
    /// and an app that skips the call loses nothing but that, since the
    /// first view builds the same resources on its own background task and
    /// shows its first frame when they are ready. Returns when the
    /// resources are built; a second call, or a map view created while the
    /// build runs, waits for the same build. Safe to call from any task.
    ///
    /// - Parameter settings: the settings the map views will use; only the
    ///   multisample count of ``ImmersiveMapSettings/PostProcessingSettings``
    ///   selects a resource set.
    static func prewarm(settings: ImmersiveMapSettings) async {
        await SharedRenderResources.prewarm(sampleCount: settings.postProcessing.multisampleCount)
    }

    /// The same for the map views of a style file. A file of the engine's
    /// whose resource cannot be read builds nothing: the map view says why
    /// in the map's place.
    static func prewarm(styleFile: ImmersiveMapStyleFile = .day) async {
        guard let settings = try? styleFile.settings() else { return }
        await prewarm(settings: settings)
    }

    func pins(_ controller: ImmersiveMapPinsController?) -> ImmersiveMapView {
        var view = self
        view.pinsController = controller
        return view
    }

    /// Attaches 3D scene models anchored at geo coordinates. Models render
    /// inside the map world pass (with depth: hidden behind the globe horizon
    /// and, in solid building mode, behind buildings) in flat, globe, and the
    /// morph between them. See ``ImmersiveMapSceneModelsController``.
    func sceneModels(_ controller: ImmersiveMapSceneModelsController?) -> ImmersiveMapView {
        var view = self
        view.sceneModelsController = controller
        return view
    }

    /// Where the camera stands when the map appears. Nil leaves the camera
    /// where it is, as a map view adopted warm keeps it (`viewReuse`).
    ///
    ///     ImmersiveMapView()
    ///         .cameraPosition(ImmersiveMapCameraPosition(latitudeDegrees: 48.8584,
    ///                                                    longitudeDegrees: 2.2945,
    ///                                                    zoom: 16))
    func cameraPosition(_ position: ImmersiveMapCameraPosition?) -> ImmersiveMapView {
        var view = self
        view.cameraPosition = position
        return view
    }

    /// Attaches a controller to drive the camera from the app's code: jumps,
    /// flights, following a path, and the camera's position read back. The
    /// on-screen camera buttons need none (`enableCameraUIControls`).
    func cameraController(_ controller: ImmersiveMapCameraController?) -> ImmersiveMapView {
        var view = self
        view.cameraController = controller
        return view
    }

    /// Shows the on-screen camera buttons, the bearing and the pitch, on
    /// their own or beside a controller of the app's (`cameraController`),
    /// which they then drive.
    ///
    ///     ImmersiveMapView()
    ///         .enableCameraUIControls()
    ///
    /// - Parameter maximumPitch: how far the pitch button tilts, in radians
    ///   from straight down. Nil is the camera's own ceiling
    ///   (`CameraSettings.maximumPitch`).
    func enableCameraUIControls(_ isEnabled: Bool = true,
                                maximumPitch: Float? = nil) -> ImmersiveMapView {
        var view = self
        view.cameraUIControls = CameraUIControls(isEnabled: isEnabled, maximumPitch: maximumPitch)
        return view
    }

    /// Restricts the zoom levels the camera can reach. Gestures, zoom commands
    /// and camera flights are all clamped to the range, so a minimum above the
    /// globe-to-flat transition keeps the map flat for good.
    ///
    ///     ImmersiveMapView()
    ///         .zoomRange(minimum: 3, maximum: 18)
    ///
    /// An omitted bound is left as configured.
    func zoomRange(minimum: Double? = nil, maximum: Double? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.zoomRange(minimum: minimum, maximum: maximum)
        return view
    }

    /// How fast the animated zoom follows the camera's: the seconds in
    /// which it closes half of what is left of the way. The camera's zoom
    /// is the fact of a frame, and the tiles, the rings and the camera's
    /// pose read it as it is. What dresses the frame by the zoom (the
    /// styles' zoom fades, the labels' reach) reads the
    /// animated one, and the relief's collapse a zoom held through a drag and
    /// then followed the same way, so a zoom that jumps in one frame, as
    /// it does over a relief when the point the camera looks at drops off
    /// a ridge onto the plain below, dresses the frame over a few frames
    /// rather than at once. A camera set outright snaps it. Zero makes the
    /// two one.
    ///
    ///     ImmersiveMapView()
    ///         .animatedZoom(halfLife: 0.3)
    ///
    /// See `ImmersiveMapSettings.CameraSettings.animatedZoomHalfLife`.
    func animatedZoom(halfLife: Double) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.animatedZoom(halfLife: halfLife)
        return view
    }

    /// Restricts the tilt angles the camera can reach, in radians from straight
    /// down. Gestures, camera commands and flights are all clamped to the range
    /// on both surfaces alike; a minimum above the maximum yields to it.
    ///
    ///     ImmersiveMapView()
    ///         .pitchRange(minimum: 0.3, maximum: 1.1)
    ///
    /// An omitted bound is left as configured.
    func pitchRange(minimum: Float? = nil, maximum: Float? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.pitchRange(minimum: minimum, maximum: maximum)
        return view
    }

    /// Caps how far the camera may rotate away from north, in radians, symmetric
    /// around it, on both surfaces. `nil` (as in the engine's style files) leaves rotation
    /// unbounded. With a `globeBearingLimit` the cap becomes the widest the
    /// globe's window opens instead of the full half turn.
    ///
    ///     ImmersiveMapView()
    ///         .bearingLimit(.pi / 2)   // at most a quarter turn from north
    ///         .bearingLimit(nil)       // unbounded again
    func bearingLimit(_ maximumAbsoluteBearing: Float?) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.bearingLimit(maximumAbsoluteBearing)
        return view
    }

    /// Narrows how far a zoomed-out globe may rotate away from north: at zoom 0
    /// at most `minimum` radians, opening linearly to the `bearingLimit` (or
    /// the half turn) at `unlockZoom`. Off in the engine's style files, so the globe turns as
    /// freely as the flat map.
    ///
    ///     ImmersiveMapView()
    ///         .globeBearingLimit(minimum: .pi / 12, unlockZoom: 6)
    func globeBearingLimit(minimum: Float, unlockZoom: Double) -> ImmersiveMapView {
        globeBearingLimit(ImmersiveMapSettings.CameraSettings.GlobeBearingLimit(minimumAbsoluteBearing: minimum,
                                                                                unlockZoom: unlockZoom))
    }

    /// Sets or clears (`nil`) the globe's zoom-dependent rotation window.
    func globeBearingLimit(_ limit: ImmersiveMapSettings.CameraSettings.GlobeBearingLimit?) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.globeBearingLimit(limit)
        return view
    }

    /// Tunes the pull that keeps a zoomed-out globe upright, north up and
    /// seen from straight above, a value left out staying as the style
    /// file has it (and nothing changing where the file has no pull and
    /// one of the two is left out). Across `zoomRange` the
    /// bearing and the pitch the camera may rest at close in, from the
    /// camera's own limits at the upper bound to upright at the lower bound
    /// and below it. A camera outside that is eased back, halving what is
    /// left every `halfLife` seconds: zooming out straightens the globe on
    /// the way, and a rotation past the allowed bearing springs back when
    /// the fingers let go.
    ///
    ///     ImmersiveMapView()
    ///         .globeUprightPull(zoomRange: 2...5, halfLife: 0.3)
    func globeUprightPull(zoomRange: ClosedRange<Double>? = nil,
                          halfLife: Double? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.globeUprightPull(zoomRange: zoomRange, halfLife: halfLife)
        return view
    }

    /// Sets the globe's upright pull, or turns it off with `nil`: the globe
    /// then keeps any bearing and pitch at every zoom.
    ///
    ///     ImmersiveMapView()
    ///         .globeUprightPull(nil)
    func globeUprightPull(_ pull: ImmersiveMapSettings.CameraSettings.GlobeUprightPull?) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.globeUprightPull(pull)
        return view
    }

    /// Holds the camera to a geographic region while keeping the globe. Up to
    /// the lower bound of `pullZoomRange` the whole world is open, so the
    /// zoomed-out globe turns freely. Across the range the area the map
    /// center belongs in closes in on the region along `pullCurve`, and from
    /// the upper bound it is the region itself. With an elastic
    /// `edgeBehavior` the camera may leave the area, and a pull that grows
    /// with the distance draws it back all the time, during a gesture too. `.hard` makes the edge a wall that
    /// gestures, camera commands and flights all stop at. Flights always
    /// land inside the area. A west longitude greater than the east one
    /// spans the antimeridian.
    ///
    ///     ImmersiveMapView()
    ///         .cameraBounds(southWest: GeoCoordinate(latitude: 55.57, longitude: 37.36),
    ///                       northEast: GeoCoordinate(latitude: 55.92, longitude: 37.86),
    ///                       pullZoomRange: 1...2,
    ///                       pullCurve: .init(x1: 0.2, y1: 0.8, x2: 0.4, y2: 1),
    ///                       edgeBehavior: .elastic(maximumStretch: 150, pullHalfLife: 0.3, pullProgression: 2))
    func cameraBounds(southWest: GeoCoordinate,
                      northEast: GeoCoordinate,
                      pullZoomRange: ClosedRange<Double>,
                      pullCurve: ImmersiveMapSettings.CameraSettings.Bounds.PullCurve,
                      edgeBehavior: ImmersiveMapSettings.CameraSettings.Bounds.EdgeBehavior) -> ImmersiveMapView {
        cameraBounds(ImmersiveMapSettings.CameraSettings.Bounds(southWest: southWest,
                                                                northEast: northEast,
                                                                pullZoomRange: pullZoomRange,
                                                                pullCurve: pullCurve,
                                                                edgeBehavior: edgeBehavior))
    }

    /// Sets or clears (`nil`, the whole world) the region the camera is held to.
    func cameraBounds(_ bounds: ImmersiveMapSettings.CameraSettings.Bounds?) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.cameraBounds(bounds)
        return view
    }

    /// Moves the point the camera looks at off the middle of the view: it
    /// is the centre of the view's bounds inset by `padding`, in points.
    /// The globe's centre on the sphere and the camera's target on the
    /// flat map sit there, and the gestures turn, tilt and zoom about it.
    /// The whole view is still drawn. For a map under a sheet, give the
    /// sheet's height as the bottom:
    ///
    ///     ImmersiveMapView()
    ///         .cameraPadding(ImmersiveMapCameraPadding(bottom: sheetHeight))
    ///
    /// A padding larger than the view puts the centre outside it, which
    /// shows the planet rising from an edge:
    ///
    ///     ImmersiveMapView()
    ///         .cameraPosition(ImmersiveMapCameraPosition(latitudeDegrees: 8, longitudeDegrees: 18, zoom: 2))
    ///         .cameraPadding(ImmersiveMapCameraPadding(top: 900))
    ///
    /// A change here applies at once. To animate it, fly the camera
    /// (`ImmersiveMapCameraController.fly(to:padding:options:completion:)`).
    /// A padding the controller has set stays until this one changes.
    func cameraPadding(_ padding: ImmersiveMapCameraPadding) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.cameraPadding(padding)
        return view
    }

    /// Sets how fast a tilt drag tilts, and which way: the multiple of the
    /// pitch range that a drag across the full view height sweeps. Applies to
    /// the two-finger vertical drag on touch platforms and to the tilt drag
    /// (right button, or Option-drag) on macOS. Positive tilts as the fingers
    /// pull down, negative inverts the drag so pulling up tilts instead, and
    /// zero leaves the drag without effect. The engine's style files have 2: half the view
    /// height covers the whole pitch range.
    ///
    ///     ImmersiveMapView()
    ///         .tiltGestureSensitivity(3)    // faster
    ///         .tiltGestureSensitivity(-2)   // inverted
    ///         .tiltGestureSensitivity(0)    // tilt drags do nothing
    func tiltGestureSensitivity(_ sensitivity: Float) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.tiltGestureSensitivity(sensitivity)
        return view
    }

    /// Sets how fast the two-finger rotation turns the map, and which way:
    /// the radians of bearing per radian the fingers turn. Applies to the
    /// rotation gesture on touch screens and on the macOS trackpad. Positive
    /// turns the map with the fingers, as the system maps do, negative
    /// inverts it so the map turns against them, and zero leaves the gesture
    /// without effect. The engine's style files have 0.6.
    ///
    ///     ImmersiveMapView()
    ///         .rotationGestureSensitivity(1)      // map follows the fingers exactly
    ///         .rotationGestureSensitivity(-0.6)   // inverted
    ///         .rotationGestureSensitivity(0)      // rotation gesture does nothing
    func rotationGestureSensitivity(_ sensitivity: Float) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.rotationGestureSensitivity(sensitivity)
        return view
    }

    /// Turns the double tap zoom on or off: the double tap, or the double
    /// click on macOS, that zooms the map in by one level toward the
    /// point. On in the engine's style files. While it is on, a single tap waits for the
    /// system's double tap interval before it acts, and two quick taps on
    /// one place are the zoom and not two taps. Turn it off where a tap
    /// must act at once and a second tap on the same place must count: on
    /// a tile grid, the first tap then selects a tile immediately and the
    /// next deselects it.
    ///
    ///     ImmersiveMapView()
    ///         .tileGrid(grid)
    ///         .doubleTapZoom(isEnabled: false)
    ///
    /// The map still zooms by the pinch, the scroll and the zoom control.
    /// Applies live.
    func doubleTapZoom(isEnabled: Bool) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.doubleTapZoom(isEnabled: isEnabled)
        return view
    }

    /// Sets how far the cursor may move between the press and the release
    /// of a mouse button and still make a click, in points, on macOS. A
    /// drag of the map begins only past it, so a click made with a moving
    /// hand picks what is under it and does not shift the map. The
    /// engine's style files have 4. Raise it for a mouse that slips under a click, lower
    /// it for a drag that answers sooner. Touch screens use the system's
    /// own tolerance. Applies live.
    func tapMovementTolerance(points: Float) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.tapMovementTolerance(points: points)
        return view
    }

    /// Controls reuse of dismantled map views (on in the engine's style files). When the screen
    /// with this map goes away, the platform view (renderer, GPU tile cache,
    /// text atlases) is parked briefly and the next `ImmersiveMapView` adopts
    /// it warm, so switching between map screens skips the first-frame rebuild.
    /// An adopted view keeps its previous camera unless this view provides an
    /// explicit camera position or an attached camera controller.
    ///
    ///     ImmersiveMapView()
    ///         .viewReuse(false)   // always build a fresh renderer
    func viewReuse(_ isEnabled: Bool = true) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.viewReuse(isEnabled)
        return view
    }

    func viewReuseSettings(_ viewReuse: ImmersiveMapSettings.ViewReuseSettings) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.viewReuseSettings(viewReuse)
        return view
    }

    /// The invisible one-thumb camera drag zones in the bottom corners:
    /// dragging in the bottom leading corner tilts the camera, dragging in the
    /// bottom trailing one zooms. Both are off in the engine's style files: a
    /// zone captures the drags that would otherwise pan the map there and
    /// nothing on screen announces it, so turn one on only where the corner
    /// holds none of the app's own controls.
    ///
    ///     ImmersiveMapView()
    ///         .cameraControlZones(pitch: true, zoom: true) // both
    ///         .cameraControlZones(pitch: false)            // zoom only
    ///
    /// Touch platforms only; the modifier is accepted and ignored on macOS.
    /// Pointer scroll zoom (trackpad, mouse wheel) is independent of these zones.
    func cameraControlZones(pitch: Bool = true, zoom: Bool = true) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.cameraControlZones(pitch: pitch, zoom: zoom)
        return view
    }

    func selection(_ controller: ImmersiveMapSelectionController?) -> ImmersiveMapView {
        var view = self
        view.selectionController = controller
        return view
    }

    /// Attaches a tour video recorder to this map. The recorder exports camera
    /// tours offline using the map's current configuration (tile source,
    /// style, labels, pins); see ``ImmersiveMapTourVideoRecorder``.
    func tourVideoRecorder(_ recorder: ImmersiveMapTourVideoRecorder?) -> ImmersiveMapView {
        var view = self
        view.tourVideoRecorder = recorder
        return view
    }

    /// Calls `action` on every tap on a pin.
    /// Works without ``ImmersiveMapSelectionController``: the event arrives even
    /// when selection is not used, and again on a tap on an already selected marker.
    func onPinTap(_ action: @escaping (ImmersiveMapPinTapEvent) -> Void) -> ImmersiveMapView {
        var view = self
        view.pinTapAction = action
        return view
    }

    /// Calls `action` on every tap that lands on a 3D scene model.
    ///
    /// The tap is tested against the model's bounding box exactly where the
    /// frame drew it, so it follows the model through flat mode, the globe, the
    /// morph between them, and any animation; a model hidden behind the globe
    /// horizon is not hittable. When models overlap, the one nearest the camera
    /// wins, and a pin over a model takes the tap first. A model too
    /// small to aim at grows to a 44 pt touch target.
    ///
    /// Works without ``ImmersiveMapSelectionController``: the event arrives even
    /// when selection is not used, and again on a tap on an already selected model.
    func onSceneModelTap(_ action: @escaping (ImmersiveMapSceneModelTapEvent) -> Void) -> ImmersiveMapView {
        var view = self
        view.sceneModelTapAction = action
        return view
    }

    /// Called on every tap that lands on a shape of a layer of the app's
    /// data (`ImmersiveMapLayersController`), with the layer, the shape's
    /// id and the place under the tap. The shapes of the layer drawn last
    /// come first, and within a layer its points, then its lines, then its
    /// zones. A zone is hit in its fill, or on its outline when it has no
    /// fill. A thin line and a small point grow to a touch target. An
    /// pin or a model over a shape takes the tap first.
    ///
    /// Works without ``ImmersiveMapSelectionController``: the event arrives even
    /// when selection is not used, and again on a tap on an already selected shape.
    func onLayerTap(_ action: @escaping (ImmersiveMapLayerTapEvent) -> Void) -> ImmersiveMapView {
        var view = self
        view.layerTapAction = action
        return view
    }

    /// Calls `action` on the main thread once per frame the map draws on
    /// screen, right after the frame's command buffer was committed to the
    /// GPU; see ``ImmersiveMapRenderedFrame`` for what the event carries and
    /// what moment it marks. Rendering is on-demand, so a still map delivers
    /// nothing: the frames come while the camera moves, labels fade or tiles
    /// arrive. Offscreen rendering (video export, still capture) never
    /// reports here.
    ///
    /// The action runs inside the frame's display-link callback: keep it to
    /// bookkeeping (a counter, a timestamp, a ring buffer) and hand anything
    /// heavier to a later turn of the run loop, or it delays the next frame.
    func onFrameRendered(_ action: @escaping (ImmersiveMapRenderedFrame) -> Void) -> ImmersiveMapView {
        var view = self
        view.frameRenderedAction = action
        return view
    }

    /// Calls `action` on the main thread when the country around the point
    /// the camera looks at changes between mountains and a plain, or in
    /// how mountainous it reads (``ImmersiveMapTerrainSurroundings``): with
    /// the first frame, then with every change, and with nil when the map
    /// leaves the terrain (the relief disabled, collapsed by the zoom, or
    /// the globe on screen). For the effects an app turns on in the
    /// mountains, a mountain atmosphere for one:
    ///
    ///     ImmersiveMapView()
    ///         .onTerrainSurroundingsChange { surroundings in
    ///             inMountains = surroundings?.kind == .mountains
    ///         }
    ///         .atmosphereSettings(inMountains ? mountainAir : plainAir)
    ///
    /// The reading is tuned with `terrainSurroundings(...)` and shown live on
    /// the debug panel's Relief tab. The action runs inside the frame's
    /// display-link callback, after the frame committed: setting SwiftUI
    /// state there is fine, heavier work goes to a later turn of the run loop.
    func onTerrainSurroundingsChange(_ action: @escaping (ImmersiveMapTerrainSurroundings?) -> Void) -> ImmersiveMapView {
        var view = self
        view.terrainSurroundingsAction = action
        return view
    }

    /// Declarative SwiftUI annotations bound to geo coordinates.
    /// The content is repositioned on every rendered frame (flat, globe and
    /// the morph between them); beyond the globe's horizon the marker fades
    /// out by alpha. Touches inside a marker are handled by the content itself
    /// (Button, onTapGesture); touches outside the markers go to the map.
    /// A repeated call replaces the previous set entirely. Z-order equals the
    /// collection order: the last element is on top.
    func annotations<Items: RandomAccessCollection, Content: View>(
        _ items: Items,
        coordinate: (Items.Element) -> GeoCoordinate,
        anchor: UnitPoint = .center,
        @ViewBuilder content: (Items.Element) -> Content
    ) -> ImmersiveMapView where Items.Element: Identifiable {
        var view = self
        view.annotationContent = AnnotationViewContent(
            anchor: anchor,
            items: items.map { item in
                AnnotationViewItem(id: AnyHashable(item.id),
                               coordinate: coordinate(item),
                               content: AnyView(content(item)))
            }
        )
        return view
    }

    /// SwiftUI annotations whose items can be compared. A marker whose item
    /// is equal to what it was keeps its view untouched, so an update that
    /// adds or removes a few markers costs those few, however many stay.
    /// Prefer it for many markers or a set that changes often.
    ///
    /// The view is made from the item alone: when it also reads state the
    /// item does not hold, a change of that state does not reach a marker
    /// whose item stayed equal. Put what the view shows into the item.
    func annotations<Items: RandomAccessCollection, Content: View>(
        _ items: Items,
        coordinate: (Items.Element) -> GeoCoordinate,
        anchor: UnitPoint = .center,
        @ViewBuilder content: (Items.Element) -> Content
    ) -> ImmersiveMapView where Items.Element: Identifiable & Equatable {
        var view = self
        view.annotationContent = AnnotationViewContent(
            anchor: anchor,
            items: items.map { item in
                AnnotationViewItem(id: AnyHashable(item.id),
                               coordinate: coordinate(item),
                               content: AnyView(content(item)),
                               element: AnnotationElement(item))
            }
        )
        return view
    }

    func renderLoopSettings(_ renderLoop: ImmersiveMapSettings.RenderLoopSettings) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.renderLoopSettings(renderLoop)
        return view
    }

    func cameraSettings(_ camera: ImmersiveMapSettings.CameraSettings) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.cameraSettings(camera)
        return view
    }

    func presentationSettings(_ presentation: ImmersiveMapSettings.PresentationSettings) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.presentationSettings(presentation)
        return view
    }

    /// Whether the map is a globe at low zoom. On in the engine's style files: the world is
    /// a sphere until the camera zooms in and unrolls it into the plane.
    /// Off, the world is the Mercator plane at every zoom, with no sphere,
    /// no morph and no stars, and the flat map's sky and haze from zoom 0
    /// up. Applies live; stills and video exports of the same settings come
    /// out flat too.
    ///
    /// `airHandoverStart` and `airHandoverEnd` are where in the unroll, as
    /// fractions `0...1` of the transition window, the globe's air (the
    /// atmosphere over space and the stars) gives way to the plane's (the
    /// sky over the map's colour, the world tile under the far ground):
    /// 0.7 to 0.9 in the engine's style files, the end where the unroll's geometry is a
    /// finished plane. An omitted value is left as configured:
    ///
    ///     ImmersiveMapView()
    ///         .globe(airHandoverStart: 0.6, airHandoverEnd: 0.85)
    ///
    /// See `ImmersiveMapSettings.PresentationSettings`.
    func globe(isEnabled: Bool = true,
               airHandoverStart: Float? = nil,
               airHandoverEnd: Float? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.globe(isEnabled: isEnabled,
                                            airHandoverStart: airHandoverStart,
                                            airHandoverEnd: airHandoverEnd)
        return view
    }

    /// Points the map at a PMTiles archive, in place of the hosted tiles:
    ///
    ///     ImmersiveMapView()
    ///         .tileArchive(URL(string: "https://tiles.example.com/planet.pmtiles")!)
    ///
    /// The archive is one file of MVT tiles (PMTiles v3, gzip or
    /// uncompressed), read over HTTP range requests, so any static host
    /// serves it. The query string is sent as written, so a key can live in
    /// the URL. Credentials that travel as headers go in `headers`, added to
    /// every archive request:
    ///
    ///     .tileArchive(URL(string: "https://tiles.example.com/planet.pmtiles")!,
    ///                  headers: ["Authorization": "Bearer xxx"])
    ///
    /// The source is only where bytes come from. How they are parsed and drawn
    /// is configured separately by `.mapStyle(_:)`: the
    /// `ProtomapsBasemapMapStyle` of a style file draws Protomaps basemap tiles, and any
    /// other schema pairs the archive with
    /// `VectorTileMapStyle(style:schema:)`.
    ///
    /// An archive may be replaced under the same URL. The engine notices by
    /// the ETag the host gives the file, checked once a session, and loads
    /// again the tiles it kept from the older upload. A host that sends no
    /// ETag needs a new URL for a new archive.
    ///
    /// A file URL reads the archive from disk, which is how an app ships a
    /// map in its bundle and renders it with no network at all:
    ///
    ///     .tileArchive(Bundle.main.url(forResource: "city", withExtension: "pmtiles")!)
    ///
    /// The map reads how deep the archive goes from its header, and asks
    /// for no tile deeper. The archive's data credit is stated with
    /// `attributionSettings`.
    func tileArchive(_ archiveURL: URL,
                     headers: [String: String] = [:]) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.tileArchive(archiveURL, headers: headers)
        return view
    }

    /// Points the map at tiles by address, each at a URL of its own:
    ///
    ///     ImmersiveMapView()
    ///         .tileURLTemplate("https://tiles.example.com/{z}/{x}/{y}.mvt", maximumZoom: 14)
    ///
    /// The template is a URL with `{z}`, `{x}` and `{y}` in it, of MVT tiles
    /// in the XYZ scheme, and `maximumZoom` is the deepest zoom there are
    /// tiles at: the map asks for none deeper, and stretches those past it.
    /// The query string is sent as written, so a key can live in the URL,
    /// and `headers` are added to every request, for credentials that travel
    /// as headers. An HTTP 204 or 404 is a tile with nothing in it.
    ///
    /// The hosted tiles come this way in the engine's style files
    /// (`ImmersiveMapTilesService.tileURLTemplate`). Tiles at addresses suit
    /// a CDN, which keeps the ones people look at. One file on a static host,
    /// or in the app's bundle, is `tileArchive(_:headers:)`.
    ///
    /// The map keeps the tiles it has read on disk under the template, so
    /// new data is best put under a new one: a date or a version in the path.
    func tileURLTemplate(_ template: String,
                         maximumZoom: Int,
                         headers: [String: String] = [:]) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.tileURLTemplate(template, maximumZoom: maximumZoom, headers: headers)
        return view
    }

    func mapStyle<S: ImmersiveMapMapStyle>(_ mapStyle: S) -> ImmersiveMapView {
        self.mapStyle(AnyImmersiveMapMapStyle(mapStyle))
    }

    /// Draws the map by another style file: the file's settings take the
    /// place of the view's, every one of them, so the modifiers before it
    /// are left behind and the ones after it change the file's values. See
    /// `ImmersiveMapStyleFile`.
    func styleFile(_ styleFile: ImmersiveMapStyleFile) -> ImmersiveMapView {
        var view = self
        switch styleFile.contents {
        case .success(let settings):
            view.settings = settings
            view.styleFileError = nil
        case .failure(let error):
            view.settings = nil
            view.styleFileError = error
        }
        return view
    }

    /// Changes the theme of the built-in style the style file draws by:
    /// the file's colours and label looks with a few differences made in
    /// code. Nothing changes on a map that draws another style.
    ///
    ///     ImmersiveMapView()
    ///         .mapTheme { theme in
    ///             theme.layers.water = [0.60, 0.78, 0.92, 1]
    ///         }
    ///
    /// A colour is a curve of the camera zoom (`ImmersiveMapRGBACurve`):
    /// an array literal is one colour at every zoom, and a dictionary by
    /// zoom gives the stops it runs between,
    /// `[6.7: [0.6, 0.78, 0.95, 1], 6.9: [0.07, 0.13, 0.2, 1]]`.
    func mapTheme(_ change: (inout ProtomapsBasemapTheme) -> Void) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.mapTheme(change)
        return view
    }

    /// The built-in style in a theme of the app's own. A concrete
    /// overload, so the built-in style is passed without a type erasure.
    func mapStyle(_ mapStyle: ProtomapsBasemapMapStyle) -> ImmersiveMapView {
        self.mapStyle(AnyImmersiveMapMapStyle(mapStyle))
    }

    func mapStyle(_ mapStyle: AnyImmersiveMapMapStyle) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.mapStyle(mapStyle)
        return view
    }

    /// Attaches the app's own data drawn over the map
    /// (`ImmersiveMapLayersController`): zones (polygons), lines and points,
    /// from GeoJSON files or Swift values. The data is registered with the
    /// controller under a name, and its layers say which of it to draw and
    /// how. They lie on the ground of the globe and the flat map, over the
    /// roads and under the names painted on the map and the buildings. The
    /// app changes them through the controller, from any thread. A source
    /// is read when a layer first draws it, and a layer is prepared, both
    /// off the main thread.
    ///
    ///     @State private var layers = ImmersiveMapLayersController()
    ///
    ///     ImmersiveMapView()
    ///         .layers(layers)
    ///         .task {
    ///             layers.register("districts", geoJSONFile: districtsURL)
    ///             layers.register("sensors", identity: "v1", points: sensors.map { ImmersiveMapPoint(coordinate: $0) })
    ///             layers.set([
    ///                 ImmersiveMapLayer(source: "districts"),
    ///                 ImmersiveMapLayer(source: "sensors", pointStyle: ImmersiveMapPointStyle(radiusPoints: 3))
    ///             ])
    ///         }
    ///
    /// Nil detaches the controller, and the map draws no layer. See
    /// ``ImmersiveMapLayer``.
    func layers(_ controller: ImmersiveMapLayersController?) -> ImmersiveMapView {
        var view = self
        view.layersController = controller
        return view
    }

    /// Shows the tile grid and attaches the app's handle on it: the
    /// borders of the XYZ tiles over the ground, each tile's numbers
    /// written inside it, drawn over everything the map draws, and a tap
    /// on a tile selecting or deselecting it (or another gesture, and one
    /// tile at a time, by `tileGridSettings(selectionGesture:selectionMode:)`).
    /// The controller holds the selected tiles and reports every change:
    ///
    ///     @State private var grid = ImmersiveMapTileGridController()
    ///
    ///     ImmersiveMapView()
    ///         .tileGrid(grid)
    ///         .tileGridSettings(zoomRange: 15...15)
    ///         .onAppear {
    ///             grid.onSelectionChanged = { change in
    ///                 print(change.selectedTiles)
    ///             }
    ///         }
    ///
    /// The grid names squares of the ground, not the tiles the map loads,
    /// so it shows the tiles of any zoom whatever the archive holds. Which
    /// tiles it shows and how it looks is `tileGridSettings(zoomRange:...)`,
    /// and what a tap may select is
    /// `tileGridSelection(limit:selectableBounds:)`. For a tap that selects
    /// at once, and a second tap on the same tile that deselects it however
    /// soon it comes, turn the double tap zoom off
    /// (`doubleTapZoom(isEnabled:)`), or select by the double tap itself.
    /// While the grid shows,
    /// a tap on a tile is the grid's: it ends the selection of
    /// `selection(_:)` as a tap on the bare map does, and the background
    /// tap callbacks do not fire for it. Nil detaches the controller, and
    /// the map shows no grid. See ``ImmersiveMapTileGridController``.
    func tileGrid(_ controller: ImmersiveMapTileGridController?) -> ImmersiveMapView {
        var view = self
        view.tileGridController = controller
        return view
    }

    /// Attaches a controller that sets how dark it is on the map while it
    /// runs, one number from 0 for the day to 1 for the night: the 3D
    /// models of the model tiles darken with it, and their windows light
    /// up and go out.
    ///
    ///     @State private var darkness = ImmersiveMapDarknessController()
    ///
    ///     ImmersiveMapView()
    ///         .darkness(darkness)
    ///         .onAppear { darkness.setDarkness(0.4) }
    ///
    /// The number can change on every frame and nothing is loaded again
    /// for it. It holds over the style file's and through a change of the
    /// style, until `useStyleDarkness()`. Nil detaches the controller, and
    /// the style's darkness holds. A map whose hour does not change needs
    /// no controller, see `modelLighting(darkness:nightTint:lights:)`. See
    /// ``ImmersiveMapDarknessController``.
    func darkness(_ controller: ImmersiveMapDarknessController?) -> ImmersiveMapView {
        var view = self
        view.darknessController = controller
        return view
    }

    /// Attaches a controller that hides single 3D models of the model
    /// tiles by their ids while the map runs, for an app that stands a
    /// model of its own in the place of one.
    ///
    ///     @State private var modelTiles = ImmersiveMapModelTilesController()
    ///
    ///     ImmersiveMapView()
    ///         .modelTiles(modelTiles)
    ///         .onAppear { modelTiles.setHiddenModelIDs(["way/123"]) }
    ///
    /// A change applies to the next frame and loads nothing. Nil detaches
    /// the controller, and every model draws. See
    /// ``ImmersiveMapModelTilesController``.
    func modelTiles(_ controller: ImmersiveMapModelTilesController?) -> ImmersiveMapView {
        var view = self
        view.modelTilesController = controller
        return view
    }

    /// Replaces the whole group of the tile grid's settings. See
    /// ``ImmersiveMapSettings/TileGridSettings``.
    func tileGridSettings(_ tileGrid: ImmersiveMapSettings.TileGridSettings) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.tileGridSettings(tileGrid)
        return view
    }

    /// Which tiles the grid of `tileGrid(_:)` shows and how it looks. An
    /// omitted value is left as configured, so a value set here never
    /// resets the others:
    ///
    ///     ImmersiveMapView()
    ///         .tileGrid(grid)
    ///         .tileGridSettings(zoomRange: 12...15, lineWidthPoints: 2)
    ///
    /// - Parameters:
    ///   - zoomRange: The zooms whose tiles the grid shows: the tiles of
    ///     the camera's zoom clamped into the range, so `15...15` shows the
    ///     zoom 15 tiles alone at any camera zoom. Every zoom in the engine's style files.
    ///   - minimumTileScreenPoints: The grid hides while a tile is narrower
    ///     on screen than this, and the far tiles under a tilted camera
    ///     fade by it. 48 in the engine's style files.
    ///   - labelMinimumTileScreenPoints: The texts hide while a tile is
    ///     narrower on screen than this. 96 in the engine's style files.
    ///   - maximumDrawnTiles: The most tiles drawn in a frame, the nearest
    ///     to where the camera looks first. 512 in the engine's style files.
    ///   - lineColor: The color of the borders.
    ///   - lineWidthPoints: The width of a border, the same at every zoom.
    ///   - labelColor: The color of the text.
    ///   - labelHaloColor: The color of the outline round the text.
    ///   - labelHaloWidthPoints: The width of that outline, 0 for none.
    ///   - selectedFillColor: The color laid over a selected tile.
    ///   - labelFormat: What is written inside a tile: `.zxy`, `.xyz` or
    ///     `.hidden`. `ImmersiveMapTileGridController.labelProvider` takes
    ///     its place.
    ///   - labelMaximumWidthShare: The widest the text may be, as a share
    ///     of the tile's width. The text is sized to the tile.
    ///   - labelMaximumHeightShare: The tallest the text may be, as a
    ///     share of the tile's height.
    ///   - isTapSelectionEnabled: Whether the user can select and
    ///     deselect tiles on the map at all.
    ///   - selectionGesture: The gesture that selects and deselects a
    ///     tile: `.tap`, `.doubleTap` (a double click on macOS, and the
    ///     double tap then does not zoom the map) or `.secondaryTap` (the
    ///     right button on macOS, a long press on a touch screen).
    ///   - selectionMode: `.multiple` for any number of selected tiles,
    ///     `.single` for one, which the gesture on another tile moves.
    ///
    /// Applies live.
    func tileGridSettings(zoomRange: ClosedRange<Int>? = nil,
                          minimumTileScreenPoints: Float? = nil,
                          labelMinimumTileScreenPoints: Float? = nil,
                          maximumDrawnTiles: Int? = nil,
                          lineColor: SIMD4<Float>? = nil,
                          lineWidthPoints: Float? = nil,
                          labelColor: SIMD4<Float>? = nil,
                          labelHaloColor: SIMD4<Float>? = nil,
                          labelHaloWidthPoints: Float? = nil,
                          selectedFillColor: SIMD4<Float>? = nil,
                          labelFormat: ImmersiveMapSettings.TileGridSettings.LabelFormat? = nil,
                          labelMaximumWidthShare: Float? = nil,
                          labelMaximumHeightShare: Float? = nil,
                          isTapSelectionEnabled: Bool? = nil,
                          selectionGesture: ImmersiveMapSettings.TileGridSettings.SelectionGesture? = nil,
                          selectionMode: ImmersiveMapSettings.TileGridSettings.SelectionMode? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.tileGridSettings(zoomRange: zoomRange,
                                                       minimumTileScreenPoints: minimumTileScreenPoints,
                                                       labelMinimumTileScreenPoints: labelMinimumTileScreenPoints,
                                                       maximumDrawnTiles: maximumDrawnTiles,
                                                       lineColor: lineColor,
                                                       lineWidthPoints: lineWidthPoints,
                                                       labelColor: labelColor,
                                                       labelHaloColor: labelHaloColor,
                                                       labelHaloWidthPoints: labelHaloWidthPoints,
                                                       selectedFillColor: selectedFillColor,
                                                       labelFormat: labelFormat,
                                                       labelMaximumWidthShare: labelMaximumWidthShare,
                                                       labelMaximumHeightShare: labelMaximumHeightShare,
                                                       isTapSelectionEnabled: isTapSelectionEnabled,
                                                       selectionGesture: selectionGesture,
                                                       selectionMode: selectionMode)
        return view
    }

    /// What a tap on the grid of `tileGrid(_:)` may select: at most
    /// `limit` tiles, and only tiles that share an area with
    /// `selectableBounds`. Both are set as given, since nil is a value
    /// here: no limit, the whole map. A tap past the limit or outside the
    /// area selects nothing and is reported to
    /// `ImmersiveMapTileGridController.onTapRejected`. A selected tile can
    /// always be deselected. A selection made from code is the app's own
    /// and is held to neither rule.
    ///
    ///     ImmersiveMapView()
    ///         .tileGrid(grid)
    ///         .tileGridSelection(limit: 20, selectableBounds: city)
    ///
    /// Applies live.
    func tileGridSelection(limit: Int?, selectableBounds: ImmersiveMapGeoBounds?) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.tileGridSelection(limit: limit, selectableBounds: selectableBounds)
        return view
    }

    /// Loads the 3D models of the map's buildings from an archive of model
    /// tiles, in place of model tiles by address
    /// (`modelTileURLTemplate(_:headers:)`), which is how the engine's style
    /// files name the hosted models:
    ///
    ///     ImmersiveMapView()
    ///         .modelArchive(URL(string: "https://tiles.example.com/models.pmtiles")!)
    ///
    /// `modelArchive(nil)` turns the models off, those by address too.
    ///
    /// The archive is one PMTiles v3 file whose tiles hold models
    /// ready for the GPU (`ModelTileContents` is the format), in the
    /// tiles of zooms 12 to 17, lighter in the coarser ones. It is read over HTTP
    /// range requests like the map's archive, and apart from it: the models
    /// of the tiles in view are requested as the camera moves, kept on disk
    /// once loaded, and released from memory when the camera has left them
    /// and the budget is passed. `headers` are added to every request, and a
    /// file URL reads the archive from disk.
    ///
    /// A model stands in for the building that names it
    /// (``buildingTiles(_:headers:)``): the building is drawn until its
    /// model is loaded, and left out from that frame on, so the map is
    /// never missing either. An archive of your own hides no building by
    /// itself: name its models in the `model` tag of building tiles of your
    /// own. The models show on the flat map, lighter toward the
    /// horizon.
    ///
    /// The source alone: how the models load and draw is
    /// `modelArchiveSettings(memoryBudgetInBytes:diskCacheSizeInBytes:depthBias:minimumZoom:distanceZoomDrop:)`,
    /// whichever order the two are written in.
    func modelArchive(_ archiveURL: URL?,
                      headers: [String: String] = [:]) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.modelArchive(archiveURL, headers: headers)
        return view
    }

    /// Loads the 3D models of the map's buildings from model tiles by
    /// address, each at a URL of its own, in place of an archive
    /// (`modelArchive(_:headers:)`):
    ///
    ///     ImmersiveMapView()
    ///         .modelTileURLTemplate("https://tiles.example.com/models/{z}/{x}/{y}.tile")
    ///
    /// The template is a URL with `{z}`, `{x}` and `{y}` in it, in the XYZ
    /// scheme, asked for at zooms 12 to 17. A tile is what a tile of the
    /// archive is (`ModelTileContents` is the format). The query string is
    /// sent as written, so a key can live in the URL, and `headers` are
    /// added to every request, for credentials that travel as headers. An
    /// HTTP 204 or 404 is a tile with no models.
    ///
    /// The hosted models come this way in the engine's style files
    /// (`ImmersiveMapTilesService.modelTileURLTemplate`). A tile may change
    /// under its address: it is kept on disk with the ETag the host gave
    /// it, and asked for with that ETag once a session.
    ///
    /// The source alone: how the models load and draw is
    /// `modelArchiveSettings(memoryBudgetInBytes:diskCacheSizeInBytes:depthBias:minimumZoom:distanceZoomDrop:)`,
    /// whichever order the two are written in.
    func modelTileURLTemplate(_ template: String,
                              headers: [String: String] = [:]) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.modelTileURLTemplate(template, headers: headers)
        return view
    }

    /// Where the models come from and how they load and draw, in full. See
    /// ``ImmersiveMapSettings/ModelArchiveSettings``.
    func modelArchiveSettings(_ modelArchive: ImmersiveMapSettings.ModelArchiveSettings) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.modelArchiveSettings(modelArchive)
        return view
    }

    /// How the models of the model tiles load and draw. An omitted value is
    /// left as configured, and the values hold whichever source
    /// `modelTileURLTemplate(_:headers:)` or `modelArchive(_:headers:)`
    /// names, before or after it:
    ///
    ///     ImmersiveMapView()
    ///         .modelTileURLTemplate(ImmersiveMapTilesService.modelTileURLTemplate)
    ///         .modelArchiveSettings(depthBias: [14: 0.08, 15.5: 0.01])
    ///
    /// `memoryBudgetInBytes` is the GPU memory the loaded model tiles may
    /// hold and `diskCacheSizeInBytes` the quota of those kept on disk.
    /// `depthBias` draws the models nearer in depth than they stand, by a
    /// share of their distance from the camera, by the camera zoom, so a
    /// model covers a building that names no model and reaches a little
    /// into it, and a building well in front of it still covers the model.
    /// It is zero in the engine's style files, and it applies live.
    ///
    /// `minimumZoom` is the camera zoom the models draw from, 13 in the
    /// engine's style files, and it applies live too. `distanceZoomDrop` is
    /// how many zooms coarser the models are for each doubling of their
    /// distance from the camera, live as well. See
    /// ``ImmersiveMapSettings/ModelArchiveSettings``.
    func modelArchiveSettings(memoryBudgetInBytes: Int? = nil,
                              diskCacheSizeInBytes: Int? = nil,
                              depthBias: ImmersiveMapZoomCurve? = nil,
                              minimumZoom: Double? = nil,
                              distanceZoomDrop: Double? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.modelArchiveSettings(memoryBudgetInBytes: memoryBudgetInBytes,
                                                           diskCacheSizeInBytes: diskCacheSizeInBytes,
                                                           depthBias: depthBias,
                                                           minimumZoom: minimumZoom,
                                                           distanceZoomDrop: distanceZoomDrop)
        return view
    }

    /// Draws the roads as meshes, with their markings, out of an archive of
    /// road tiles, one PMTiles v3 file, nil for no road tiles at all:
    ///
    ///     ImmersiveMapView()
    ///         .roadArchive(URL(string: "https://tiles.example.com/roads.pmtiles")!)
    ///
    /// The tiles are of zooms 13 to 16, in the format of ImmersiveMapCore's
    /// `road-tile` crate: bridges, flyovers and the streets under them.
    /// While a road tile of zooms 14 to 16 is drawn the map draws none of
    /// its own flat roads inside its square, and where a tile is not loaded
    /// yet, or the archive has none, the flat roads stay. A tile of zoom 13
    /// holds the bridges alone, and the flat roads draw under it. `headers` are added to every request.
    /// The engine's style files name no road tiles, so a map draws its own
    /// roads until an app names a source.
    ///
    /// The source alone: how the roads load and draw is
    /// `roadArchiveSettings(isEnabled:minimumZoom:distanceZoomDrop:memoryBudgetInBytes:diskCacheSizeInBytes:materials:paints:)`,
    /// whichever order the two are written in.
    func roadArchive(_ archiveURL: URL?,
                     headers: [String: String] = [:]) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.roadArchive(archiveURL, headers: headers)
        return view
    }

    /// Draws the roads out of road tiles by address, each at a URL of its
    /// own, in place of an archive (`roadArchive(_:headers:)`):
    ///
    ///     ImmersiveMapView()
    ///         .roadTileURLTemplate("https://tiles.example.com/roads/{z}/{x}/{y}.imrd")
    ///
    /// The template is a URL with `{z}`, `{x}` and `{y}` in it, in the XYZ
    /// scheme, asked for at zooms 13 to 16. An HTTP 204 or 404 is a tile
    /// with no roads, where the map draws its own. A tile is kept on disk
    /// with the ETag the host gave it, and asked for with that ETag once a
    /// session.
    func roadTileURLTemplate(_ template: String,
                             headers: [String: String] = [:]) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.roadTileURLTemplate(template, headers: headers)
        return view
    }

    /// Where the road tiles come from and how they load and draw, in full.
    /// See ``ImmersiveMapSettings/RoadArchiveSettings``.
    func roadArchiveSettings(_ roadArchive: ImmersiveMapSettings.RoadArchiveSettings) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.roadArchiveSettings(roadArchive)
        return view
    }

    /// How the road tiles load and draw. An omitted value is left as
    /// configured, and the values hold whichever source
    /// `roadTileURLTemplate(_:headers:)` or `roadArchive(_:headers:)`
    /// names, before or after it.
    ///
    /// `isEnabled` off draws the map's own flat roads and loads no road
    /// tile. `minimumZoom` is the camera zoom the road tiles draw from, and
    /// `distanceZoomDrop` how many zooms coarser they are for each doubling
    /// of their distance from the camera. Both apply live, as `materials`
    /// and `paints` do, the colours of the roads' surfaces and of their
    /// markings. `memoryBudgetInBytes` is the GPU memory the loaded road
    /// tiles may hold and `diskCacheSizeInBytes` the quota of those kept on
    /// disk. See ``ImmersiveMapSettings/RoadArchiveSettings``.
    func roadArchiveSettings(isEnabled: Bool? = nil,
                             minimumZoom: Double? = nil,
                             distanceZoomDrop: Double? = nil,
                             memoryBudgetInBytes: Int? = nil,
                             diskCacheSizeInBytes: Int? = nil,
                             materials: ImmersiveMapSettings.RoadArchiveSettings.Materials? = nil,
                             paints: ImmersiveMapSettings.RoadArchiveSettings.Paints? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.roadArchiveSettings(isEnabled: isEnabled,
                                                          minimumZoom: minimumZoom,
                                                          distanceZoomDrop: distanceZoomDrop,
                                                          memoryBudgetInBytes: memoryBudgetInBytes,
                                                          diskCacheSizeInBytes: diskCacheSizeInBytes,
                                                          materials: materials,
                                                          paints: paints)
        return view
    }

    /// Takes the map's buildings from tiles at `source`, by address or out
    /// of one PMTiles archive:
    ///
    ///     ImmersiveMapView()
    ///         .buildingTiles(.tileURLTemplate("https://tiles.example.com/buildings/{z}/{x}/{y}.mvt"))
    ///
    /// An archive may be a file on the device, for a map with no network:
    ///
    ///     ImmersiveMapView()
    ///         .tileArchive(Bundle.main.url(forResource: "city", withExtension: "pmtiles")!)
    ///         .buildingTiles(.archive(Bundle.main.url(forResource: "buildings", withExtension: "pmtiles")!))
    ///
    /// The buildings of the map's own tiles are never drawn from zoom 11
    /// on, so `buildingTiles(nil)` is a map without buildings there. The
    /// tiles load apart from the map's and from the models', none waiting
    /// for another. Each is kept on disk with its ETag, and a session asks
    /// the host once whether it has changed. `headers` are added to every
    /// request.
    ///
    /// A building may name the model of the model tiles that stands in
    /// for it: the building is drawn until the model is, and not drawn
    /// while the model is. See ``ImmersiveMapBuildingTileSource`` for what
    /// a tile holds.
    func buildingTiles(_ source: ImmersiveMapBuildingTileSource?,
                       headers: [String: String] = [:]) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.buildingTiles(source, headers: headers)
        return view
    }

    /// The building tiles and how they load, in full. See
    /// ``ImmersiveMapSettings/BuildingTilesSettings``.
    func buildingTilesSettings(_ buildingTiles: ImmersiveMapSettings.BuildingTilesSettings) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.buildingTilesSettings(buildingTiles)
        return view
    }

    /// How the building tiles load. An omitted value is left as
    /// configured. `memoryBudgetInBytes` is the GPU memory the loaded
    /// tiles may hold: lower it on a device short of memory.
    /// `diskCacheSizeInBytes` is the quota of those kept on disk: raise it
    /// for an app whose user comes back to many places without a network.
    func buildingTilesSettings(memoryBudgetInBytes: Int? = nil,
                               diskCacheSizeInBytes: Int? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.buildingTilesSettings(memoryBudgetInBytes: memoryBudgetInBytes,
                                                            diskCacheSizeInBytes: diskCacheSizeInBytes)
        return view
    }

    /// How much of the modelled parts of the houses the engine takes: the
    /// window surrounds, rails and fire escapes a building tile carries for
    /// its generated houses
    /// (``ImmersiveMapSettings/ModelPartLimits``). An omitted value is left
    /// as configured.
    ///
    ///     ImmersiveMapView()
    ///         .modelPartLimits(frameTriangles: 160_000, frameDrawCalls: 512)
    ///
    /// The limits of a frame apply live: the tiles past one of them, the
    /// farthest first, keep their houses as the buildings' boxes. Lower
    /// them for a device that drops frames over a dense street, raise them
    /// where far houses stay boxes on a device with room to spare. The
    /// limits of a tile are checked when a tile loads, a tile over one of
    /// them draws its houses by their painted walls, and a change of one
    /// loads the building tiles again behind the ones on screen. The hosted
    /// tiles hold at most 122,880 triangles of parts.
    func modelPartLimits(tileTriangles: Int? = nil,
                         tilePlacements: Int? = nil,
                         tileShapes: Int? = nil,
                         tileBytes: Int? = nil,
                         frameTriangles: Int? = nil,
                         framePlacements: Int? = nil,
                         frameDrawCalls: Int? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.modelPartLimits(tileTriangles: tileTriangles,
                                                      tilePlacements: tilePlacements,
                                                      tileShapes: tileShapes,
                                                      tileBytes: tileBytes,
                                                      frameTriangles: frameTriangles,
                                                      framePlacements: framePlacements,
                                                      frameDrawCalls: frameDrawCalls)
        return view
    }

    func tileSettings(_ tiles: ImmersiveMapSettings.TileSettings) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.tileSettings(tiles)
        return view
    }

    /// How far past the visible ground the flat map's far texture bands
    /// ask for their tiles, as a share of the footprint's reach from the
    /// camera (`ImmersiveMapSettings.TileSettings.CoverageSettings
    /// .rasterBandMarginShare`): a turn of the camera then finds the far
    /// tiles in already. 0.25 in the engine's style files, 0 for none. Applies live.
    func tileCoverage(rasterBandMarginShare: Float) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.tileCoverage(rasterBandMarginShare: rasterBandMarginShare)
        return view
    }

    /// A cap on the tile zoom the map asks the tile source for. Without
    /// one, as in the engine's style files, the map reads how deep an archive goes from its
    /// header, or takes the depth the tiles' addresses were given with, and
    /// asks for every zoom there is. A cap under the source's depth leaves its
    /// deepest zooms unread, which saves the downloads and the parses of
    /// the finest tiles, and nil takes the cap off. Past the deepest zoom
    /// read the camera keeps zooming and those tiles are stretched:
    ///
    ///     ImmersiveMapView()
    ///         .tileMaximumZoomLevel(14)
    func tileMaximumZoomLevel(_ maximumZoomLevel: Int?) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.tileMaximumZoomLevel(maximumZoomLevel)
        return view
    }

    /// How many tiles are parsed at once, 4 in the engine's style files
    /// (`ImmersiveMapSettings.TileSettings.ParsingSettings.maximumConcurrentParses`).
    /// Lower it when a fast zoom crowds a small device, raise it on a
    /// machine with cores to spare. An omitted value is left as
    /// configured:
    ///
    ///     ImmersiveMapView()
    ///         .tileParsing(maximumConcurrentParses: 2)
    func tileParsing(maximumConcurrentParses: Int? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.tileParsing(maximumConcurrentParses: maximumConcurrentParses)
        return view
    }

    /// The size of the prepared tile cache on disk: parsed and tessellated
    /// tiles, which is where every tile the camera has already looked at
    /// comes back from.
    ///
    ///     ImmersiveMapView()
    ///         .preparedTileDiskCacheSize(.gigabytes(4))
    ///
    /// The engine's style files have 2 GB.
    /// Tiles stay in GPU memory only while a frame draws them, so this quota
    /// decides how much of a revisited area returns without a re-download and
    /// re-parse: a looped tour wants it to hold every tile of a lap, an app
    /// short on storage lowers it. The quota is root-wide, shared by every
    /// map in the process, and the most recently created map's value is the
    /// active policy; entries older than `preparedDiskTimeToLive` leave
    /// regardless of it.
    func preparedTileDiskCacheSize(_ size: ImmersiveMapByteCount) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.preparedTileDiskCacheSize(size)
        return view
    }

    /// The flattened ground: from this tile zoom on a tile's ground fills
    /// are one layer of triangles that do not overlap, cut to a grid of
    /// `grid` cells a side, instead of the layers a coarser tile stacks.
    /// Nothing of such a ground has to be ordered in depth, which keeps the
    /// near ground whole when the camera stands in the street with the
    /// tiles blown up to many screens, and the mesh is ready for a
    /// heightmap. The engine's style files have the tileset's deepest zoom
    /// (`tileMaximumZoomLevel(_:)`, 15 for the hosted archive), on a grid
    /// of 16. `gridByTileZoom` gives a zoom a grid of its own, over `grid`:
    /// with the ground relief on from a coarse zoom, a coarse tile's cell
    /// covers far more ground, and more cells keep its relief as fine. In
    /// the engine's style files the relief's zooms take a cell of about the same ground,
    /// 128 cells at zooms 9 to 12, 64 at 13 and 32 at 14, and
    /// the globe's zooms the grid the sphere was split by, 64 at 0 and 1
    /// and 32 at 2 and 3.
    /// An omitted value is left as configured:
    ///
    ///     ImmersiveMapView()
    ///         .groundFlattening(fromTileZoom: 15, grid: 32, gridByTileZoom: [12: 128, 13: 96, 14: 64])
    ///
    /// Baked into the prepared tiles, so a change re-parses them. See
    /// `ImmersiveMapSettings.TileSettings.GroundFlatteningSettings`.
    func groundFlattening(fromTileZoom: Int? = nil, grid: Int? = nil, gridByTileZoom: [Int: Int]? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.groundFlattening(fromTileZoom: fromTileZoom, grid: grid, gridByTileZoom: gridByTileZoom)
        return view
    }

    /// The flattened ground raised by a heightmap: each flattened tile
    /// takes its heights from the terrain tile of its address, images
    /// behind `tileURLTemplate` (`{z}`, `{x}` and `{y}` in it) in the
    /// `encoding` (Terrarium in the engine's style files, or Mapbox's), and its ground
    /// rises `exaggeration` times as high as the terrain is. The relief
    /// rises out of the plane when the camera zoom crosses `appearZoom`
    /// (10 in the engine's style files) and collapses into it when the zoom crosses
    /// `collapseZoom` (13.7), each a short animation over
    /// `transitionSeconds` (0.3), everywhere alike, and never a scaling
    /// with the zoom, which would breathe with every drag over the
    /// slopes. An `appearZoom` of 0, or a `collapseZoom` past the deepest
    /// zoom, keeps the relief at every zoom. Which terrain tiles the
    /// ground reads is the ring rules' (`FlatRingRule.terrainZoomDrop`,
    /// edited in the debug panel's Tiles tab): each ring reads the
    /// terrain so many zooms coarser than its own tiles, the near ring its
    /// own zoom's in the engine's style files. The camera flies over one map at every zoom,
    /// the terrain tiles of `cameraTerrainZoom` (10), and the ground's
    /// vertices rise by terrain no finer than `displacementMaximumZoom`
    /// (10), the finer terrain of a near ring shading its slopes pixel by
    /// pixel. The roads, the
    /// buildings and the labels rise with it. The tiles of `appearZoom`'s tile zoom and deeper are flattened
    /// for it whatever the flattening's own zoom says, since only a
    /// flattened tile rises as geometry, and a coarser one, which the
    /// relief shows only from a texture on a raised grid, is spared the
    /// flattening: one zoom for both, so they never part. The camera
    /// keeps its height and flies right up to a ridge between it and the
    /// point it looks at, or stays `cameraClearanceMetres` over one when
    /// that is set. The mountains cast their shadows into the shadow map
    /// unless `castsShadows` is false. Where the source has no terrain
    /// tile at the zoom the near ring reads (Mapterhorn past zoom 12,
    /// without a country's lidar) the relief collapses as it does past
    /// `collapseZoom`, unless `collapsesWhereTerrainIsMissing` is false.
    /// The decoded terrain tiles
    /// live with the tiles they raise, and `maximumConcurrentLoads` of them
    /// load at once, the frame's nearest first. `releasedCacheBytes` of the
    /// terrain the frame stops reading is kept for a zoom or a pan back,
    /// 50 MB in the engine's style files. Off in the engine's style files:
    /// `isEnabled: true` raises the ground on the terrain of `terrain(_:)`,
    /// Mapterhorn's open terrain unless the map names another. An omitted
    /// value is left as configured:
    ///
    ///     ImmersiveMapView()
    ///         .groundFlattening(grid: 64)
    ///         .groundRelief(isEnabled: true, exaggeration: 2, appearZoom: 11, cameraTerrainZoom: 12)
    ///
    /// The relief is as fine as the flattening's grid. See
    /// `ImmersiveMapSettings.TileSettings.GroundReliefSettings`.
    func groundRelief(isEnabled: Bool? = nil,
                      exaggeration: Float? = nil,
                      appearZoom: Double? = nil,
                      collapseZoom: Double? = nil,
                      collapsesWhereTerrainIsMissing: Bool? = nil,
                      transitionSeconds: TimeInterval? = nil,
                      cameraTerrainZoom: Int? = nil,
                      displacementMaximumZoom: Int? = nil,
                      maximumConcurrentLoads: Int? = nil,
                      releasedCacheBytes: Int? = nil,
                      cameraClearanceMetres: Float? = nil,
                      castsShadows: Bool? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.groundRelief(isEnabled: isEnabled,
                                                   exaggeration: exaggeration,
                                                   appearZoom: appearZoom,
                                                   collapseZoom: collapseZoom,
                                                   collapsesWhereTerrainIsMissing: collapsesWhereTerrainIsMissing,
                                                   transitionSeconds: transitionSeconds,
                                                   cameraTerrainZoom: cameraTerrainZoom,
                                                   displacementMaximumZoom: displacementMaximumZoom,
                                                   maximumConcurrentLoads: maximumConcurrentLoads,
                                                   releasedCacheBytes: releasedCacheBytes,
                                                   cameraClearanceMetres: cameraClearanceMetres,
                                                   castsShadows: castsShadows)
        return view
    }

    /// Where the ground relief reads its heights from: terrain tiles at a
    /// URL template, in an encoding, with the credit their license asks
    /// for. Mapterhorn's open terrain in the engine's style files. The
    /// source alone: the
    /// relief is turned on and drawn by `groundRelief(...)`, whichever
    /// order the two are written in.
    ///
    ///     ImmersiveMapView()
    ///         .terrain(ImmersiveMapTerrainSource(tileURLTemplate: "https://terrain.example.com/{z}/{x}/{y}.png",
    ///                                            encoding: .mapbox,
    ///                                            credit: "© Example Terrain"))
    ///         .groundRelief(isEnabled: true)
    func terrain(_ source: ImmersiveMapTerrainSource) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.terrain(source)
        return view
    }

    /// How the country around the point the camera looks at is read as
    /// mountains or a plain, the reading `onTerrainSurroundingsChange`
    /// reports: the radius of the disc of terrain read around the point,
    /// the spans of its heights under which it is a plain and from which it
    /// is mountains (the band between them the kind's hysteresis), and how
    /// long the reading takes to follow a move. An omitted value is left
    /// as configured:
    ///
    ///     ImmersiveMapView()
    ///         .terrainSurroundings(sampleRadiusMetres: 6000, mountainsAboveMetres: 800)
    ///
    /// The debug panel's Relief tab drags the same values and shows the
    /// reading. See `ImmersiveMapSettings.TileSettings.TerrainSurroundingsSettings`.
    func terrainSurroundings(sampleRadiusMetres: Float? = nil,
                             plainBelowMetres: Float? = nil,
                             mountainsAboveMetres: Float? = nil,
                             smoothingHalfLife: TimeInterval? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.terrainSurroundings(sampleRadiusMetres: sampleRadiusMetres,
                                                          plainBelowMetres: plainBelowMetres,
                                                          mountainsAboveMetres: mountainsAboveMetres,
                                                          smoothingHalfLife: smoothingHalfLife)
        return view
    }

    /// The tiles drawn from a texture: a ring rule with a raster size draws
    /// its tiles' ground through a texture of their fills, drawn from the
    /// tile each frame. `maximumAnisotropy` is the textures' anisotropic
    /// filtering (1 to 16) and `mipLevelBias` how soft the far ground is
    /// (above 0 softer, below 0 sharper). An omitted value is left as
    /// configured:
    ///
    ///     ImmersiveMapView()
    ///         .tileRasterization(mipLevelBias: 0.5)
    ///
    /// See `ImmersiveMapSettings.TileSettings.RasterizationSettings`.
    func tileRasterization(maximumAnisotropy: Int? = nil,
                           mipLevelBias: Float? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.tileRasterization(maximumAnisotropy: maximumAnisotropy,
                                                        mipLevelBias: mipLevelBias)
        return view
    }

    /// The flattened ground on or off. Off, every tile keeps its layers at
    /// every zoom, as before the flattening.
    func groundFlattening(isEnabled: Bool) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.groundFlattening(isEnabled: isEnabled)
        return view
    }

    /// The overview of the globe the engine ships, on or off: hand-drawn
    /// biomes laid into the tiles of zooms 0 to 7 under the tile source's
    /// raster-derived land cover, which the built-in style paints and draws
    /// the land cover over (`ProtomapsBasemapTheme.BiomeStyles`, with the
    /// zooms of both).
    /// On in the engine's style files. Off, the overview zooms draw the tile source's own
    /// land cover: for a source in another schema whose style has no use
    /// for the layers. Part of the prepared tiles' identity, so a change
    /// re-parses them. `creditMaximumZoom` is the camera zoom the
    /// overview's credit stays on the attribution line up to, 8 in the engine's style files,
    /// where the built-in style has faded the biomes out. `source` is the
    /// archive the overview is read from, the engine's own in the engine's style files
    /// (`ImmersiveMapOverviewSource`): a PMTiles archive of the map's own
    /// paints the overview zooms with other data, and the engine's credit
    /// then leaves the badge. An omitted value is left as configured:
    ///
    ///     ImmersiveMapView()
    ///         .overviewTiles(isEnabled: false)
    ///
    /// See `ImmersiveMapSettings.TileSettings.OverviewSettings`.
    func overviewTiles(isEnabled: Bool? = nil,
                       creditMaximumZoom: Double? = nil,
                       source: ImmersiveMapOverviewSource? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.overviewTiles(isEnabled: isEnabled,
                                                    creditMaximumZoom: creditMaximumZoom,
                                                    source: source)
        return view
    }

    /// Adjusts only the provided cache fields; nil leaves a field unchanged.
    func tileSettings(clearDiskCachesOnLaunch: Bool? = nil,
                      preparedTileCacheEnabled: Bool? = nil,
                      preparedDiskCompressionEnabled: Bool? = nil,
                      preparedDiskTimeToLive: TimeInterval? = nil,
                      preparedDiskCacheSizeInBytes: Int? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.tileSettings(clearDiskCachesOnLaunch: clearDiskCachesOnLaunch,
                                                   preparedTileCacheEnabled: preparedTileCacheEnabled,
                                                   preparedDiskCompressionEnabled: preparedDiskCompressionEnabled,
                                                   preparedDiskTimeToLive: preparedDiskTimeToLive,
                                                   preparedDiskCacheSizeInBytes: preparedDiskCacheSizeInBytes)
        return view
    }

    func labelSettings(_ labels: ImmersiveMapSettings.LabelSettings) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.labelSettings(labels)
        return view
    }

    /// The language the labels are written in, and what a label shows when
    /// a feature has no name in it. Adjusts only the provided fields; nil
    /// leaves a field unchanged:
    ///
    /// ```swift
    /// ImmersiveMapView()
    ///     .labelSettings(language: .russian)
    /// ```
    ///
    /// Both are baked into the prepared tiles, so a change re-prepares them.
    func labelSettings(language: ImmersiveMapSettings.LabelLanguage? = nil,
                       fallbackPolicy: ImmersiveMapSettings.LabelFallbackPolicy? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.labelSettings(language: language, fallbackPolicy: fallbackPolicy)
        return view
    }

    /// The map's labels, place names, points of interest, house numbers
    /// and road names alike: whether they show, and whether the tiles
    /// carry them at all. Adjusts only the provided fields. Nil leaves a
    /// field unchanged.
    ///
    /// `isEnabled` hides and shows the labels in place. Off, they fade
    /// out and the label layer and the placement and collision work
    /// behind it are skipped. It applies live and never re-prepares a
    /// tile, so a control the user flips, or the end of a camera flight,
    /// can drive it:
    ///
    /// ```swift
    /// ImmersiveMapView()
    ///     .labels(isEnabled: showsLabels)
    /// ```
    ///
    /// `isPrepared` is for a map that never shows a label. Off, the tiles
    /// are prepared without their text, which loads them for less, and
    /// the map has no labels whatever `isEnabled` says. It is baked into
    /// the prepared tiles, so a change re-prepares them and rebuilds the
    /// renderer: set it once, not from a control.
    ///
    /// Both are on in the engine's style files.
    ///
    /// `glyphs` is where the letters come from. In the engine's style files the system's
    /// fonts draw them (`.system`), in every script the system has a font
    /// for. A map that wants the same letters on every system, of an
    /// atlas shipped with the app, links `ImmersiveMapBakedText` and
    /// names its source, which holds Latin and Cyrillic alone:
    ///
    /// ```swift
    /// import ImmersiveMapBakedText
    ///
    /// ImmersiveMapView()
    ///     .labels(glyphs: .baked)
    /// ```
    ///
    /// The glyphs are baked into the prepared tiles like `isPrepared`.
    func labels(isEnabled: Bool? = nil,
                isPrepared: Bool? = nil,
                glyphs: ImmersiveMapTextGlyphs? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.labels(isEnabled: isEnabled, isPrepared: isPrepared, glyphs: glyphs)
        return view
    }

    /// The extruded buildings and the models of the model tiles: the
    /// camera zoom the buildings draw from, and how long a layer takes to
    /// rise out of the ground when the camera reaches its zoom
    /// (`ImmersiveMapSettings.ExtrusionSettings`). The buildings grow from
    /// the ground to their height, the models come up out of it whole. A
    /// rise of zero seconds stands a layer up at once.
    /// `buildingsDistanceZoomDrop` is how many zooms coarser the buildings
    /// are for each doubling of their distance from the camera.
    /// `buildingHeightColors` are the colours the buildings take by the
    /// height of their roofs, none leaving every building the style's
    /// colour. An omitted value is left as the style file has it:
    ///
    ///     ImmersiveMapView()
    ///         .buildingExtrusion(buildingsMinimumZoom: 13, riseSeconds: 0.6)
    ///
    /// Applies live.
    func buildingExtrusion(buildingsMinimumZoom: Double? = nil,
                           riseSeconds: TimeInterval? = nil,
                           buildingsDistanceZoomDrop: Double? = nil,
                           buildingHeightColors: [ImmersiveMapSettings.BuildingHeightColor]? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.buildingExtrusion(buildingsMinimumZoom: buildingsMinimumZoom,
                                                        riseSeconds: riseSeconds,
                                                        buildingsDistanceZoomDrop: buildingsDistanceZoomDrop,
                                                        buildingHeightColors: buildingHeightColors)
        return view
    }

    /// The daylight of a city on the flat map
    /// (`ImmersiveMapSettings.CityLightingSettings`): `buildingVariation`
    /// is how far the tones of the buildings are apart, along
    /// `buildingVariationTint`, `roofLight` how much lighter a roof is, and
    /// `wallTint` how much a wall is tinted by the side it faces, along
    /// `wallTintAxis`. The strengths are curves over the camera zoom, held
    /// to 0...0.1, and with all three at zero the buildings are drawn as
    /// they are without it. The tones are the tiles' own: a theme with
    /// `features.buildingTones` off has none. An omitted value is left as
    /// the style file has it:
    ///
    ///     ImmersiveMapView()
    ///         .cityLighting(roofLight: .init([12: 0, 13: 0.02], interpolation: .linear))
    ///
    /// Applies live.
    func cityLighting(buildingVariation: ImmersiveMapZoomCurve? = nil,
                      buildingVariationTint: SIMD3<Float>? = nil,
                      roofLight: ImmersiveMapZoomCurve? = nil,
                      wallTint: ImmersiveMapZoomCurve? = nil,
                      wallTintAxis: SIMD3<Float>? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.cityLighting(buildingVariation: buildingVariation,
                                                   buildingVariationTint: buildingVariationTint,
                                                   roofLight: roofLight,
                                                   wallTint: wallTint,
                                                   wallTintAxis: wallTintAxis)
        return view
    }

    /// The evening and the night of the 3D models of the model tiles
    /// (`ImmersiveMapSettings.ModelLightingSettings`): how dark it is, from
    /// 0 for the day to 1 for the night, what the models' colour is
    /// multiplied by at the darkest, the table of the lights their
    /// windows and signs name, and how much of the sky the glass of a
    /// curtain wall reflects by day. An omitted value is left as the style
    /// file has it:
    ///
    ///     ImmersiveMapView(styleFile: .night)
    ///         .modelLighting(darkness: 0.6)
    ///
    /// Applies live. A darkness that moves while the map runs is better
    /// set by a controller (`darkness(_:)`), whose value holds over this
    /// one.
    func modelLighting(darkness: Double? = nil,
                       nightTint: ImmersiveMapRGBCurve? = nil,
                       lights: [ImmersiveMapSettings.ModelLight]? = nil,
                       glassReflection: Float? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.modelLighting(darkness: darkness, nightTint: nightTint, lights: lights, glassReflection: glassReflection)
        return view
    }

    /// The trees that stand on the woods and the parks of the flat map
    /// (`ImmersiveMapSettings.TreeSettings`): whether they draw, the
    /// camera zoom they draw from, the zoom from which every tree of a
    /// tile draws (thinned below it), the zoom from which they draw in
    /// their near detail, the most a tile keeps, and how tall on the screen,
    /// as a share of the view's height, a tree must be to draw as its model
    /// and not as a flat picture of it. `infillGrowthZooms` is over how
    /// many camera zooms the trees a finer tile adds to its parent's grow
    /// to their size, 0 standing them whole at once. An omitted value is
    /// left as configured:
    ///
    ///     ImmersiveMapView()
    ///         .trees(minimumZoom: 14, fullDensityZoom: 17)   // thinned until zoom 17
    ///         .trees(isEnabled: false)
    ///
    /// `isEnabled` and `maximumPerTile` are baked into the prepared
    /// tiles, the rest applies live.
    func trees(isEnabled: Bool? = nil,
               minimumZoom: Double? = nil,
               fullDensityZoom: Double? = nil,
               nearDetailZoom: Double? = nil,
               maximumPerTile: Int? = nil,
               spriteScreenHeight: Double? = nil,
               infillGrowthZooms: Double? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.trees(isEnabled: isEnabled,
                                            minimumZoom: minimumZoom,
                                            fullDensityZoom: fullDensityZoom,
                                            nearDetailZoom: nearDetailZoom,
                                            maximumPerTile: maximumPerTile,
                                            spriteScreenHeight: spriteScreenHeight,
                                            infillGrowthZooms: infillGrowthZooms)
        return view
    }

    func sceneSettings(_ scene: ImmersiveMapSettings.SceneSettings) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.sceneSettings(scene)
        return view
    }


    /// Leaves the area outside the globe unpainted: the space background and
    /// the stars are not drawn, and the map view becomes
    /// transparent there, so the app's own background shows through and around
    /// the globe. A marker hanging off the limb no longer needs the map view
    /// clipped to a circle.
    func transparentSpace(_ isTransparent: Bool = true) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.transparentSpace(isTransparent)
        return view
    }

    /// World-space direction pointing towards the static sun
    /// (+X east, +Y north, +Z up). Defines where buildings and scene models
    /// cast their shadows.
    func sceneLight(direction: SIMD3<Float>) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.sceneLight(direction: direction)
        return view
    }

    /// Directional shadows cast by buildings and scene models in the flat
    /// presentation.
    func shadowSettings(_ shadows: ImmersiveMapSettings.ShadowSettings) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.shadowSettings(shadows)
        return view
    }

    /// The globe's atmosphere: the halo of scattered light around the
    /// planet's limb and the glow on the surface toward it. Globe
    /// presentation only; it fades into the flat map's fog band through the
    /// morph. On in the engine's style files.
    func atmosphereSettings(_ atmosphere: ImmersiveMapSettings.AtmosphereSettings) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.atmosphereSettings(atmosphere)
        return view
    }

    /// The sun on the globe (`ImmersiveMapSettings.GlobeLightSettings`),
    /// whole. Applies live.
    func globeLightSettings(_ globeLight: ImmersiveMapSettings.GlobeLightSettings) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.globeLightSettings(globeLight)
        return view
    }

    /// The sun on the globe: the planet's surface shaded by the sphere
    /// against a sun fixed over the subsolar point
    /// (`subsolarLatitudeDegrees`, `subsolarLongitudeDegrees`), the night
    /// side drawn toward `nightColor`, `strength` by the camera zoom and
    /// the terminator `terminatorSoftness` wide. On in the engine's style files. An omitted
    /// value is left as configured:
    ///
    ///     ImmersiveMapView()
    ///         .globeLight(subsolarLongitudeDegrees: 30, strength: [2: 0.8, 6: 0.2])
    ///
    /// See `ImmersiveMapSettings.GlobeLightSettings`. Applies live.
    func globeLight(isEnabled: Bool = true,
                    subsolarLatitudeDegrees: Float? = nil,
                    subsolarLongitudeDegrees: Float? = nil,
                    strength: ImmersiveMapZoomCurve? = nil,
                    terminatorSoftness: ImmersiveMapZoomCurve? = nil,
                    nightColor: ImmersiveMapRGBCurve? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.globeLight(isEnabled: isEnabled,
                                                 subsolarLatitudeDegrees: subsolarLatitudeDegrees,
                                                 subsolarLongitudeDegrees: subsolarLongitudeDegrees,
                                                 strength: strength,
                                                 terminatorSoftness: terminatorSoftness,
                                                 nightColor: nightColor)
        return view
    }

    /// Turns the globe's atmosphere on or off. Off leaves the planet bare
    /// against space, apart from the thin glow at the limb that hides the
    /// tile mesh's edge; the flat map's fog band is not affected.
    func atmosphere(isEnabled: Bool = true) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.atmosphere(isEnabled: isEnabled)
        return view
    }

    /// The fog on the ground of the flat map: thickest at the ground,
    /// thinning upward, gathered along the view past a distance from the
    /// camera, so the far ground and its detail sink in it while the near
    /// ground and the tops of tall buildings stay clear.
    /// `densityPerKilometer` is how thick it is at the ground,
    /// `heightMeters` how high it rises, `startDistanceMeters` where it
    /// begins and `startSoftnessMeters` how far past that it takes to come
    /// in, all in meters on the ground, `color` its colour (the horizon's
    /// in the engine's style files) and `maximumOpacity` the most it veils. `veilsBuildings`
    /// sinks the buildings and the models into it with the ground (on in
    /// the engine's style files), and `takesSkyColor` turns the fog into the sky's colour
    /// above the horizon line (off in the engine's style files). On the ground relief
    /// `heightsFromSeaLevel` measures the fog's height from sea level (on
    /// in the engine's style files), so the valleys lie deeper in it than the summits, and
    /// `baseAltitudeMeters` is the altitude the density is stated at. On
    /// in the engine's style files, and the globe has none.
    ///
    /// Every value but the colour is a value or a curve over the camera
    /// zoom (`ImmersiveMapZoomCurve`), so the fog never changes at a step.
    /// A curve runs between its stops as it states
    /// (`ImmersiveMapCurveInterpolation`): `geometric`, as the lengths and
    /// the density of the engine's style files do, the way the map's scale
    /// changes. An omitted value is left as
    /// configured:
    ///
    ///     ImmersiveMapView()
    ///         .groundFog(heightMeters: 120,
    ///                    startDistanceMeters: .init([12: 3000, 16: 400], interpolation: .geometric),
    ///                    startSoftnessMeters: .init([12: 20_000, 16: 800], interpolation: .geometric),
    ///                    maximumOpacity: [18: 1, 19: 0])
    ///
    /// See `ImmersiveMapSettings.GroundFogSettings`. Applies live.
    func groundFog(isEnabled: Bool = true,
                   densityPerKilometer: ImmersiveMapZoomCurve? = nil,
                   heightMeters: ImmersiveMapZoomCurve? = nil,
                   startDistanceMeters: ImmersiveMapZoomCurve? = nil,
                   startSoftnessMeters: ImmersiveMapZoomCurve? = nil,
                   color: ImmersiveMapRGBCurve? = nil,
                   maximumOpacity: ImmersiveMapZoomCurve? = nil,
                   veilsBuildings: Bool? = nil,
                   takesSkyColor: Bool? = nil,
                   heightsFromSeaLevel: Bool? = nil,
                   baseAltitudeMeters: Float? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.groundFog(isEnabled: isEnabled,
                                                densityPerKilometer: densityPerKilometer,
                                                heightMeters: heightMeters,
                                                startDistanceMeters: startDistanceMeters,
                                                startSoftnessMeters: startSoftnessMeters,
                                                color: color,
                                                maximumOpacity: maximumOpacity,
                                                veilsBuildings: veilsBuildings,
                                                takesSkyColor: takesSkyColor,
                                                heightsFromSeaLevel: heightsFromSeaLevel,
                                                baseAltitudeMeters: baseAltitudeMeters)
        return view
    }

    /// The air over the mountains, the same values as `groundFog(...)`: the
    /// frame draws the air between the plain's (`groundFog`) and this one by
    /// how mountainous the country around the camera reads
    /// (`onTerrainSurroundingsChange`, tuned with `terrainSurroundings(...)`),
    /// so a pan from a plain into a range fades one air into the other. The
    /// values start from the mountain air set so far, or from a copy of the
    /// plain's, and an omitted value is left as it is:
    ///
    ///     ImmersiveMapView()
    ///         .mountainGroundFog(densityPerKilometer: .init([7: 0.02, 12: 0.02, 16: 1.4, 22: 6], interpolation: .geometric),
    ///                            heightMeters: .init([7: 2500, 12: 2500, 16: 150, 22: 60], interpolation: .geometric),
    ///                            baseAltitudeMeters: 1500)
    ///
    /// Without it the air is one everywhere. The debug panel's Air tab
    /// switches it on with a preset and edits either air. See
    /// `ImmersiveMapSettings.SceneSettings.mountainGroundFog`. Applies live.
    func mountainGroundFog(isEnabled: Bool = true,
                           densityPerKilometer: ImmersiveMapZoomCurve? = nil,
                           heightMeters: ImmersiveMapZoomCurve? = nil,
                           startDistanceMeters: ImmersiveMapZoomCurve? = nil,
                           startSoftnessMeters: ImmersiveMapZoomCurve? = nil,
                           color: ImmersiveMapRGBCurve? = nil,
                           maximumOpacity: ImmersiveMapZoomCurve? = nil,
                           veilsBuildings: Bool? = nil,
                           takesSkyColor: Bool? = nil,
                           heightsFromSeaLevel: Bool? = nil,
                           baseAltitudeMeters: Float? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.mountainGroundFog(isEnabled: isEnabled,
                                                        densityPerKilometer: densityPerKilometer,
                                                        heightMeters: heightMeters,
                                                        startDistanceMeters: startDistanceMeters,
                                                        startSoftnessMeters: startSoftnessMeters,
                                                        color: color,
                                                        maximumOpacity: maximumOpacity,
                                                        veilsBuildings: veilsBuildings,
                                                        takesSkyColor: takesSkyColor,
                                                        heightsFromSeaLevel: heightsFromSeaLevel,
                                                        baseAltitudeMeters: baseAltitudeMeters)
        return view
    }

    /// The air over the mountains as a whole (`SceneSettings.mountainGroundFog`),
    /// nil for one air everywhere.
    func mountainGroundFog(_ fog: ImmersiveMapSettings.GroundFogSettings?) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.mountainGroundFog(fog)
        return view
    }

    /// The sky of the flat presentation: a sky gradient above the horizon
    /// line and a thin band whitening the ground into the horizon colour at
    /// the line. The far ground is the ground fog's
    /// (`groundFog(isEnabled:densityPerKilometer:heightMeters:startDistanceMeters:startSoftnessMeters:color:maximumOpacity:veilsBuildings:takesSkyColor:heightsFromSeaLevel:baseAltitudeMeters:)`).
    /// Applies live.
    func fogSettings(_ fog: ImmersiveMapSettings.FogSettings) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.fogSettings(fog)
        return view
    }

    /// The flat map's ground fog as a whole (`ImmersiveMapSettings.GroundFogSettings`).
    /// `groundFog(...)` sets single values of it.
    func groundFogSettings(_ groundFog: ImmersiveMapSettings.GroundFogSettings) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.groundFogSettings(groundFog)
        return view
    }

    /// The flat map's sky on or off. On in the engine's style files. Off leaves the sky the
    /// map's clear colour and keeps only a thin band at the horizon line
    /// that hides the seam between the far ground and the sky. The ground
    /// fog has its own switch.
    func fog(isEnabled: Bool = true) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.fog(isEnabled: isEnabled)
        return view
    }

    /// Directional shadows cast by the buildings and the scene models in the
    /// flat presentation, on or off, with any of their values set in place.
    /// An omitted value is left as configured, so a value set here never
    /// resets the others:
    ///
    ///     ImmersiveMapView()
    ///         .shadows(nearCoverageMeters: .init([14: 4000, 18: 300], interpolation: .geometric))
    ///
    /// The values are `ImmersiveMapSettings.ShadowSettings`'s, where each is
    /// described. `strength`, `nearCoverageMeters` and `farCoverageMeters`
    /// are curves over the camera zoom (`ImmersiveMapZoomCurve`, a single
    /// value being the same at every zoom): the strength from the zoom the
    /// shadows come in at, the coverages the ground the sharp near window
    /// and the coarse far window reach, in metres. `maximumReach` is the
    /// longest shadow under a low sun, in the caster's heights, and
    /// `groundSoftness` the share of the soft shadow on the flat ground.
    /// `groundShadeStrength` is how dark the flat ground is next to what
    /// stands on it, whatever the sun does, 0 for none of it, which costs
    /// nothing. `groundShadeReachMeters` is the width its widest band is
    /// blurred to, and `groundShadeContact`, `groundShadeClose` and
    /// `groundShadeWide` how much the band at the wall, the close one and
    /// the wide one weigh. Applies live.
    func shadows(isEnabled: Bool = true,
                 strength: ImmersiveMapZoomCurve? = nil,
                 mapResolution: Int? = nil,
                 nearCoverageMeters: ImmersiveMapZoomCurve? = nil,
                 farCoverageMeters: ImmersiveMapZoomCurve? = nil,
                 maxCasterHeightMeters: Float? = nil,
                 normalOffsetTexels: Float? = nil,
                 softness: ImmersiveMapZoomCurve? = nil,
                 tint: ImmersiveMapRGBCurve? = nil,
                 maximumReach: Float? = nil,
                 groundSoftness: Float? = nil,
                 groundShadeStrength: Float? = nil,
                 groundShadeReachMeters: Float? = nil,
                 groundShadeContact: Float? = nil,
                 groundShadeClose: Float? = nil,
                 groundShadeWide: Float? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.shadows(isEnabled: isEnabled,
                                              strength: strength,
                                              mapResolution: mapResolution,
                                              nearCoverageMeters: nearCoverageMeters,
                                              farCoverageMeters: farCoverageMeters,
                                              maxCasterHeightMeters: maxCasterHeightMeters,
                                              normalOffsetTexels: normalOffsetTexels,
                                              softness: softness,
                                              tint: tint,
                                              maximumReach: maximumReach,
                                              groundSoftness: groundSoftness,
                                              groundShadeStrength: groundShadeStrength,
                                              groundShadeReachMeters: groundShadeReachMeters,
                                              groundShadeContact: groundShadeContact,
                                              groundShadeClose: groundShadeClose,
                                              groundShadeWide: groundShadeWide)
        return view
    }



    func pinSettings(_ pins: ImmersiveMapSettings.PinSettings) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.pinSettings(pins)
        return view
    }

    func pinSettings(shape: PinShape? = nil,
                        size: ImmersiveMapSettings.PinSettings.Size? = nil,
                        sizeScale: Float? = nil,
                        compressedScale: Float? = nil,
                        atlasSizePx: Int? = nil,
                        atlasPagesMax: Int? = nil,
                        borderWidthPx: Float? = nil,
                        borderColor: SIMD4<Float>? = nil,
                        fillColor: SIMD4<Float>? = nil,
                        contentInset: Float? = nil,
                        beamColor: SIMD4<Float>? = nil,
                        collisionPaddingPx: Float? = nil,
                        groupingThreshold: Int? = nil,
                        maxOffsetPx: Float? = nil,
                        collisionIterations: Int? = nil,
                        springK: Float? = nil,
                        smoothing: Float? = nil,
                        spreadsApart: Bool? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.pinSettings(shape: shape,
                                                     size: size,
                                                     sizeScale: sizeScale,
                                                     compressedScale: compressedScale,
                                                     atlasSizePx: atlasSizePx,
                                                     atlasPagesMax: atlasPagesMax,
                                                     borderWidthPx: borderWidthPx,
                                                     borderColor: borderColor,
                                                     fillColor: fillColor,
                                                     contentInset: contentInset,
                                                     beamColor: beamColor,
                                                     collisionPaddingPx: collisionPaddingPx,
                                                     groupingThreshold: groupingThreshold,
                                                     maxOffsetPx: maxOffsetPx,
                                                     collisionIterations: collisionIterations,
                                                     springK: springK,
                                                     smoothing: smoothing,
                                                     spreadsApart: spreadsApart)
        return view
    }

    func attributionSettings(_ attribution: ImmersiveMapSettings.AttributionSettings) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.attributionSettings(attribution)
        return view
    }

    /// Restyles the attribution badge without replacing the whole settings
    /// value: `nil` leaves a field unchanged. Because of that, `textColor`
    /// cannot be reset to `nil` here; pass a full `AttributionSettings`
    /// to `attributionSettings(_:)` instead.
    ///
    ///     ImmersiveMapView()
    ///         .attributionSettings(size: .large, position: .topLeading)
    ///
    /// `respectsBottomSafeArea: true` keeps a bottom badge above the home
    /// indicator of a map that runs under the safe area. In the engine's style files it sits
    /// at the very bottom (`AttributionSettings.respectsBottomSafeArea`).
    ///
    /// A line wider than the map scrolls along the edge to show every
    /// credit. `scrollsWhenOverflowing: false` cuts it with an ellipsis
    /// instead, and `scrollSpeed` (points a second) and
    /// `scrollPauseSeconds` (the rest at each end) set its pace.
    func attributionSettings(isVisible: Bool? = nil,
                             size: ImmersiveMapSettings.AttributionSettings.Size? = nil,
                             position: ImmersiveMapSettings.AttributionSettings.Position? = nil,
                             margin: Double? = nil,
                             respectsBottomSafeArea: Bool? = nil,
                             textColor: SIMD4<Float>? = nil,
                             emphasizesLeadingCredit: Bool? = nil,
                             isProvidedExternally: Bool? = nil,
                             showsEngineCredit: Bool? = nil,
                             scrollsWhenOverflowing: Bool? = nil,
                             scrollSpeed: Double? = nil,
                             scrollPauseSeconds: Double? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.attributionSettings(isVisible: isVisible,
                                                          size: size,
                                                          position: position,
                                                          margin: margin,
                                                          respectsBottomSafeArea: respectsBottomSafeArea,
                                                          textColor: textColor,
                                                          emphasizesLeadingCredit: emphasizesLeadingCredit,
                                                          isProvidedExternally: isProvidedExternally,
                                                          showsEngineCredit: showsEngineCredit,
                                                          scrollsWhenOverflowing: scrollsWhenOverflowing,
                                                          scrollSpeed: scrollSpeed,
                                                          scrollPauseSeconds: scrollPauseSeconds)
        return view
    }

    /// Declares that the app shows the data credit itself (its own overlay, an
    /// about screen), so hiding the badge stops logging the attribution
    /// warning. The license obligation stays with the app: the credit has to
    /// stay visible on or next to the map, on every screen that shows one.
    ///
    /// What each provider requires and where it has to appear:
    /// https://github.com/artembobkin/ImmersiveMap#attribution
    func attributionProvidedExternally(_ isProvidedExternally: Bool = true) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.attributionProvidedExternally(isProvidedExternally)
        return view
    }

    func postProcessingSettings(_ postProcessing: ImmersiveMapSettings.PostProcessingSettings) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.postProcessingSettings(postProcessing)
        return view
    }

    /// The master switch of the post-processing: the effects applied to the
    /// finished world before the labels and the pins are drawn over it
    /// (`fxaa`, `bloom`, `clouds`, `weather`). Off, none of them runs whatever its own switch
    /// says, and the post-processing costs the frame nothing. On, each
    /// runs by its own switch. On in the engine's style files.
    func postProcessing(isEnabled: Bool) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.postProcessing(isEnabled: isEnabled)
        return view
    }

    /// FXAA smooths geometry silhouettes before weather, labels and pins.
    /// Both bundled styles enable it. Use `.fxaa(isEnabled: false)` to
    /// skip this fullscreen draw.
    func fxaa(isEnabled: Bool = true) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.fxaa(isEnabled: isEnabled)
        return view
    }

    /// A glow around the bright parts of the world: lit windows, lamps,
    /// illuminated spires. Off in the engine's style files. `threshold` is
    /// how bright a pixel must be to glow (0 to 1), `intensity` how much of
    /// the glow is added, `scatter` how far it spreads (0 a tight halo, 1
    /// the widest haze), and an omitted value stays as configured. The
    /// labels stay sharp over it. It costs five passes over small textures
    /// and one over the whole frame, which FXAA shares when both are on.
    func bloom(isEnabled: Bool = true,
               threshold: Double? = nil,
               intensity: Double? = nil,
               scatter: Double? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.bloom(isEnabled: isEnabled,
                                             threshold: threshold,
                                             intensity: intensity,
                                             scatter: scatter)
        return view
    }

    /// Drifting clouds from the archived NASA Blue Marble composite, under
    /// the labels and pins. They fade out as the camera approaches the
    /// surface. A stationary camera reuses the finished world texture.
    /// Coverage ranges from 0 (clear) to 1 (densest), initially 0.5.
    /// Independent of `weather`. Call `.clouds()` to turn them on.
    func clouds(isEnabled: Bool = true, coverage: Double? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.clouds(isEnabled: isEnabled, coverage: coverage)
        return view
    }

    /// Animates `.rain` or `.snow` under the labels and pins. Precipitation
    /// fades in over the first zoom level after the globe unrolls. When
    /// the globe is disabled, precipitation is visible at every zoom.
    /// The map starts with `.clear`. A stationary map reuses the finished
    /// world while only the weather moves.
    ///
    /// The camera projects falling drops and flakes. Looking straight down
    /// foreshortens the trails. `intensity` ranges from 0 (off) to 1 (heavy),
    /// and `wind` from -1 (west) to 1 (east). Omitted values stay as configured.
    func weather(_ weather: ImmersiveMapSettings.PostProcessingSettings.Weather,
                 intensity: Double? = nil,
                 wind: Double? = nil) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.weather(weather, intensity: intensity, wind: wind)
        return view
    }

    /// MSAA 4x on the world pass. Off in the engine's style files: four depth and colour
    /// samples per pixel clean geometry silhouettes (buildings, models most
    /// visibly) at a real cost in memory bandwidth, while the map's own
    /// lines are antialiased analytically either way. Falls back to what
    /// the device supports; changing it recreates the renderer. See
    /// `PostProcessingSettings.multisampleCount` for other counts.
    func msaa(isEnabled: Bool = true) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.msaa(isEnabled: isEnabled)
        return view
    }

    func debugSettings(_ debug: ImmersiveMapSettings.DebugSettings) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.debugSettings(debug)
        return view
    }

    /// The debug panel: camera coordinates, renderer diagnostics and the
    /// bench controls, drawn over the map. A development aid, shipped
    /// apart from the engine in the `ImmersiveMapDebug` product, so an app
    /// that links `ImmersiveMap` alone carries nothing of it. Linking it,
    /// the panel is `ImmersiveMapDebugPanel.hud`, and this installs it and
    /// turns it on (`DebugSettings.enableDebugPanel`). `zoomBadge` shows
    /// or hides the panel's zoom badge in the map's top trailing corner,
    /// the camera's zoom and the planning zoom
    /// (`DebugSettings.showsZoomBadge`, on in the engine's style files), an omitted value
    /// left as configured:
    ///
    ///     import ImmersiveMapDebug
    ///
    ///     ImmersiveMapView()
    ///         .debugPanel(.hud, zoomBadge: false)
    ///
    /// A host view keeps the first panel it is given. `enableDebugPanel`
    /// shows and hides it from then on.
    func debugPanel(_ panel: ImmersiveMapDebugPanel, zoomBadge: Bool? = nil) -> ImmersiveMapView {
        var view = self
        view.debugPanel = panel
        view.settings = view.settings?.debugPanel(true, zoomBadge: zoomBadge)
        return view
    }

    /// Hides every control drawn over the map at once, for a clean frame:
    /// the debug panel, the camera's on-screen controls and the control
    /// zones. Each keeps its configuration and the debug panel the values
    /// dragged in it, so `controlsHidden(false)` brings them back as they
    /// were, without rebuilding the renderer. The attribution stays, as
    /// the map data's license requires.
    ///
    ///     ImmersiveMapView()
    ///         .debugPanel(.hud)
    ///         .controlsHidden(isRecording)
    ///
    /// See `ImmersiveMapSettings.ControlsSettings`.
    func controlsHidden(_ isHidden: Bool = true) -> ImmersiveMapView {
        var view = self
        view.settings = view.settings?.controlsHidden(isHidden)
        return view
    }

}

private extension ImmersiveMapView {
    struct CameraUIControls {
        let isEnabled: Bool
        let maximumPitch: Float?
    }

    static var defaultCameraControlsPosition: ImmersiveMapCameraPosition {
        ImmersiveMapCameraPosition(latitudeDegrees: 0,
                                   longitudeDegrees: 0,
                                   zoom: 0)
    }
}
