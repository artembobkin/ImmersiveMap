// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import ImmersiveMap
import Foundation

/// The 3D buildings group's graph axes and titles, kept out of the AppKit
/// view so they can be tested without a window. The panel edits the depth
/// bias of the buildings' models from the model tiles
/// (`ImmersiveMapSettings.BuildingModelsSettings.depthBias`) live, on a
/// graph over the zoom like the air's, and how dark it is for them
/// (`ImmersiveMapSettings.ModelLightingSettings.darkness`) on a slider.
/// Nothing else has either.
enum DebugOverlayBuildingModelsSettingsPlanner {
    /// The bias over the zoom, zero to the setting's own ceiling.
    static let depthBiasAxes = DebugOverlayZoomCurveAxes(
        zoomRange: DebugOverlayGroundFogSettingsPlanner.zoomRange,
        valueRange: 0...Double(ImmersiveMapSettings.BuildingModelsSettings.maximumDepthBias))

    static func depthBiasTitle(_ depthBias: ImmersiveMapZoomCurve, cameraZoom: Double) -> String {
        depthBiasText(Double(depthBias.value(atZoom: cameraZoom)))
    }

    static func depthBiasText(_ depthBias: Double) -> String {
        String(format: "Depth bias %.3f", depthBias)
    }

    /// The day to the night.
    static let darknessRange: ClosedRange<Double> = 0...1

    static func darknessTitle(_ darkness: Double) -> String {
        String(format: "Darkness %.2f", darkness)
    }
}
