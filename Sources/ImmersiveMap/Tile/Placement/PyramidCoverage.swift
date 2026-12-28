// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import simd

/// Which tiles of a pyramid of its own, the buildings' or the models', a
/// frame shows over the map's ground.
///
/// The pyramid follows the map's rings (`FlatRingRules`): the ground of a
/// target is shown by the pyramid's tiles of the target's own zoom at the
/// finest, so a far ring, coarser on the map, is coarser here too. A tile shows its own zoom's
/// data and no other's: ground in a zoom the pyramid does not have is bare.
/// One thing the pyramid has that the map may not: zooms deeper than the
/// map's tileset. The targets of the frame's finest zoom then stand for the
/// camera's zoom, which the map draws stretched, and the pyramid shows its
/// tiles of that zoom.
///
/// The rings are round the point the camera looks at and bound the detail.
/// Inside them it falls with the distance from the eye (`Distance`): the
/// same ground twice as far takes half the screen, and a tile a zoom coarser
/// shows it as finely.
///
/// The map may place a far ring's coarse tile partly under a nearer ring's
/// finer ones, and its stencil keeps the finer. Buildings and models have no
/// such order, so here each piece of ground is in one tile: a coarse tile
/// with a finer one in it gives its ground to its children.
enum PyramidCoverage {
    /// How the detail falls with the distance from the eye.
    struct Distance {
        /// The eye in the flat render world, whose origin is the point the
        /// camera looks at.
        var eye: SIMD3<Float>
        var flatRenderState: FlatRenderState
        /// How many zooms coarser the ground is shown for each doubling of
        /// its distance, from the camera's zoom at the point looked at. 1
        /// keeps the detail the same size on the screen, 0 leaves the
        /// rings' zooms.
        var zoomDrop: Double
        /// The zoom the distance takes no tile under.
        var coarsest: Int

        /// The zoom wanted at the point of `square` nearest to the eye.
        fileprivate func wantedZoom(of square: VisibleTile, cameraZoom: Double) -> Double {
            let place = ImmersiveMapProjection.flatTileOriginAndSize(x: square.x, y: square.y, z: square.z,
                                                                     worldWrap: square.worldWrap,
                                                                     flatRenderPan: flatRenderState.pan,
                                                                     renderMapSize: flatRenderState.renderMapSize)
            let origin = SIMD3<Double>(place)
            let eye = SIMD3<Double>(eye)
            let nearest = SIMD3(min(max(eye.x, origin.x), origin.x + origin.z),
                                min(max(eye.y, origin.y), origin.y + origin.z), 0)
            // Half the logarithm of the squares is the logarithm of the distances.
            return cameraZoom - zoomDrop * 0.5 * log2(simd_length_squared(eye - nearest) / simd_length_squared(eye))
        }
    }

    /// How far past the change a tile's children stay, in zooms, when they
    /// were there the last frame: a camera that trembles at the distance of
    /// a change does not swap them back and forth.
    private static let keepMargin = 0.05

    /// Whether `square` lies so far that its distance wants a tile `zooms`
    /// coarser than the coarsest the pyramid has: detail that far is finer
    /// than the screen shows it. `wasShown` keeps a square that was there
    /// the last frame a little longer, so a camera that trembles at the
    /// distance does not flick it on and off.
    static func isPastCoarsest(_ square: VisibleTile,
                               by zooms: Double,
                               cameraZoom: Double,
                               distance: Distance,
                               wasShown: Bool) -> Bool {
        guard distance.zoomDrop > 0, distance.eye != .zero else { return false }
        let margin = wasShown ? keepMargin : 0
        return distance.wantedZoom(of: square, cameraZoom: cameraZoom) < Double(distance.coarsest) - zooms - margin
    }

