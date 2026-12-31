// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

//
//  TilePlacementState.swift
//  ImmersiveMap
//

import Foundation

struct TilePlacementState {
    static let empty = TilePlacementState(placeTilesContext: .empty,
                                          treePlaceTilesContext: .empty,
                                          placementVersion: 0,
                                          visibleTilesCount: 0,
                                          readyTilesCount: 0,
                                          requestedTilesCount: 0,
                                          renderedTilesCount: 0)

    let placeTilesContext: PlaceTilesContext
    /// The tiles that may draw their trees this frame, each in its own
    /// place, with no overlaps (`TreeCoveragePlanner`). Empty on the globe.
    let treePlaceTilesContext: PlaceTilesContext
    /// The buildings of the tiles beside the view, for the models that
    /// reach into it (`BuildingFrameState.besidePlacements`).
    var besideBuildings: [BuildingPlacement] = []
    let placementVersion: UInt64
    let visibleTilesCount: Int
    let readyTilesCount: Int
    let requestedTilesCount: Int
    let renderedTilesCount: Int
}

extension TilePlacementState: FrameState {
    init() {
        self = .empty
    }
}
