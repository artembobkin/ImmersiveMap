// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

//
//  TilePointToScreenPointTypes.swift
//  ImmersiveMap
//

import Foundation
import simd

struct TilePointInput {
    var uv: SIMD2<Float>
    var tile: SIMD3<Int32>
    var tileSlotIndex: UInt32 = 0
    /// The building the point's label names, by the feature id the map's
    /// tiles and the building tiles share, for a label that stands on its
    /// roof. 0 for a point on the ground. The flat projection asks the
    /// frame's buildings for the roof (`BuildingRoofCoverage`).
    var buildingFeatureID: UInt64 = 0
}

struct ScreenPointOutput {
    var position: SIMD2<Float>
    var depth: Float
    var visible: UInt32
    var visibilityAlpha: Float

    init(position: SIMD2<Float>,
         depth: Float,
         visible: UInt32,
         visibilityAlpha: Float? = nil) {
        self.position = position
        self.depth = depth
        self.visible = visible
        self.visibilityAlpha = visibilityAlpha ?? (visible != 0 ? 1.0 : 0.0)
    }
}

struct TilePointToScreenPointSnapshot {
    static let empty = TilePointToScreenPointSnapshot(pointInputs: [],
                                                      tileSlotVisibleTileIndices: [])

    let pointInputs: [TilePointInput]
    let tileSlotVisibleTileIndices: [UInt32]

    var pointsCount: Int {
        pointInputs.count
    }
}

struct TilePointScreenProjectionResult {
    static let empty = TilePointScreenProjectionResult(screenPoints: [],
                                                       horizonVisibility: [])

    var screenPoints: [ScreenPointOutput]
    var horizonVisibility: [Bool]
}
