// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

/// The flat map's building coverage: which building tiles a frame wants and
/// which it draws.
///
/// The buildings follow the view, not the ground that happens to be loaded:
/// a building tile is wanted under every target of the frame of zoom 13 and
/// finer, in the target's own zoom up to the deepest the building tiles have
/// (`wanted(targets:onFlatMap:)`). So the map's tiles and the buildings
/// arrive each in its own time.
///
/// Where a wanted tile is not in yet, what stood on its ground stays: the
/// finer tiles under it where the last frame showed them (the camera pulls
/// back), else the coarser tile over it, in the quarters whose own tile is
/// not there, else whatever finer ones there are. A camera that comes in by
/// two zooms at once has a tile two zooms coarser on the ground: its quarter
/// stays until every wanted tile in it is in, and gives way to them at once,
/// since nothing finer than a quarter of a tile can be cut out of it.
/// Nothing is loaded for a stand-in. A building tile is cut at its edges,
/// and a coarse one at its quarters' edges, as its children are, so each
/// building draws once and tiles of two zooms meet without a seam.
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
    /// `held` a tile the frame did not ask for, if it is on the GPU, and
    /// `shown` the squares the last frame drew.
    static func placements(wanted: [VisibleTile],
                           shown: Set<VisibleTile>,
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

        /// The tiles on the GPU under a square, the nearest zoom first.
        func finer(under square: VisibleTile) -> [(BuildingTile, VisibleTile)] {
            guard square.z < BuildingTile.deepestZoom else { return [] }
            return (0..<TileQuarters.count).flatMap { quarter -> [(BuildingTile, VisibleTile)] in
                let child = VisibleTile(tile: TileQuarters.child(of: square.tile, quarter: quarter),
                                        worldWrap: square.worldWrap)
                return held(child.tile).map { [($0, child)] } ?? finer(under: child)
            }
        }

        /// Draws the quarter of the tile over `square` that `square` is,
        /// if that tile is on the GPU.
        func drawParent(of square: VisibleTile) -> Bool {
            guard square.z > BuildingTile.coarsestZoom,
                  let parent = square.tile.findParentTile(atZoom: square.z - 1),
                  let tile = held(parent) else {
                return false
            }
            let quarter = (square.y & 1) * 2 + (square.x & 1)
            draw(tile, in: VisibleTile(tile: parent, worldWrap: square.worldWrap), quarters: 1 << quarter)
            return true
        }

        let answers = wanted.map { (square: $0, state: state($0.tile)) }
        // The wanted squares by the square over them, for a stand-in two
        // zooms coarser: it draws for all of them or for none.
        let siblings = Dictionary(grouping: answers.indices) { index -> VisibleTile? in
            let square = answers[index].square
            guard square.z >= BuildingTile.coarsestZoom + 2 else { return nil }
            return square.tile.findParentTile(atZoom: square.z - 1).map { VisibleTile(tile: $0, worldWrap: square.worldWrap) }
        }
        var isHeldBack = [Bool](repeating: false, count: answers.count)
        for case let (parent?, members) in siblings {
            let isWaiting = members.contains { if case .absent = answers[$0].state { return true } else { return false } }
            guard isWaiting, held(parent.tile) == nil,
                  members.contains(where: { shown.contains(answers[$0].square) }) == false else {
                continue
            }
            if drawParent(of: parent) {
                members.forEach { isHeldBack[$0] = true }
            }
        }

        for (index, answer) in answers.enumerated() where isHeldBack[index] == false {
            let square = answer.square
            switch answer.state {
            case .ready(let tile):
                draw(tile, in: square, quarters: TileQuarters.all)
            case .empty:
                continue
            case .absent:
                let under = finer(under: square)
                if under.contains(where: { shown.contains($0.1) }) == false, drawParent(of: square) {
                    continue
                }
                for (tile, child) in under {
                    draw(tile, in: child, quarters: TileQuarters.all)
                }
            }
        }
        return order.compactMap { placements[$0] }
    }
}
