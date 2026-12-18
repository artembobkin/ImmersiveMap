// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

/// The flat map's tree coverage: which map tiles draw their trees this
/// frame.
///
/// The trees follow the ground. Every tile the ground shows this frame
/// (`TilePlacementPlanner`), in its own slot or standing in, whose zoom is
/// the trees' zoom or finer (`minimumSourceZoom(settings:)`), draws its
/// trees in its own square. Where two of them overlap (a tile standing in
/// for its loading children over ground some of them already show, a far
/// ring's coarse tile reaching under a nearer ring's finer tiles) the finer
/// one draws: a tile coarser than the tileset's deepest zoom keeps its trees
/// by quarters (`TileQuarters`), and draws only the quarters whose child is
/// not there (`PlaceTile.quarters`). So no tree draws twice, and no ground
/// the coarse tile covers is left without them. A tile kept whole that a
/// finer tile lies under draws whole and the finer one waits, as does a tile
/// under a coarser one's drawn quarter. The planner never demands a tile.
///
/// The camera zoom the trees draw from is the settings'
/// (`TreeSettings.minimumZoom`), read per frame.
enum TreeCoveragePlanner {
    /// The coarsest tile zoom that may carry trees, one finer than the
    /// buildings' (`BuildingTile.coarsestZoom`): the lattice is laid for it
    /// (`TreeScatter.latitudeZoom`), and a tile coarser than this would
    /// parse thousands of trees no camera is near enough to see.
    static let coarsestZoom = 14

    /// The coarsest tile zoom that carries trees: the zoom of the tiles a
    /// camera at `ExtrusionSettings.buildingsMinimumZoom` targets, within
    /// the tileset's zooms and never coarser than `coarsestZoom`. A tile
    /// without trees standing in for tiles with them would open a hole in a
    /// wood with every move of the camera. The lattice is fixed in the world
    /// (`TreeScatter`), so a tile and its children stand the same trees. The
    /// parser places no tree in a coarser tile (`TileParseOptions`). Nil
    /// with the trees off.
    static func minimumSourceZoom(settings: ImmersiveMapSettings) -> Int? {
        guard settings.scene.trees.isEnabled else { return nil }
        let minimumZoom = settings.scene.extrusion.buildingsMinimumZoom
        let wanted = minimumZoom.isFinite ? Int(max(minimumZoom, 0).rounded(.down)) : Int.max
        return max(coarsestZoom, min(wanted, settings.tiles.coverage.resolvedMaximumZoomLevel))
    }

    /// `groundPlacements` are the frame's ground placements
    /// (`TilePlacementPlanner`). `onFlatMap` is false on the globe, where
    /// no tree stands. `minimumZoom` is the coarsest tile zoom that carries
    /// trees (`minimumSourceZoom(settings:)`), nil with the trees off.
    static func plan(groundPlacements: [PlaceTile],
                     onFlatMap: Bool,
                     minimumZoom: Int?) -> PlaceTilesContext {
        guard onFlatMap, let floorZoom = minimumZoom else { return .empty }
        // The tiles the ground shows, by the world copy they show in.
        var sources: [VisibleTile: MetalTile] = [:]
        for placement in groundPlacements where placement.metalTile.tile.z >= floorZoom {
            sources[VisibleTile(tile: placement.metalTile.tile, worldWrap: placement.placeIn.worldWrap)] = placement.metalTile
        }
        // From the coarsest down, so a tile knows what its ancestors draw:
        // the ground a tile drawn whole takes, and the squares of the
        // quarters drawn.
        var takenWhole: Set<VisibleTile> = []
        var takenQuarters: Set<VisibleTile> = []
        var result: [PlaceTile] = []
        let ordered = sources.sorted { $0.key.z < $1.key.z }
        for (square, metalTile) in ordered {
            var isTaken = false
            var zoom = square.z - 1
            while zoom >= floorZoom, isTaken == false {
                if let ancestor = square.tile.findParentTile(atZoom: zoom) {
                    let ground = VisibleTile(tile: ancestor, worldWrap: square.worldWrap)
                    isTaken = takenWhole.contains(ground) || takenQuarters.contains(ground)
                }
                zoom -= 1
            }
            guard isTaken == false else { continue }
            var quarters = TileQuarters.all
            if metalTile.tileBuffers.treeQuarterStarts.isEmpty {
                takenWhole.insert(square)
            } else {
                // A quarter whose child the ground shows is the child's.
                for quarter in 0..<TileQuarters.count {
                    let child = VisibleTile(tile: TileQuarters.child(of: square.tile, quarter: quarter),
                                            worldWrap: square.worldWrap)
                    if sources[child] != nil {
                        quarters &= ~(1 << quarter)
                    } else {
                        takenQuarters.insert(child)
                    }
                }
                guard quarters != 0 else { continue }
            }
            result.append(PlaceTile(metalTile: metalTile,
                                    placeIn: square,
                                    quarters: quarters))
        }
        result.sort { lhs, rhs in
            if lhs.placeIn.worldWrap != rhs.placeIn.worldWrap {
                return lhs.placeIn.worldWrap < rhs.placeIn.worldWrap
            }
            if lhs.placeIn.z != rhs.placeIn.z {
                return lhs.placeIn.z < rhs.placeIn.z
            }
            if lhs.placeIn.x != rhs.placeIn.x {
                return lhs.placeIn.x < rhs.placeIn.x
            }
            return lhs.placeIn.y < rhs.placeIn.y
        }
        return PlaceTilesContext(tilePlacements: result)
    }
}
