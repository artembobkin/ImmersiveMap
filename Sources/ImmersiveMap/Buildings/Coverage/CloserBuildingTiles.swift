// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import simd

/// Which tiles of the closer buildings (`BuildingTile.closerZoom`) a frame
/// takes: the ones the view falls on, each by itself, and the ones just
/// outside it, loaded ahead so that they are in before the view reaches
/// them. A tile then changes for its closer one off the screen, not under
/// the point the camera looks at.
///
/// A tilted view reaches far, where the closer buildings look as the map
/// tile's own, so it takes the nearest to the eye (`limitInView`). What the
/// frame before took is favoured, so a camera that rests on an edge does not
/// swap a tile back and forth.
///
/// All distances are in tiles of that zoom.
struct CloserBuildingTiles {
    /// The most tiles a view takes.
    static let limitInView = 8
    /// The most tiles outside it loaded ahead, the nearest to it.
    static let limitAhead = 6
    /// How far outside the view a tile is asked for, and how far one that is
    /// taken already stays.
    static let reach = 0.5
    static let keptReach = 1.0
    /// How much nearer to the eye a tile not taken yet has to be to take the
    /// place of one that is.
    static let favour = 0.5
    /// How far below their zoom the camera already has them loaded, and
    /// keeps them drawn once they are.
    static let zoomAhead = 0.25
    /// The tiles looked at to each side of the view's point nearest to the
    /// eye.
    private static let span = 4

    /// The tiles taken, the ones in view first, nearest first.
    private(set) var taken: [Tile] = []
    /// Whether the camera is close enough for them to be drawn.
    private(set) var areShown = false

    /// The camera's next frame. `footprint` is the ground in view, a convex
    /// polygon in normalized Mercator, and `eye` the ground under the
    /// camera. `baseZoom` is the zoom of the map's finest tiles in the
    /// frame: over coarser ones than the last before theirs nothing is
    /// taken.
    mutating func update(footprint: [SIMD2<Double>], eye: SIMD2<Double>, cameraZoom: Double, baseZoom: Int) {
        let zoom = Double(BuildingTile.closerZoom)
        guard footprint.count >= 3, baseZoom == BuildingTile.closerZoom - 1, cameraZoom >= zoom - Self.zoomAhead else {
            self = CloserBuildingTiles()
            return
        }
        areShown = areShown || cameraZoom >= zoom

        let side = 1 << BuildingTile.closerZoom
        let polygon = footprint.map { $0 * Double(side) }
        let eye = eye * Double(side)
        let nearest = Self.nearestPoint(of: polygon, to: eye)
        let kept = Set(taken)
        var inView: [Candidate] = []
        var ahead: [Candidate] = []
        let column = Int(nearest.x.rounded(.down)), row = Int(nearest.y.rounded(.down))
        for y in max(0, row - Self.span)...max(0, min(side - 1, row + Self.span)) {
            for x in (column - Self.span)...(column + Self.span) {
                let corner = SIMD2(Double(x), Double(y))
                // The world wraps in x: a square past its edge is the tile
                // of the next copy.
                let tile = Tile(x: ((x % side) + side) % side, y: y, z: BuildingTile.closerZoom)
                let isKept = kept.contains(tile)
                let gap = Self.gap(between: corner, and: polygon)
                if gap <= 0 {
                    let distance = simd_distance(eye, simd_clamp(eye, corner, corner + 1))
                    inView.append(Candidate(tile: tile, rank: distance - (isKept ? Self.favour : 0)))
                } else if gap <= (isKept ? Self.keptReach : Self.reach) {
                    ahead.append(Candidate(tile: tile, rank: gap))
                }
            }
        }
        taken = Self.first(Self.limitInView, of: inView) + Self.first(Self.limitAhead, of: ahead)
    }

    private struct Candidate {
        let tile: Tile
        let rank: Double
    }

    /// The candidates of the lowest rank, ties by address, so equal ones
    /// come in one order in every frame.
    private static func first(_ count: Int, of candidates: [Candidate]) -> [Tile] {
        candidates.sorted { ($0.rank, $0.tile.y, $0.tile.x) < ($1.rank, $1.tile.y, $1.tile.x) }.prefix(count).map(\.tile)
    }

    /// How far a unit square is from a convex polygon, 0 or less where they
    /// meet: the widest gap along the square's axes and the normals of the
    /// polygon's edges.
    static func gap(between corner: SIMD2<Double>, and polygon: [SIMD2<Double>]) -> Double {
        var widest = -Double.infinity
        func measure(_ axis: SIMD2<Double>) {
            var low = Double.infinity, high = -Double.infinity
            for vertex in polygon {
                let place = simd_dot(vertex, axis)
                low = min(low, place)
                high = max(high, place)
            }
            let start = simd_dot(corner, axis) + min(axis.x, 0) + min(axis.y, 0)
            let end = simd_dot(corner, axis) + max(axis.x, 0) + max(axis.y, 0)
            widest = max(widest, low - end, start - high)
        }
        measure(SIMD2(1, 0))
        measure(SIMD2(0, 1))
        for index in polygon.indices {
            let edge = polygon[(index + 1) % polygon.count] - polygon[index]
            let length = simd_length(edge)
            guard length > 1e-9 else { continue }
            measure(SIMD2(edge.y, -edge.x) / length)
        }
        return widest
    }

    /// The point of a convex polygon nearest to `point`: itself inside it.
    static func nearestPoint(of polygon: [SIMD2<Double>], to point: SIMD2<Double>) -> SIMD2<Double> {
        var nearest = point
        var distance = Double.infinity
        var isLeft = false, isRight = false
        for index in polygon.indices {
            let start = polygon[index]
            let edge = polygon[(index + 1) % polygon.count] - start
            let offset = point - start
            let turn = edge.x * offset.y - edge.y * offset.x
            isLeft = isLeft || turn > 0
            isRight = isRight || turn < 0
            let length = simd_length_squared(edge)
            let onEdge = start + edge * (length > 0 ? min(max(simd_dot(offset, edge) / length, 0), 1) : 0)
            if simd_distance_squared(onEdge, point) < distance {
                distance = simd_distance_squared(onEdge, point)
                nearest = onEdge
            }
        }
        return isLeft && isRight ? nearest : point
    }
}
