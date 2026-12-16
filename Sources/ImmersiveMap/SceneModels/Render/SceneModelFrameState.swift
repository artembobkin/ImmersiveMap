// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import ModelTileFormat

/// One model tile that casts into the frame's shadow map: the loaded tile,
/// the copy of the world it draws in and the step of its rise it casts at.
/// Its models never move, so the rendered shadow map serves until the set
/// of them changes.
struct StaticModelCasterKey: Hashable {
    let tile: ObjectIdentifier
    let worldWrap: Int8
    /// The step of its rise out of the ground the tile casts at
    /// (`ShadowMapReuseController.riseStep`), 1 at full height: a step up
    /// changes the casters.
    var riseStep: Float = 1
}

/// The map's own buildings a frame leaves out, by tile feature id: a model
/// drawn this frame stands in for each.
///
/// An id names a building only within a zoom. The deepest map tiles carry
/// one feature per OSM element, and the tiles above them merge buildings
/// into groups that go by the id of one member, so the same id is one
/// building in one zoom and a group of buildings in another. A model tile
/// therefore lists what it replaces zoom by zoom (`byMapTileZoom`), and a
/// map tile takes the list of its own zoom.
struct ReplacedBuildings: Equatable {
    static let none = ReplacedBuildings()

    /// Left out of the map tiles of one zoom, by that zoom.
    var byMapTileZoom: [Int: Set<UInt64>] = [:]

    var isEmpty: Bool {
        byMapTileZoom.values.allSatisfy(\.isEmpty)
    }

    /// The ids left out of a map tile of `zoom`: the list of that zoom, and
    /// for a tile deeper than every list the deepest one, since the tiles
    /// below the archive's deepest carry the same one feature per element.
    /// A shallower tile with no list of its own takes none: its ids are
    /// groups the deeper lists know nothing of.
    func ids(forMapTileZoom zoom: Int) -> Set<UInt64> {
        if let exact = byMapTileZoom[zoom] {
            return exact
        }
        if let deepest = byMapTileZoom.keys.max(), zoom > deepest {
            return byMapTileZoom[deepest] ?? []
        }
        return []
    }

    mutating func formUnion(byMapTileZoom other: [Int: Set<UInt64>]) {
        for (zoom, ids) in other {
            byMapTileZoom[zoom, default: []].formUnion(ids)
        }
    }
}

struct SceneModelFrameState {
    static let empty = SceneModelFrameState(hasActiveAnimations: false,
                                            hasShadowCasters: false,
                                            hasDrawnModels: false,
                                            pathAnimationResults: [])

    var hasActiveAnimations: Bool
    /// At least one model survived light-frustum culling this frame; feeds the
    /// shadow-pass gate together with the building-caster check.
    var hasShadowCasters: Bool
    /// At least one of those casters can move between frames (the app's
    /// scene models): the shadow
    /// map is rendered again every frame while one is in it.
    var hasMovingShadowCasters = false
    /// The casters that never move, the models of the model tiles. The
    /// shadow map is rendered again when this set changes.
    var staticShadowCasters: Set<StaticModelCasterKey> = []
    /// The map's own buildings this frame leaves out (`TileBuildingRange`):
    /// a model drawn this frame stands in for each, and lists its
    /// building's outline and parts one by one. A building is named only
    /// once its model is loaded and shown, so there is never a frame with
    /// neither.
    var replacedBuildings = ReplacedBuildings.none
    /// At least one model draws in the world pass this frame.
    var hasDrawnModels: Bool
    /// Path animations that ended on this frame, with the transform they left
    /// the model at; the engine forwards them so the controller's descriptor
    /// stays truthful and the app's completion fires exactly once.
    var pathAnimationResults: [SceneModelPathAnimationResult]
}

extension SceneModelFrameState: FrameState {
    init() {
        self = .empty
    }
}

/// What the model tiles tell the frame (`FrameStateBoard`), set in `update`
/// by `ModelTileRenderSubsystem`.
struct ModelTileFrameState: FrameState {
    /// The model tiles still on their way this frame with nothing drawn in
    /// their place, each of the zoom of its level of detail
    /// (`ModelTileDetail.tileZoom`): the buildings under them wait, so the
    /// ones a model stands in for are left out from their first frame
    /// instead of standing until the model comes. A tile whose ground
    /// another level's tiles draw meanwhile is not here: those models have
    /// the buildings out already.
    var pendingTiles: Set<Tile> = []
    /// The zoom of the frame's finest map tiles
    /// (`VisibleContentState.tileZoomLevel`), `Int.max` while the models are
    /// not raised: a map tile of it stands for its ground at the finer
    /// levels' zooms too.
    var baseMapZoom: Int = .max

    /// Whether a model tile over a map tile's ground is still on its way:
    /// the one the map tile lies in, of any level of detail, or, for a map
    /// tile of the frame's base zoom, one of the finer model tiles
    /// under it, which that map tile asked for (`wantedTiles`). Any other
    /// map tile coarser than the model tile does not wait for it, as a map
    /// tile coarser than every level never did.
    func isPending(over mapTile: Tile) -> Bool {
        guard pendingTiles.isEmpty == false else { return false }
        if mapTile.z >= baseMapZoom,
           pendingTiles.contains(where: { $0.z > mapTile.z && $0.findParentTile(atZoom: mapTile.z) == mapTile }) {
            return true
        }
        return ModelTileDetail.allCases.contains { detail in
            mapTile.findParentTile(atZoom: detail.tileZoom).map(pendingTiles.contains) ?? false
        }
    }
}
