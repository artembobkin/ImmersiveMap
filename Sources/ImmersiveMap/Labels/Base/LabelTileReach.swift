// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import simd

/// Which tiles of the flat map can show a label at all: a label deeper than
/// the labels' reach (`LabelDistanceRule.scale`) is hidden, so a tile that
/// lies past it whole has nothing to offer, and a tilted camera brings
/// several such tiles into view at once. They are left out of the working
/// set before it is packed.
///
/// A tile is measured by its nearest possible label: the box of its labels'
/// points, from the lowest ground to the highest roof. A point up on a roof
/// is nearer to a tilted camera than the ground under it, so the ground
/// alone would leave out a tower whose name is in reach.
struct LabelTileReach {
    /// A tile joins the set a little before its nearest point is in reach
    /// and leaves it a little after, so a camera resting on the limit does
    /// not repack the set every frame.
    static let joiningShare: Float = 1.05
    static let leavingShare: Float = 1.15

    let cameraMatrix: simd_float4x4
    /// The clip-space w past which a label is hidden.
    let maximumDepth: Float

    /// The least clip-space w in a box of the flat render world. The depth
    /// is linear in the position, so each axis gives its nearer end.
    func nearestDepth(lower: SIMD3<Float>, upper: SIMD3<Float>) -> Float {
        let slope = SIMD3<Float>(cameraMatrix.columns.0.w, cameraMatrix.columns.1.w, cameraMatrix.columns.2.w)
        return simd_min(slope * lower, slope * upper).sum() + cameraMatrix.columns.3.w
    }

    /// The least depth of a tile's labels. `uvBounds` holds their points in
    /// the tile's uv (lowest u and v, highest u and v, v from the north
    /// edge), `heights` the world heights they can draw at.
    func nearestDepth(origin: FlatTileOriginData,
                      uvBounds: SIMD4<Float>,
                      heights: ClosedRange<Float>) -> Float {
        let corner = origin.panRelativeOrigin
        return nearestDepth(lower: SIMD3<Float>(corner.x + uvBounds.x * origin.size,
                                                corner.y + (1 - uvBounds.w) * origin.size,
                                                heights.lowerBound),
                            upper: SIMD3<Float>(corner.x + uvBounds.z * origin.size,
                                                corner.y + (1 - uvBounds.y) * origin.size,
                                                heights.upperBound))
    }

    /// Whether the set takes a tile. One already in it that still shows a
    /// label stays until the label has faded out, or it would vanish at once.
    func keeps(nearestDepth: Float, isInSet: Bool, hasLitLabels: @autoclosure () -> Bool) -> Bool {
        if nearestDepth <= maximumDepth * (isInSet ? Self.leavingShare : Self.joiningShare) {
            return true
        }
        return isInSet && hasLitLabels()
    }
}
