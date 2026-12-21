// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import simd

struct DrawingExtrudedBytes {
    var vertices: [ExtrudedVertexIn]
    var indices: [UInt32]
    var styles: [TilePolygonStyle]
    /// Where the volumes a model stands in for lie in `indices`, by the
    /// model's id, each model's runs in ascending order.
    var modelRanges: [String: [Range<Int>]] = [:]
    /// Each volume's anchor, the centre of its footprint's bounds in tile
    /// units (render space), by the ordinal its vertices carry
    /// (`ExtrudedVertexIn.buildingOrdinal`): where the relief's height
    /// under the volume is read.
    var buildingAnchors: [SIMD2<Float>] = []
    /// Where each quarter's volumes start in `indices`, and their count
    /// last, five values, for a tile that keeps its buildings by quarters
    /// (`TileQuarters`). Empty for a tile kept whole.
    var quarterIndexStarts: [UInt32] = []
    var visibility = MeshVisibility()
    var bounds = BuildingBounds()
}
