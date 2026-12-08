// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// The `Tile` folder: tile identity, loading, parsing, styling, visibility and
/// placement, the CPU pipeline from a tile request to the prepared content the
/// renderer consumes. No Metal, render passes or GPU resources, no views,
/// gestures or display link, no schema-specific label policy (that is
/// `VectorTileAdaptation`), no runtime label state (`Labels`), and no keys,
/// tokens or private endpoints. Every geometry here follows the y-axis
/// contract stated once in `TileCoordinateSpace`.
///
/// Content identity of a vector tile.
package struct Tile: Hashable {
    package let x: Int
    package let y: Int
    package let z: Int

    // Check whether the current tile covers another tile.
    package func covers(_ other: Tile) -> Bool {
        // A tile covers another if it has a lower zoom level
        // and contains the other tile's coordinates.
        if z >= other.z {
            return false
        }

        let scale = 1 << (other.z - z)
        let minX = x * scale
        let maxX = (x + 1) * scale - 1
        let minY = y * scale
        let maxY = (y + 1) * scale - 1

        return other.x >= minX && other.x <= maxX &&
               other.y >= minY && other.y <= maxY
    }

    /// The tile of `zoom` that holds a point of the world (normalized
    /// world mercator), the x wrapped around the antimeridian and the y
    /// clamped to the map.
    package static func containing(normalizedWorld point: SIMD2<Double>, zoom: Int) -> Tile {
        let zoom = max(0, zoom)
        let tilesCount = Double(1 << zoom)
        let x = ImmersiveMapProjection.wrapNormalizedWorldX(point.x)
        let y = ImmersiveMapProjection.clampNormalizedWorldY(point.y)
        return Tile(x: min(Int(x * tilesCount), Int(tilesCount) - 1),
                    y: min(Int(y * tilesCount), Int(tilesCount) - 1),
                    z: zoom)
    }

    package func findParentTile(atZoom targetZoom: Int) -> Tile? {
        guard z >= targetZoom, targetZoom >= 0 else {
            return nil
        }

        let zoomDifference = z - targetZoom
        let parentX = x >> zoomDifference
        let parentY = y >> zoomDifference

        return Tile(x: parentX, y: parentY, z: targetZoom)
    }

    /// The tile's URL by a template with `{z}`, `{x}` and `{y}` in it, nil
    /// for one that makes no URL.
    func url(template: String) -> URL? {
        URL(string: template
            .replacingOccurrences(of: "{z}", with: String(z))
            .replacingOccurrences(of: "{x}", with: String(x))
            .replacingOccurrences(of: "{y}", with: String(y)))
    }

    /// Whether the two tiles share ground: one of them holds the other.
    package func sharesGround(with other: Tile) -> Bool {
        let (coarse, fine) = z <= other.z ? (self, other) : (other, self)
        return fine.findParentTile(atZoom: coarse.z) == coarse
    }
}
