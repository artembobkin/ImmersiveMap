// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// One building's extruded geometry before unification: walls and roof in
/// render space with a per-surface id.
struct ParsedExtrudedVertex {
    let position: SIMD3<Float>
    let normal: SIMD3<Float>
    let surfaceID: UInt32
}

struct ParsedExtrudedMesh {
    var vertices: [ParsedExtrudedVertex]
    var indices: [UInt32]
    /// The model that stands in for the building the volume is, nil for a
    /// building with none.
    var modelID: String? = nil
    /// The quarter of its tile the volume stands in (`TileQuarters`), nil
    /// for a tile kept whole.
    var quarter: Int? = nil
    /// Which of its style's tones the volume takes, 0 for the style's own
    /// colour (`TilePolygonStyle.buildingToneCount`).
    var tone: UInt8 = 0
}
