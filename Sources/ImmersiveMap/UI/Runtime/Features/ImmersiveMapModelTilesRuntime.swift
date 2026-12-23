// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// Owns the model tiles' controller attached to a single map view runtime.
/// Asks for a frame when the app changes the hidden models, and hands their
/// ids to the renderer. Hands the renderer's stores the tiles the app gave,
/// and has them ask again for the tiles the app says have changed.
@MainActor
final class ImmersiveMapModelTilesRuntime: @preconcurrency HiddenModelTileModelsSource {
    private weak var controller: ImmersiveMapModelTilesController?
    private let localModelTiles = LocalTilesRelay()
    private let localBuildingTiles = LocalTilesRelay()

    /// The tiles of the controller attached now, for the stores of every
    /// renderer this map builds.
    nonisolated var localTiles: LocalTileSources {
        LocalTileSources(models: localModelTiles, buildings: localBuildingTiles)
    }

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
        let map = WeakRenderRuntime(runtime: renderRuntime)
        newController?.setTileHandlers(refresh: { completion in
            Task { @MainActor in
                Self.refresh(map, completion: completion)
            }
        }, localTiles: { models, buildings, completion in
            Task { @MainActor in
                Self.localTilesDidChange(map, models: models, buildings: buildings, completion: completion)
            }
        })
        // Attached or detached, its tiles take the place of the sources'
        // or give it back.
        let models = localModelTiles.setTarget(newController?.localModelTiles)
        let buildings = localBuildingTiles.setTarget(newController?.localBuildingTiles)
        if models.isEmpty == false || buildings.isEmpty == false {
            renderRuntime.localTilesDidChange(models: models, buildings: buildings, completion: { _ in })
        }
        // And its hidden models go or come back.
        renderRuntime.requestFrame()
    }

    func detachController() {
        controller?.clearChangeHandler(ownedBy: self)
        controller = nil
    }

    /// The stores of the renderer the map has now are asked. One let go of
    /// first (the renderer built again, another source in the settings) is
    /// `released`, and the one there then is asked.
    private static func refresh(_ map: WeakRenderRuntime,
                                completion: @escaping @Sendable (ImmersiveMapModelTilesRefreshOutcome) -> Void) {
        guard let renderRuntime = map.runtime else {
            completion(.incomplete)
            return
        }
        renderRuntime.refreshModelTiles { outcome in
            Task { @MainActor in
                switch outcome {
                case .current: completion(.current)
                case .incomplete: completion(.incomplete)
                case .released: refresh(map, completion: completion)
                }
            }
        }
    }

    private static func localTilesDidChange(_ map: WeakRenderRuntime,
                                            models: [Tile],
                                            buildings: [Tile],
                                            completion: @escaping @Sendable (ImmersiveMapModelTilesRefreshOutcome) -> Void) {
        guard let renderRuntime = map.runtime else {
            completion(.incomplete)
            return
        }
        renderRuntime.localTilesDidChange(models: models, buildings: buildings) { outcome in
            Task { @MainActor in
                switch outcome {
                case .current: completion(.current)
                case .incomplete: completion(.incomplete)
                case .released: localTilesDidChange(map, models: models, buildings: buildings, completion: completion)
                }
            }
        }
    }
}

/// The map's render runtime as the controller's handlers carry it, from
/// whichever thread the app calls on. Read on the main thread alone.
private struct WeakRenderRuntime: @unchecked Sendable {
    weak var runtime: ImmersiveMapRenderRuntime?
}
