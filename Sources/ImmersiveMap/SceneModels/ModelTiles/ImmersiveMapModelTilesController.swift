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
/// The hidden models stay hidden through a change of the settings and a
/// refresh of the tiles. A still capture and a tour's video are renderers
/// of their own with no controller, and draw every model.
///
/// When the server's tiles may have changed, `refresh()` reads them again
/// with the ones drawn staying until the new ones are in, and
/// `setLocalTiles(models:buildings:)` draws tiles the app put together
/// itself before the server has them.
///
/// Thread-safe (`@unchecked Sendable`): all mutable state is serialized by
/// `lock`, so the ids can be read and set from any thread.
public final class ImmersiveMapModelTilesController: @unchecked Sendable {
    private let lock = NSLock()
    private var hiddenIDs: Set<String> = []
    private var changeHandler: (() -> Void)?
    private var refreshHandler: RefreshHandler?
    private var localTilesHandler: LocalTilesHandler?
    /// The tiles the app gave, the map's side of them.
    let localModelTiles = LocalTiles()
    let localBuildingTiles = LocalTiles()

    typealias RefreshHandler = @Sendable (@escaping @Sendable (ImmersiveMapModelTilesRefreshOutcome) -> Void) -> Void
    typealias LocalTilesHandler = @Sendable (_ models: [Tile],
                                             _ buildings: [Tile],
                                             @escaping @Sendable (ImmersiveMapModelTilesRefreshOutcome) -> Void) -> Void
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

    /// Reads the closer building tiles and their models again
    /// (``ImmersiveMapView/buildingTiles(_:headers:)``), for a server whose
    /// tiles may have changed. The map's own tiles, with the buildings and
    /// the models of zooms up to 15, are taken not to change under their
    /// address and are not read again. The tiles in view draw as they are
    /// until their new contents are on the GPU, and give way to them between two frames,
    /// with no rise out of the ground. Each is asked for by its ETag, so
    /// one that has not changed is an HTTP 304 and is not loaded again.
    /// One the server has no more goes. The tiles out of view are let go
    /// of and come back as the server has them.
    ///
    /// Other headers for the requests are set as the source is, with
    /// `ImmersiveMapView.buildingTiles(_:headers:)`: a change of the headers
    /// alone reads the tiles again in this way by itself.
    ///
    /// Returns once every model tile in view has its answer and the new
    /// ones have been drawn: `current`, or `incomplete` when a tile could
    /// not be read or the controller is attached to no map. A tile that
    /// could not be read stays and is asked for again after a pause, or at
    /// once by another call. A call during another refresh asks for the
    /// tiles once more, and both return together. A map that draws no
    /// frames (off screen) keeps the call waiting for them.
    ///
    /// A model hidden by its id is hidden in the new tiles too, so showing
    /// it there and taking a stand-in away right after this returns is one
    /// frame of the map:
    ///
    ///     sceneModels.add(standIn)
    ///     modelTiles.setHiddenModelIDs(["way/123"])
    ///     // The server has the new model in its tiles.
    ///     if await modelTiles.refresh() == .current {
    ///         modelTiles.setHiddenModelIDs([])
    ///         sceneModels.remove(id: standIn.id)
    ///     }
    @discardableResult
    public func refresh() async -> ImmersiveMapModelTilesRefreshOutcome {
        guard let handler = lock.withLock({ refreshHandler }) else {
            return .incomplete
        }
        return await withCheckedContinuation { continuation in
            handler { continuation.resume(returning: $0) }
        }
    }

    /// Draws tiles of the app's own in place of the ones the sources have
    /// at the same addresses: the model tiles' and the building tiles', of
    /// the same formats. For an app that puts a tile together itself and
    /// shows it before its server has it.
    ///
    /// A local street from `ImmersiveMapLocalTile.generatedBuildings(in:)`
    /// adds its models to the source tile. It keeps the source's other
    /// buildings, models and roofs. The usual transitions, hidden ids and
    /// the map's day and night lighting apply to these models too.
    ///
    ///     let street = try ImmersiveMapLocalTile.generatedBuildings(in: folder)
    ///     await modelTiles.setLocalTiles(buildings: street)
    ///
    /// The tiles given take the place of all those given before, and a
    /// layer left out has none. An address no longer given is the source's
    /// again. What is drawn at an address stays until its new tile is on
    /// the GPU, and no other tile is asked for. The tiles stay through a
    /// change of the settings and a refresh, and are not kept on disk. A
    /// map without a source of a layer draws none of that layer's.
    ///
    /// To go over to the server's own tiles without the old ones in
    /// between, have them read anew first:
    ///
    ///     await modelTiles.setLocalTiles(models: [ImmersiveMapLocalTile(z: 16, x: x, y: y, data: data)])
    ///     // The server has the tile now.
    ///     await modelTiles.refresh()
    ///     await modelTiles.setLocalTiles()
    ///
    /// Returns as `refresh()` does, once the tiles in view are drawn. With
    /// no map attached the tiles are kept for the map to come, and the
    /// answer is `incomplete`.
    @discardableResult
    public func setLocalTiles(models: [ImmersiveMapLocalTile] = [],
                              buildings: [ImmersiveMapLocalTile] = []) async -> ImmersiveMapModelTilesRefreshOutcome {
        let changedModels = localModelTiles.set(models)
        let changedBuildings = localBuildingTiles.set(buildings)
        if changedModels.isEmpty, changedBuildings.isEmpty {
            return .current
        }
        guard let handler = lock.withLock({ localTilesHandler }) else {
            return .incomplete
        }
        return await withCheckedContinuation { continuation in
            handler(changedModels, changedBuildings) { continuation.resume(returning: $0) }
        }
    }

    // MARK: - The map view's side

    /// What the map does for `refresh()` and for a change of the local
    /// tiles, under the owner of the change handler.
    func setTileHandlers(refresh: RefreshHandler?, localTiles: LocalTilesHandler?) {
        lock.withLock {
            refreshHandler = refresh
            localTilesHandler = localTiles
        }
    }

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
                refreshHandler = nil
                localTilesHandler = nil
            }
        }
    }
}

/// How a refresh of the model tiles ended
/// (`ImmersiveMapModelTilesController.refresh()`): `current` when every
/// model tile in view is as the server has it, and `incomplete` when some
/// could not be read and stay as they were.
public enum ImmersiveMapModelTilesRefreshOutcome: Sendable {
    case current
    case incomplete
}
