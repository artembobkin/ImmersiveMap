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
    let clippedExterior: [SIMD2<Float>]
    let clippedInteriors: [[SIMD2<Float>]]
    /// The flat lid's triangulation of the clipped footprint.
    let roof: ParsedPolygon
    let baseHeight: Float
    let topHeight: Float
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
