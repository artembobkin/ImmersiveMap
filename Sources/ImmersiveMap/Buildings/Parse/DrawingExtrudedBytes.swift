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
    /// Where each cell's volumes start in `indices`, and their count
    /// last, for a tile that keeps its buildings by cells
    /// (`BuildingTileCells`). Empty for a tile kept whole.
    var cellIndexStarts: [UInt32] = []
}