    /// The tiles over the frame's targets, in the targets' order, each once
    /// and no two on the same ground. `baseZoom` is the zoom of the frame's
    /// finest targets (`VisibleContentState.tileZoomLevel`), `last` what
    /// this gave for the last frame, empty for the first.
    static func squares(targets: [VisibleTile],
                        baseZoom: Int,
                        cameraZoom: Double,
                        zooms: ClosedRange<Int>,
                        distance: Distance,
                        last: [VisibleTile]) -> [VisibleTile] {
        let deepest = min(Int(max(cameraZoom, 0)), zooms.upperBound)
        let own = disjoint(targets.flatMap { target -> [VisibleTile] in
            guard target.z >= zooms.lowerBound else { return [] }
            if target.z == baseZoom, target.z < deepest {
                return descendants(of: target, atZoom: deepest)
            }
            let zoom = min(target.z, zooms.upperBound)
            return target.tile.findParentTile(atZoom: zoom).map { [VisibleTile(tile: $0, worldWrap: target.worldWrap)] } ?? []
        })
        return coarsened(own, cameraZoom: cameraZoom, coarsest: max(distance.coarsest, zooms.lowerBound),
                         distance: distance, last: last)
    }

    /// `squares` with each given to the coarsest tile over it that is as
    /// fine as its distance wants. The nearest point of a tile is no farther
    /// than that of any tile in it, so the squares under a tile taken all
    /// take it, and no two share ground after it if none did before.
    private static func coarsened(_ squares: [VisibleTile],
                                  cameraZoom: Double,
                                  coarsest: Int,
                                  distance: Distance,
                                  last: [VisibleTile]) -> [VisibleTile] {
        guard distance.zoomDrop > 0, distance.eye != .zero else { return squares }
        let split = holders(of: last)
        var seen = Set<VisibleTile>()
        return squares.map { square in
            for zoom in coarsest..<max(square.z, coarsest) {
                guard let parent = square.tile.findParentTile(atZoom: zoom) else { continue }
                let tile = VisibleTile(tile: parent, worldWrap: square.worldWrap)
                let margin = split.contains(tile) ? keepMargin : 0
                if distance.wantedZoom(of: tile, cameraZoom: cameraZoom) < Double(zoom + 1) - margin {
                    return tile
                }
            }
            return square
        }.filter { seen.insert($0).inserted }
    }

    /// The tiles a frame wants of a pyramid whose objects reach over their
    /// tiles' edges, a model and its shadow: the ones over the ground in
    /// view, in the coverage's own order (finest first, which is nearest
    /// first), and after them the ones next to those. `last` are the tiles
    /// the last frame wanted, and `zooms` the zooms the pyramid has tiles
    /// at.
    static func wantedTiles(visibleContent: VisibleContentState,
                            cameraZoom: Double,
                            distance: Distance,
                            last: [VisibleTile],
                            zooms: ClosedRange<Int>) -> [VisibleTile] {
        let squares = squares(targets: visibleContent.visibleTiles,
                              baseZoom: visibleContent.tileZoomLevel,
                              cameraZoom: cameraZoom,
                              zooms: zooms,
                              distance: distance,
                              last: last)
        return squares + neighbours(of: squares, visibleContent: visibleContent, zooms: zooms)
    }

    /// The tiles next to `squares`, the frame's own (`neighbours(of:baseZoom:center:reach:)`).
    /// They end with the last ring that has tiles of the pyramid.
    static func neighbours(of squares: [VisibleTile],
                           visibleContent: VisibleContentState,
                           zooms: ClosedRange<Int>) -> [VisibleTile] {
        let center = visibleContent.center
        return neighbours(of: squares,
                          baseZoom: visibleContent.tileZoomLevel,
                          center: (Int(center.tileX), Int(center.tileY)),
                          reach: visibleContent.flatRingBands.last { $0.zoom >= zooms.lowerBound }?.distance)
    }

