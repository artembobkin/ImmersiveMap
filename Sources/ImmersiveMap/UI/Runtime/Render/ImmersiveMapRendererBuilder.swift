// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import QuartzCore

/// Assembles a `RenderFrameEngine` from the current runtime graph.
/// Creates the render camera and wires renderer dependencies without exposing assembly details to the view.
@MainActor
final class ImmersiveMapRendererBuilder {
    private let cameraRuntime: ImmersiveMapCameraRuntime
    private let pinRuntime: ImmersiveMapPinRuntime
    private let annotationRuntime: ImmersiveMapAnnotationRuntime
    private let sceneModelRuntime: ImmersiveMapSceneModelRuntime
    private let layerRuntime: ImmersiveMapLayerRuntime
    private let tileGridRuntime: ImmersiveMapTileGridRuntime
    private let darknessRuntime: ImmersiveMapDarknessRuntime
    private let modelTilesRuntime: ImmersiveMapModelTilesRuntime
    private let renderRuntime: ImmersiveMapRenderRuntime
    private let selectionHandler: ImmersiveMapSelectionHandler
    private let debugOverlayControls: DebugOverlayControlState
    private let debugOverlayHUDSnapshotStore: DebugOverlayHUDSnapshotStore
    private let tileTraceRecorder: TileTraceRecorder
    private let baseLabelTraceRecorder: BaseLabelTraceRecorder

    init(cameraRuntime: ImmersiveMapCameraRuntime,
         pinRuntime: ImmersiveMapPinRuntime,
         annotationRuntime: ImmersiveMapAnnotationRuntime,
         sceneModelRuntime: ImmersiveMapSceneModelRuntime,
         layerRuntime: ImmersiveMapLayerRuntime,
         tileGridRuntime: ImmersiveMapTileGridRuntime,
         darknessRuntime: ImmersiveMapDarknessRuntime,
         modelTilesRuntime: ImmersiveMapModelTilesRuntime,
         renderRuntime: ImmersiveMapRenderRuntime,
         selectionHandler: ImmersiveMapSelectionHandler,
         debugOverlayControls: DebugOverlayControlState,
         debugOverlayHUDSnapshotStore: DebugOverlayHUDSnapshotStore,
         tileTraceRecorder: TileTraceRecorder,
         baseLabelTraceRecorder: BaseLabelTraceRecorder) {
        self.cameraRuntime = cameraRuntime
        self.pinRuntime = pinRuntime
        self.annotationRuntime = annotationRuntime
        self.sceneModelRuntime = sceneModelRuntime
        self.layerRuntime = layerRuntime
        self.tileGridRuntime = tileGridRuntime
        self.darknessRuntime = darknessRuntime
        self.modelTilesRuntime = modelTilesRuntime
        self.renderRuntime = renderRuntime
        self.selectionHandler = selectionHandler
        self.debugOverlayControls = debugOverlayControls
        self.debugOverlayHUDSnapshotStore = debugOverlayHUDSnapshotStore
        self.tileTraceRecorder = tileTraceRecorder
        self.baseLabelTraceRecorder = baseLabelTraceRecorder
    }

    func makeRenderer(layer: CAMetalLayer,
                      settings: ImmersiveMapSettings,
                      cameraPosition: ImmersiveMapCameraPosition?) throws -> RenderFrameEngine {
        let renderCamera = cameraRuntime.makeRenderCamera(settings: settings,
                                                          cameraPosition: cameraPosition)
        let eventSink = ImmersiveMapRenderEventSink(renderRuntime: renderRuntime,
                                                    selectionHandler: selectionHandler,
                                                    annotationRuntime: annotationRuntime,
                                                    sceneModelRuntime: sceneModelRuntime,
                                                    debugOverlayHUDSnapshotStore: debugOverlayHUDSnapshotStore)
        let styleRuntime = MapStyleRuntime(settings: settings)
        return try RenderFrameEngine(layer: layer,
                                     pinSource: pinRuntime,
                                     annotationSource: annotationRuntime,
                                     sceneModelSource: sceneModelRuntime,
                                     layerSource: layerRuntime,
                                     tileGridSource: tileGridRuntime,
                                     modelTileDarknessSource: darknessRuntime,
                                     hiddenModelTileModelsSource: modelTilesRuntime,
                                     localTiles: modelTilesRuntime.localTiles,
                                     styleRuntime: styleRuntime,
                                     settings: settings,
                                     debugOverlayControls: debugOverlayControls,
                                     renderCamera: renderCamera,
                                     presentationStateResolver: cameraRuntime.presentationStateResolver,
                                     eventSink: eventSink,
                                     tileTraceRecorder: tileTraceRecorder,
                                     baseLabelTraceRecorder: baseLabelTraceRecorder)
    }
}
