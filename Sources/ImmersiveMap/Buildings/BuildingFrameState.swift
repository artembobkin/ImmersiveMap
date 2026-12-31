// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// What the buildings tell the frame (`FrameStateBoard`), set in `update`
/// by `BuildingExtrusionRenderSubsystem`.
struct BuildingFrameState: FrameState {
    /// A building tile standing over its ground, and since when it has
    /// risen out of it (`ExtrusionRise.startTime(of:)`).
    struct Standing {
        let square: VisibleTile
        let since: TimeInterval
    }

    /// The building tiles over the ground in view, with the cells of each
    /// that draw. The models a tile carries draw over the same ground as its
    /// buildings (`ModelTileRenderSubsystem`).
    var placements: [BuildingPlacement] = []
    /// The tiles beside the view, placed for their models, which reach over
    /// a tile's edge. Their buildings are not the frame's.
    var besidePlacements: [BuildingPlacement] = []
    /// The closer tiles the frame asked for (`BuildingTileStore`), drawn,
    /// on their way, or loaded ahead of the view.
    var closerTiles: [Tile] = []
    /// How far the buildings of each placement have risen out of the
    /// ground, 0 to 1, 0 for the ones lying flat, by the tile's square.
    var rises: [VisibleTile: Float] = [:]
    /// Moves when `rise(over:)` would answer otherwise: the labels on the
    /// roofs are placed again then.
    var roofsSignature: Int = 0
    /// The placements whose buildings stand this frame, not the ones lying
    /// flat. What casts shadows.
    var standingPlacements: [BuildingPlacement] = []
    /// The step of its rise each standing placement casts its shadows at
    /// (`ShadowMapReuseController.riseStep`), index-aligned with
    /// `standingPlacements`: the shadow map is drawn again when one of them
    /// rises a step.
    var standingRiseSteps: [Float] = []
    /// Where buildings stand: a model coming up over them takes their
    /// height, so it never rises out of the middle of a standing building.
    var standing: [Standing] = []

    /// How far the buildings over a map tile's ground have risen, whichever
    /// tiles draw them: a label on a roof rises with them. 0 where none
    /// stand.
    func rise(over tile: Tile) -> Float {
        rises.lazy.filter { $0.key.tile.sharesGround(with: tile) }.map(\.value).max() ?? 0
    }
}
