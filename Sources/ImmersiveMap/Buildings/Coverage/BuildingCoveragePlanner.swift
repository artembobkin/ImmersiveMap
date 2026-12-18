// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

/// The flat map's building coverage: which building tiles a frame wants and
/// which it draws.
///
/// The buildings follow the view, not the ground that happens to be loaded:
/// a building tile is wanted under every target of the frame of zoom 14 and
/// finer, in the target's own zoom up to the deepest the building tiles have
/// (`wanted(targets:onFlatMap:)`). So the map's tiles and the buildings
/// arrive each in its own time.
///
/// Where a wanted tile is not in yet, what stood on its ground stays: the
/// coarser tile over it, in the quarters whose own tile is not there, or the
/// finer ones under it. Nothing is loaded for a stand-in. A building tile is
/// cut at its edges, and a coarse one at its quarters' edges, as its
/// children are, so each building draws once and tiles of two zooms meet
/// without a seam.
enum BuildingCoveragePlanner {
    /// What the store says of a tile.
    enum TileState {
        case ready(BuildingTile)
        /// The source has no buildings there: nothing stands in for it.
        case empty
        /// Not in: on its way, or failed and waiting for its retry.
        case absent
    }

    /// The coarsest tile zoom whose buildings rise for a camera that raises
    /// them from `minimumZoom` on (`ExtrusionSettings.buildingsMinimumZoom`):
    /// the zoom of the tiles that camera looks at. The far ground of a
    /// tilted view is in coarser tiles, and its buildings lie flat.
    static func coarsestRaisedZoom(minimumZoom: Double) -> Int {
        guard minimumZoom.isFinite else { return BuildingTile.deepestZoom }
        return min(max(Int(minimumZoom.rounded(.down)), BuildingTile.coarsestZoom), BuildingTile.deepestZoom)
    }

    /// The building tiles under the frame's targets, in the targets' order,
    /// each once. None off the flat map.
    static func wanted(targets: [VisibleTile], onFlatMap: Bool) -> [VisibleTile] {
        guard onFlatMap else { return [] }
        var seen = Set<VisibleTile>()
        return targets.compactMap { target in
            guard target.z >= BuildingTile.coarsestZoom,
                  let tile = target.tile.findParentTile(atZoom: min(target.z, BuildingTile.deepestZoom)) else {
                return nil
            }
            let square = VisibleTile(tile: tile, worldWrap: target.worldWrap)
            return seen.insert(square).inserted ? square : nil
        }
    }

    /// The frame's draws. `state` is the store's answer for a wanted tile,
    /// and `held` a tile the frame did not ask for, if it is on the GPU.
    static func placements(wanted: [VisibleTile],
                           state: (Tile) -> TileState,
                           held: (Tile) -> BuildingTile?) -> [BuildingPlacement] {
        var order: [VisibleTile] = []
        var placements: [VisibleTile: BuildingPlacement] = [:]
        func draw(_ tile: BuildingTile, in square: VisibleTile, quarters: UInt8) {
            if placements[square] == nil {
                order.append(square)
                placements[square] = BuildingPlacement(buildingTile: tile, placeIn: square, quarters: 0)
            }
            placements[square]?.quarters |= quarters
        }
        for square in wanted {
            switch state(square.tile) {
            case .ready(let tile):
                draw(tile, in: square, quarters: TileQuarters.all)
            case .empty:
                continue
            case .absent:
                if square.z > BuildingTile.coarsestZoom,
                   let parent = square.tile.findParentTile(atZoom: square.z - 1) {
                    guard let tile = held(parent) else { continue }
                    let quarter = (square.y & 1) * 2 + (square.x & 1)
                    draw(tile, in: VisibleTile(tile: parent, worldWrap: square.worldWrap), quarters: 1 << quarter)
                } else {
                    for quarter in 0..<TileQuarters.count {
                        let child = TileQuarters.child(of: square.tile, quarter: quarter)
                        guard let tile = held(child) else { continue }
                        draw(tile, in: VisibleTile(tile: child, worldWrap: square.worldWrap), quarters: TileQuarters.all)
                    }
                }
            }
        }
        return order.compactMap { placements[$0] }
    }
}