    /// The squares that a tile standing next to `squares` lies in, for what
    /// reaches over its tile's edge into the view: one ring round each, of
    /// its zoom, off the ground the squares have. They stay inside the rings
    /// the pyramid shows tiles in (`reach` tiles of `baseZoom` round
    /// `center`, nil for no bound), so nothing stands past them.
    static func neighbours(of squares: [VisibleTile],
                           baseZoom: Int,
                           center: (x: Int, y: Int),
                           reach: Int?) -> [VisibleTile] {
        let taken = Set(squares)
        func isOnTakenGround(_ square: VisibleTile) -> Bool {
            (0...square.z).contains { zoom in
                square.tile.findParentTile(atZoom: zoom).map {
                    taken.contains(VisibleTile(tile: $0, worldWrap: square.worldWrap))
                } ?? false
            }
        }
        var ring: [VisibleTile] = []
        var seen = taken
        for square in squares {
            for dy in -1...1 {
                for dx in -1...1 where dx != 0 || dy != 0 {
                    guard let neighbour = offset(square, dx: dx, dy: dy),
                          seen.insert(neighbour).inserted,
                          reach.map({ isWithin($0, of: center, baseZoom: baseZoom, square: neighbour) }) ?? true,
                          isOnTakenGround(neighbour) == false else {
                        continue
                    }
                    ring.append(neighbour)
                }
            }
        }
        // A coarse neighbour may hold finer squares: its other children are
        // the neighbours there.
        return disjoint(squares + ring).filter { taken.contains($0) == false }
    }

    /// The squares with every one that holds another given to its children,
    /// down to where no two share ground, each once, in their order.
    static func disjoint(_ squares: [VisibleTile]) -> [VisibleTile] {
        let holders = holders(of: squares)
        var seen = Set<VisibleTile>()
        var result: [VisibleTile] = []
        func add(_ square: VisibleTile) {
            guard holders.contains(square) else {
                if seen.insert(square).inserted {
                    result.append(square)
                }
                return
            }
            children(of: square).forEach(add)
        }
        squares.forEach(add)
        return result
    }

    /// Every tile that holds one of `squares` and is not it.
    private static func holders(of squares: [VisibleTile]) -> Set<VisibleTile> {
        var holders = Set<VisibleTile>()
        for square in Set(squares) {
            var zoom = square.z - 1
            while zoom >= 0, let parent = square.tile.findParentTile(atZoom: zoom),
                  holders.insert(VisibleTile(tile: parent, worldWrap: square.worldWrap)).inserted {
                zoom -= 1
            }
        }
        return holders
    }

    private static func children(of square: VisibleTile) -> [VisibleTile] {
        (0..<TileQuarters.count).map {
            VisibleTile(tile: TileQuarters.child(of: square.tile, quarter: $0), worldWrap: square.worldWrap)
        }
    }

    private static func descendants(of square: VisibleTile, atZoom zoom: Int) -> [VisibleTile] {
        square.z >= zoom ? [square] : children(of: square).flatMap { descendants(of: $0, atZoom: zoom) }
    }

    /// The square `dx` columns and `dy` rows away, nil past the world's top
    /// and bottom. The world wraps in x: past its edge the neighbour is the
    /// first column of the next copy.
    private static func offset(_ square: VisibleTile, dx: Int, dy: Int) -> VisibleTile? {
        let side = 1 << square.z
        let y = square.y + dy
        guard (0..<side).contains(y) else { return nil }
        let x = square.x + dx
        let copies = x < 0 ? -1 : x >= side ? 1 : 0
        guard let worldWrap = Int8(exactly: Int(square.worldWrap) + copies) else { return nil }
        return VisibleTile(x: x - copies * side, y: y, z: square.z, worldWrap: worldWrap)
    }

    /// Whether a square has ground within `reach` tiles of `baseZoom` of the
    /// tile `center`, which is in the world's own copy.
    private static func isWithin(_ reach: Int, of center: (x: Int, y: Int), baseZoom: Int, square: VisibleTile) -> Bool {
        func touches(_ value: Int, _ center: Int) -> Bool {
            let shift = baseZoom - square.z
            let first = shift >= 0 ? value << shift : value >> -shift
            let last = shift >= 0 ? ((value + 1) << shift) - 1 : first
            return first <= center + reach && last >= center - reach
        }
        return touches(square.x + Int(square.worldWrap) * (1 << square.z), center.x) && touches(square.y, center.y)
    }
}
