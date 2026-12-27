// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import ModelTileFormat

/// Decides which model tiles a frame draws while the ones it wants are still
/// on their way.
///
/// The wanted tiles are of the zooms the map's rings and the distance from
/// the eye give their ground (`PyramidCoverage`), and a wanted tile that is loaded draws itself. Until
/// it is, the ground keeps the models it had: the tile is drawn as the
/// loaded coarser tile it lies in, or as the loaded finer tiles that lie in
/// it, and the swap is one frame, with no frame of bare ground and none of a
/// model drawn twice. What the last frame showed stays: a coarser tile stands
/// in only where it was on screen, or where nothing under it was. Nothing is
/// loaded for a stand-in, and none stands in for a tile the archive does not
/// have: ground with no tile of its own zoom has no models.
///
/// No ground is drawn twice because the tiles are a pyramid: a tile holds
/// the models of the tiles under it and no others. So a coarser tile standing
/// in for one wanted tile stands in for every wanted tile under it, the
/// loaded ones among them, until all of them are in, and then gives way to
/// them at once.
///
/// Pure functions over tiles, with no mesh and no store: the subsystem
/// hands in what the store answered.
enum ModelTilePlanner {
    typealias WantedTile = VisibleTile

    /// What the store says of a wanted tile.
    enum TileState {
        /// On the GPU.
        case ready
        /// On its way.
        case pending
        /// Not coming this frame: the archive has no models there, or the
        /// tile failed and waits out its retry.
        case absent
    }

    struct Plan: Equatable {
        /// The tiles the frame draws, each in its copy of the world: the
        /// wanted ones that are loaded, and the tiles of other zooms
        /// drawn in place of the ones that are not.
        var drawn: [WantedTile] = []
    }

    /// The frame's draws. `wanted` are the tiles the frame asked the store
    /// for, of any zooms and no two on the same ground, and `state` the
    /// store's answer for each. `holdIfLoaded` says whether another tile is on the
    /// GPU, and holds it for the frame if so (`VersionedTileStore.heldContents(of:)`):
    /// nothing is loaded for a stand-in. `shown` is what the last frame
    /// drew (`Plan.drawn`): a coarser tile does not take the place of the
    /// finer ones on screen. `zooms` are the zooms the pyramid has tiles
    /// at: the model tiles', or the road tiles', which are planned the same
    /// way (`RoadTileRenderSubsystem`).
    static func plan(wanted: [WantedTile],
                     state: (Tile) -> TileState,
                     holdIfLoaded: (Tile) -> Bool,
                     shown: Set<WantedTile> = [],
                     zooms: ClosedRange<Int> = ModelTileContents.zooms) -> Plan {
        var plan = Plan()
        let wantedTiles = Set(wanted)

        /// Whether the last frame showed a tile finer than `node` on its
        /// ground, in its copy of the world.
        func hasShownTile(under node: WantedTile) -> Bool {
            shown.contains { tile in
                tile.worldWrap == node.worldWrap
                    && tile.tile.z > node.tile.z
                    && tile.tile.findParentTile(atZoom: node.tile.z) == node.tile
            }
        }

        /// The loaded finer tiles inside a tile that is not loaded, the
        /// nearest zoom first.
        func drawFiner(under node: WantedTile) {
            guard node.tile.z < zooms.upperBound else { return }
            for dy in 0...1 {
                for dx in 0...1 {
                    let child = WantedTile(tile: Tile(x: node.tile.x * 2 + dx, y: node.tile.y * 2 + dy, z: node.tile.z + 1),
                                           worldWrap: node.worldWrap)
                    if holdIfLoaded(child.tile) {
                        plan.drawn.append(child)
                    } else {
                        drawFiner(under: child)
                    }
                }
            }
        }

        /// The draws over the ground of `node`, a wanted tile or a coarser
        /// tile the wanted `members` lie in.
        func draw(_ node: WantedTile, members: [WantedTile]) {
            if wantedTiles.contains(node) {
                switch state(node.tile) {
                case .ready:
                    plan.drawn.append(node)
                case .pending:
                    drawFiner(under: node)
                case .absent:
                    break
                }
                return
            }
            // Every wanted tile here has its answer: they draw, and a
            // coarser tile over them has nothing left to stand in for.
            if members.allSatisfy({ state($0.tile) != .pending }) {
                plan.drawn.append(contentsOf: members.filter { state($0.tile) == .ready })
                return
            }
            // The tile on screen stays. A finer one on screen under it
            // stays too, the coarser tile standing in only on ground
            // nothing was shown on.
            if shown.contains(node) || hasShownTile(under: node) == false, holdIfLoaded(node.tile) {
                plan.drawn.append(node)
                return
            }
            for (child, childMembers) in groups(of: members, atZoom: node.tile.z + 1) {
                draw(child, members: childMembers)
            }
        }

        for (root, members) in groups(of: wanted, atZoom: zooms.lowerBound) {
            draw(root, members: members)
        }
        return plan
    }

    /// The tiles grouped by the tile of `zoom` each lies in, in its copy
    /// of the world, the groups in the order their first tile came in.
    private static func groups(of tiles: [WantedTile], atZoom zoom: Int) -> [(WantedTile, [WantedTile])] {
        var order: [WantedTile] = []
        var members: [WantedTile: [WantedTile]] = [:]
        for tile in tiles {
            guard let parent = tile.tile.findParentTile(atZoom: zoom) else { continue }
            let key = WantedTile(tile: parent, worldWrap: tile.worldWrap)
            if members[key] == nil {
                order.append(key)
            }
            members[key, default: []].append(tile)
        }
        return order.map { ($0, members[$0] ?? []) }
    }
}
