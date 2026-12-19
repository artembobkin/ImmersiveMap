// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// Owns the darkness controller attached to a single map view runtime. Asks
/// for a frame when the app changes the darkness, hands its value to the
/// renderer, and tells the controller the style's.
@MainActor
final class ImmersiveMapDarknessRuntime: @preconcurrency ModelTileDarknessSource {
    private weak var controller: ImmersiveMapDarknessController?

    var appDarkness: Double? {
        controller?.appDarkness
    }

    func attachController(_ newController: ImmersiveMapDarknessController?,
                          settings: ImmersiveMapSettings,
                          renderRuntime: ImmersiveMapRenderRuntime) {
        guard controller !== newController else {
            return
        }

        controller?.clearChangeHandler(ownedBy: self)
        controller = newController
        // The app sets the darkness from any thread: the frame is asked
        // for from there.
        newController?.setChangeHandler({ [weak renderRuntime] in
            renderRuntime?.requestFrame()
        }, owner: self)
        apply(settings: settings)
        renderRuntime.requestFrame()
    }

    /// The style's darkness, for the controller to answer with while the
    /// app has set none.
    func apply(settings: ImmersiveMapSettings) {
        controller?.setStyleDarkness(settings.scene.modelLighting.darkness, owner: self)
    }

    /// The settings with the app's darkness in them, for a renderer of its
    /// own that has no controller: the video export.
    func applyingDarkness(to settings: ImmersiveMapSettings) -> ImmersiveMapSettings {
        settings.modelLighting(darkness: appDarkness)
    }

    func detachController() {
        controller?.clearChangeHandler(ownedBy: self)
        controller = nil
    }
}
