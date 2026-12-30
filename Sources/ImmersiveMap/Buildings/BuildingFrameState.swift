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

    /// The ground the frame wants buildings on, each piece with its tile,
    /// without the tiles beside the view (`PyramidCoverage.pieces`).
    var wanted: [PyramidCoverage.Piece] = []
    /// Every building tile the frame draws, with the cells of it that
    /// draw: the models a tile carries draw over the same ground as its
    /// buildings (`ModelTileRenderSubsystem`).
    var placements: [BuildingPlacement] = []
    /// The roofs of the buildings the frame draws, as far as they have
    /// risen, by the ground they stand on: a label on a roof rises with the
    /// buildings drawn under it, whichever tile draws them, and a tree
    /// stands on no building.
    var roofs: BuildingRoofCoverage = .none
    /// Moves when `roofs` would answer otherwise: the labels on the roofs
    /// are placed again then.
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
}
