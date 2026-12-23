// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// Owns the model tiles' controller attached to a single map view runtime.
/// Asks for a frame when the app changes the hidden models, and hands their
/// ids to the renderer.
@MainActor
final class ImmersiveMapModelTilesRuntime: @preconcurrency HiddenModelTileModelsSource {
    private weak var controller: ImmersiveMapModelTilesController?

    var hiddenModelIDs: Set<String> {
        controller?.hiddenModelIDs ?? []
    }

    func attachController(_ newController: ImmersiveMapModelTilesController?,
                          renderRuntime: ImmersiveMapRenderRuntime) {
        guard controller !== newController else {
            return
        }

        controller?.clearChangeHandler(ownedBy: self)
        controller = newController
        // The app hides a model from any thread: the frame is asked for
        // from there.
        newController?.setChangeHandler({ [weak renderRuntime] in
            renderRuntime?.requestFrame()
        }, owner: self)
        // Attached or detached, its hidden models go or come back.
        renderRuntime.requestFrame()
    }

    func detachController() {
        controller?.clearChangeHandler(ownedBy: self)
        controller = nil
    }
}
