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
    /// What is left of the tile when the app has hidden some of its models
    /// (`ModelTileCut.revision`), 0 for the whole tile: a model hidden or
    /// shown changes the casters.
    var cut = 0
    /// A finer tile taking a quarter changes which models cast.
    var quarters: UInt8 = TileQuarters.all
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
    /// The ids of the models of the model tiles the frame draws. A
    /// building that names one (`BuildingTile.modelRanges`) is left out of
    /// the world pass of the same frame and casts for the model by its far
    /// faces alone, so the model is not in its own building's shadow. A
    /// model is here only once it is loaded and shown, so there is never a
    /// frame with neither.
    var drawnModelIDs: Set<String> = []
    /// The models of the frame's model tiles the app has hidden
    /// (`ImmersiveMapModelTilesController.hiddenModelIDs`). The shadows are
    /// cast by the buildings, a model's own building for it, and a hidden
    /// model's building casts none: what the app stands there casts.
    var hiddenDrawnModelIDs: Set<String> = []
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
