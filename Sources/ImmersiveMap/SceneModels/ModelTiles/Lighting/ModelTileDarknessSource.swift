// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

/// The one seam between the models' lighting and whoever holds the app's
/// controller: the map view's runtime. The frame reads it once, on the main
/// thread.
protocol ModelTileDarknessSource: AnyObject {
    /// The darkness the app set over the style's, nil for the style's own
    /// (`ImmersiveMapSettings.ModelLightingSettings.darkness`).
    var appDarkness: Double? { get }
}

/// No darkness of the app's: the source of a renderer that was given none, a
/// picture or a video export, which draw by the darkness of their settings.
final class EmptyModelTileDarknessSource: ModelTileDarknessSource {
    var appDarkness: Double? { nil }
}
