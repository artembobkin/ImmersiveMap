// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import simd

/// The buildings the frame draws, by the ground they stand on
/// (`BuildingCoveragePlanner`): what a label on a roof stands at, and where
/// no tree may grow. A label or a tree is asked for by its own map tile and
/// its place in it, and the buildings over that place may come from a tile
/// of another zoom: a zoom 14 label over a cell a zoom 15 tile draws
/// stands on that tile's roofs, a zoom 15 label under a cell a coarser
/// tile draws on that one's. The coverage draws each point of the ground from
/// one tile at most, so the first drawn tile found over the point is the
/// one.
struct BuildingRoofCoverage {
    private struct Entry {
        let buildingTile: BuildingTile
        var rise: Float
        var cells: UInt64
    }

    /// A building tile over a map tile, as it draws: two frames with the
    /// same ones have the same buildings standing there.
    struct Source: Hashable {
        let buildingTile: ObjectIdentifier
        let cells: UInt64
    }

    private var entries: [Tile: Entry] = [:]

    static let none = BuildingRoofCoverage()

    var isEmpty: Bool { entries.isEmpty }

    /// Adds a drawn tile, risen by `rise`, 0 for one lying flat. A tile
    /// drawn in two world copies keeps the higher rise and the cells of
    /// both.
    mutating func add(_ placement: BuildingPlacement, rise: Float) {
        let tile = placement.placeIn.tile
        var entry = entries[tile] ?? Entry(buildingTile: placement.buildingTile, rise: 0, cells: 0)
        entry.rise = max(entry.rise, rise)
        entry.cells |= placement.cells
        entries[tile] = entry
    }

    /// How high a label naming the element `featureID` stands over the
    /// ground at `uv` of the map tile `tile` (u east, v from the north
    /// edge, both 0 to 1), in that tile's units, as far as the roof has
    /// risen. Zero where no building of that name draws.
    func roof(ofLabelNaming featureID: UInt64, tile: Tile, uv: SIMD2<Float>) -> Float {
        guard let (entry, point) = drawn(over: tile, uv: uv), entry.rise > 0 else { return 0 }
        let roof = entry.buildingTile.roofs.roof(ofLabelNaming: featureID, atTilePoint: point)
        return roof * entry.rise * exp2f(Float(tile.z - entry.buildingTile.tile.z))
    }

    /// Whether a building stands over a point of a map tile.
    func cover(tile: Tile, uv: SIMD2<Float>) -> Bool {
        guard let (entry, point) = drawn(over: tile, uv: uv) else { return false }
        return entry.buildingTile.roofs.cover(tilePoint: point)
    }

    /// The building tiles drawn over a map tile's ground.
    func sources(over tile: Tile) -> Set<Source> {
        guard entries.isEmpty == false else { return [] }
        var sources = Set<Source>()
        for (drawnTile, entry) in entries where drawnTile.sharesGround(with: tile) {
            sources.insert(Source(buildingTile: ObjectIdentifier(entry.buildingTile), cells: entry.cells))
        }
        return sources
    }

    /// The building tile that draws at `uv` of `tile`, and the point in
    /// that tile's space (y south).
    private func drawn(over tile: Tile, uv: SIMD2<Float>) -> (Entry, SIMD2<Float>)? {
        guard entries.isEmpty == false else { return nil }
        // A point on the tile's far edge is still the tile's own.
        let place = simd_clamp(SIMD2<Double>(uv), SIMD2(repeating: 0), SIMD2(repeating: 1 - 1e-7))
        for zoom in stride(from: BuildingTile.deepestZoom, through: BuildingTile.coarsestZoom, by: -1) {
            // The point in the tiles of `zoom`: the tile over it, and the
            // place in that tile.
            let scale = exp2(Double(zoom - tile.z))
            let world = (SIMD2<Double>(Double(tile.x), Double(tile.y)) + place) * scale
            let candidate = Tile(x: Int(world.x), y: Int(world.y), z: zoom)
            guard let entry = entries[candidate] else { continue }
            let point = SIMD2<Float>(world - SIMD2<Double>(Double(candidate.x), Double(candidate.y)))
                * TileCoordinateSpace.tileExtent
            if entry.cells & (1 << UInt64(BuildingTileCells.cell(at: SIMD2<Double>(point / TileCoordinateSpace.tileExtent)))) != 0 {
                return (entry, point)
            }
        }
        return nil
    }
}
