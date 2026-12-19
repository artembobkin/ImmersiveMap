// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Metal

/// One tile's base labels to draw: its parse-time vertex runs and where its
/// labels start in the packed working set, which the shaders add to each
/// vertex's tile-local label index.
struct BaseLabelDrawBatch {
    let labelsByStyleRuns: [LabelsByStyleRun]
    let poiIconRuns: [PoiIconRunBuffer]
    let routeShieldRuns: [RouteShieldRunBuffer]
    let globalLabelStart: Int
    let labelInstanceCount: Int
}

/// One tile's road labels to draw: the frame's glyph placements and the
/// instances' fade alphas beside the tile's static glyph data and vertices.
struct DrawRoadLabels {
    let placementBuffer: MTLBuffer
    let glyphInputBuffer: MTLBuffer
    let runtimeMetaBuffer: MTLBuffer
    let localGlyphVertices: TileBufferView
    /// The runs of `localGlyphVertices` that share a look, in its order.
    let styleRuns: [RoadLabelStyleRun]

    var localGlyphVertexCount: Int {
        localGlyphVertices.count
    }
}
