// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// The app's handle on the 3D models of the model tiles. Attach it with
/// `ImmersiveMapView.modelTiles(_:)` and hide single models by their ids:
///
///     @State private var modelTiles = ImmersiveMapModelTilesController()
///
///     ImmersiveMapView()
///         .modelTiles(modelTiles)
///
///     modelTiles.setHiddenModelIDs(["way/123"])
///     modelTiles.setHiddenModelIDs([])           // every model back
///
/// For an app that shows another model of a building before the tiles have
/// it: hide the old one by its id and stand the new one in its place as a
/// scene model (`ImmersiveMapSceneModelsController`).
///
/// The ids are the ones the model tiles carry (`way/123`), and they hold
/// for every tile of every zoom, loaded or yet to load. A change applies to
/// the next frame, which the map draws by itself, and loads nothing: a
/// model is a range of its tile's indices, and the frame draws the others,
/// in the picture and in the shadows. The building a hidden model stands in
/// for stays left out while the model's tile draws, so the app's own model
/// can stand there.
///
/// The hidden models stay hidden through a change of the settings. A still
/// capture and a tour's video are renderers of their own with no
/// controller, and draw every model.
///
/// Thread-safe (`@unchecked Sendable`): all mutable state is serialized by
/// `lock`, so the ids can be read and set from any thread.
public final class ImmersiveMapModelTilesController: @unchecked Sendable {
    private let lock = NSLock()
    private var hiddenIDs: Set<String> = []
    private var changeHandler: (() -> Void)?
    private weak var changeHandlerOwner: AnyObject?

    /// A controller that hides no model.
    public init() {}

    /// The ids of the models hidden (`setHiddenModelIDs(_:)`).
    public var hiddenModelIDs: Set<String> {
        lock.withLock { hiddenIDs }
    }

    /// Leaves the models of `ids` out of the model tiles, their shadows
    /// too, and draws every other: the set takes the place of the last
    /// one, and an empty one brings every model back.
    public func setHiddenModelIDs(_ ids: some Sequence<String>) {
        let next = Set(ids)
        lock.lock()
        let isChanged = hiddenIDs != next
        hiddenIDs = next
        let changeHandler = changeHandler
        lock.unlock()
        if isChanged {
            changeHandler?()
        }
    }

    // MARK: - The map view's side

    func setChangeHandler(_ handler: (() -> Void)?, owner: AnyObject) {
        lock.withLock {
            changeHandler = handler
            changeHandlerOwner = owner
        }
    }

    /// Lets go of the map only if `owner` still owns the handler: tearing
    /// down an old host view must not detach the controller from a new view
    /// that has already rebound it to itself.
    func clearChangeHandler(ownedBy owner: AnyObject) {
        lock.withLock {
            if changeHandlerOwner === owner {
                changeHandler = nil
                changeHandlerOwner = nil
            }
        }
    }
}
