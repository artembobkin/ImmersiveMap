// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// The trees of a tile: the fills whose style grows them and the roads
/// they keep off are gathered as the layers are read, and the trees are
/// placed once every layer is in (`TreeScatter`), since the roads and the
/// buildings can come after the woods.
/// No tree below the tile zoom the trees draw from
/// (`TileParseOptions.treeMinimumSourceZoom`): a coarser tile carries
/// none, and gathers nothing.
struct TreeFeatureReader {
    private let options: TileParseOptions

    init(options: TileParseOptions) {
        self.options = options
    }

    /// Whether a tile of `tile` stands trees at all.
    func standsTrees(in tile: Tile) -> Bool {
        guard let minimumZoom = options.treeMinimumSourceZoom else { return false }
        return tile.z >= minimumZoom
    }

    /// A fill's polygons, kept for the scatter when the fill grows trees,
    /// and kept for the trees to keep off when it stands none
    /// (`FillStyle.excludesTrees`), on a tile deep enough to draw them.
    func collect(polygons: MultiPolygon,
                 fill: FillStyle,
                 tile: Tile,
                 into result: inout ReadingStageResult) {
        guard standsTrees(in: tile), polygons.isEmpty == false else {
            return
        }
        if let trees = fill.trees {
            result.treeAreas.append(TreeScatter.Area(polygons: polygons, style: trees, isPark: fill.isPark))
        }
        if fill.excludesTrees {
            for polygon in polygons where polygon.exteriorRing.count >= 3 {
                result.treeExcludedFills.append(TreeScatter.Footprint(
                    exterior: Self.renderRing(polygon.exteriorRing),
                    interiors: polygon.interiorRings.map(Self.renderRing)))
            }
        }
    }

    /// A building's footprint, kept for every tree to keep off, the mapped
    /// ones too: none grows through a roof.
    func collect(buildings polygons: MultiPolygon, tile: Tile, into result: inout ReadingStageResult) {
        guard standsTrees(in: tile) else { return }
        for polygon in polygons where polygon.exteriorRing.count >= 3 {
            result.treeBuildings.append(TreeScatter.Footprint(exterior: Self.renderRing(polygon.exteriorRing),
                                                              interiors: polygon.interiorRings.map(Self.renderRing)))
        }
    }

    private static func renderRing(_ ring: [Point]) -> [SIMD2<Float>] {
        ring.map { TileCoordinateSpace.renderPoint(SIMD2<Float>(Float($0.x), Float($0.y))) }
    }

    /// A mapped tree's points (`TreePointStyle`), kept to be planted with
    /// the fills' trees, on a tile deep enough to draw them. A point
    /// outside the tile is its neighbour's.
    func collect(points: MultiPoint,
                 tree: TreePointStyle,
                 tile: Tile,
                 into result: inout ReadingStageResult) {
        guard standsTrees(in: tile) else { return }
        let extent = TileCoordinateSpace.tileExtent
        for point in points {
            let tilePoint = SIMD2<Float>(Float(point.x), Float(point.y))
            guard tilePoint.x >= 0, tilePoint.x < extent, tilePoint.y >= 0, tilePoint.y < extent else { continue }
            result.mappedTrees.append(TreeScatter.MappedTree(tilePoint: tilePoint, style: tree))
        }
    }

    /// A road's lines, kept for the trees to keep off: the roads of the
    /// ground, as wide as the widest stroke the style draws them with,
    /// read as tile units of the lattice's zoom (`TreeScatter.Road`). A
    /// tunnel runs under the trees and a bridge over them.
    func collect(lines: MultiLineString,
                 road: RoadStyle,
                 tile: Tile,
                 into result: inout ReadingStageResult) {
        guard standsTrees(in: tile), road.level == .ground, lines.isEmpty == false else {
            return
        }
        let width = road.orderedPasses.map { Float($0.pass.lineGeometry.lineWidth) }.max() ?? 0
        for line in lines where line.count >= 2 {
            result.treeRoads.append(TreeScatter.Road(
                points: line.map { TileCoordinateSpace.renderPoint(SIMD2<Float>(Float($0.x), Float($0.y))) },
                halfWidth: max(width, 0) / 2))
        }
    }

    /// Places the tile's trees over the gathered fills, off the gathered
    /// roads, buildings and fills no tree stands on, and the mapped trees at
    /// their points off the buildings, the scattered ones off their crowns.
    func finish(tile: Tile,
                into result: inout ReadingStageResult) {
        defer {
            result.treeAreas.removeAll()
            result.treeRoads.removeAll()
            result.treeExcludedFills.removeAll()
            result.treeBuildings.removeAll()
            result.mappedTrees.removeAll()
        }
        if result.treeAreas.isEmpty == false || result.mappedTrees.isEmpty == false {
            result.trees = TreeScatter.scatter(areas: result.treeAreas,
                                               mapped: result.mappedTrees,
                                               tile: tile,
                                               obstacles: TreeScatter.Obstacles(footprints: result.treeExcludedFills,
                                                                                buildings: result.treeBuildings,
                                                                                roads: result.treeRoads),
                                               maximumCount: options.treeMaximumPerTile)
            if tile.z == TreeCoveragePlanner.coarsestZoom + 1,
               options.treeMinimumSourceZoom == TreeCoveragePlanner.coarsestZoom {
                Self.markInfill(&result.trees, limit: options.treeMaximumPerTile)
            }
        }
        if result.keepsQuarters {
            (result.trees, result.treeQuarterStarts) = Self.byQuarter(result.trees)
        }
    }

    /// Marks the trees of a tile of the trees' second zoom that its parent
    /// had not (`TreeInstance.infill`). A full parent shares its limit
    /// among its four children, and how much of it this child had is
    /// taken from the tile alone, with no sibling read and whatever tiles
    /// are loaded: a quarter of it for an even wood, and for a park in
    /// clusters half way to the share of the tile's busiest quarter. The
    /// trees are in priority order still, so the ones the parent had are
    /// the same first ones whichever way the zoom goes. The mapped trees
    /// the parent had not are marked already.
    static func markInfill(_ trees: inout [TreeInstance], limit: Int) {
        let even = limit / TileQuarters.count
        guard trees.count > even else { return }
        var counts = [Int](repeating: 0, count: TileQuarters.count)
        for tree in trees {
            counts[TileQuarters.quarter(ofRenderPoint: tree.position)] += 1
        }
        let clustered = Int(UInt64(limit) * UInt64(counts.max() ?? 0) / UInt64(trees.count))
        let base = max((even + clustered) / 2, 1)
        var had = 0
        for index in trees.indices where trees[index].packed & TreeInstance.infill == 0 {
            if had >= base {
                trees[index].packed |= TreeInstance.infill
            }
            had += 1
        }
    }

    /// `trees` laid out quarter by quarter (`TileQuarters`), each quarter's
    /// in their priority order, and where each quarter starts, the count
    /// last: a quarter is thinned as the whole tile is, by drawing the
    /// first of its trees.
    static func byQuarter(_ trees: [TreeInstance]) -> (trees: [TreeInstance], starts: [UInt32]) {
        var quarters: [[TreeInstance]] = Array(repeating: [], count: TileQuarters.count)
        for tree in trees {
            quarters[TileQuarters.quarter(ofRenderPoint: tree.position)].append(tree)
        }
        var starts: [UInt32] = [0]
        for quarter in quarters {
            starts.append(starts[starts.count - 1] + UInt32(quarter.count))
        }
        return (quarters.flatMap { $0 }, starts)
    }
}
