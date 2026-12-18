// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import simd

/// The roofs of one building tile, in the tile's own units: what a label
/// naming a building rises to, and what ground the buildings stand on. They
/// say the same whether a building is drawn or a model stands in for it.
struct BuildingRoofs {
    static let none = BuildingRoofs(tops: [:], outlineIDs: [], lookup: BuildingRoofLookup(candidates: []))

    /// Every building's own top by its id, before the resolver clamps or
    /// drops volumes.
    let tops: [UInt64: Float]
    /// The ids of the building outlines the tile carries, raised or not: a
    /// label can name an outline whose volume is its parts.
    let outlineIDs: Set<UInt64>
    /// The volumes the tile draws, by the ground they stand on.
    let lookup: BuildingRoofLookup

    /// The roof a label naming the element `featureID` stands on, zero for
    /// the ground: of a volume the tile has, its own top, whatever stands
    /// over or around it, and of an outline raised only by its parts, the
    /// roof of the parts over the anchor. In a courtyard there is none. A
    /// label of something inside a building names no building and stays on
    /// the ground. `tilePoint` is the anchor in tile space (y south).
    func roof(ofLabelNaming featureID: UInt64, atTilePoint tilePoint: SIMD2<Float>) -> Float {
        if let ownTop = tops[featureID], ownTop > 0 {
            return ownTop
        }
        return outlineIDs.contains(featureID) ? lookup.roofHeight(atTilePoint: tilePoint) : 0
    }

    /// Whether a building stands over a point in tile space.
    func cover(tilePoint: SIMD2<Float>) -> Bool {
        lookup.roofHeight(atTilePoint: tilePoint) > 0
    }
}
