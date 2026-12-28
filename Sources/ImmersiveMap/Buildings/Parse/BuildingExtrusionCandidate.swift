// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// A building footprint that will be extruded once the whole tile has been
/// read: the resolver needs every candidate of a building (and of the
/// buildings around it) before it can tell an outline from a part.
struct BuildingExtrusionCandidate {
    let styleKey: UInt8
    let buildingId: UInt64
    /// A `building:part` rather than a building outline. The resolver
    /// drops an outline that ground-standing parts already cover.
    let isPart: Bool
    let footprintSignature: BuildingFootprintSignature
    // All rings are RENDER space (y up): the extrusion path works in
    // the same space as the lid tessellation it merges with, and enters
    // it exactly once, at candidate construction in the building reader.
    var clippedExterior: [SIMD2<Float>]
    var clippedInteriors: [[SIMD2<Float>]]
    /// The flat lid's triangulation of the clipped footprint.
    let roof: ParsedPolygon
    let baseHeight: Float
    var topHeight: Float
    /// The radius its edges are rounded by, in tile units at the tile's
    /// zoom (`ExtrusionStyle.edgeRadius`), zero for a sharp box.
    var edgeRadius: Float = 0
    /// How much of the rounding it is built with
    /// (`BuildingExtrusionMeshBuilder.EdgeDetail`).
    var edgeDetail = BuildingExtrusionMeshBuilder.EdgeDetail.corners
    /// The quarter of its tile the footprint was cut to (`TileQuarters`),
    /// nil for a tile kept whole.
    var quarter: Int? = nil
    /// The model that stands in for the building, nil for none.
    var modelID: String? = nil
    /// Which of its style's tones the building takes, whatever the order of
    /// the tile's geometry, 0 for the style's own colour.
    var tone: UInt8 = 0
    /// The edges of its rings that stand no wall: another volume's wall
    /// stands in the same place over the wall's whole height
    /// (`BuildingExtrusionResolver.markCoveredWalls`). Each is two
    /// neighbours of a ring.
    var coveredEdges: [BuildingWallEdge] = []
}

/// An edge of a footprint's ring, by its two ends in either order.
struct BuildingWallEdge {
    let a: SIMD2<Float>
    let b: SIMD2<Float>

    func joins(_ first: SIMD2<Float>, _ second: SIMD2<Float>) -> Bool {
        (a == first && b == second) || (a == second && b == first)
    }
}

/// A building's vertical extent in tile units at the tile's zoom, the
/// radius its edges are rounded by in the same units, zero where the tile's
/// zoom has no rounding, and how much of the rounding is built.
struct BuildingExtrusionHeights {
    let base: Float
    let top: Float
    var edgeRadius: Float = 0
    var edgeDetail = BuildingExtrusionMeshBuilder.EdgeDetail.corners
}
