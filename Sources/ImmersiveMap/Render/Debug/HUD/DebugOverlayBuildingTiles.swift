// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// The building tiles of a frame and what geometry each draws, for the
/// debug panel's 3D buildings tab. Counted only for a frame whose panel
/// shows that tab (`DebugOverlayHUDContentRequest.buildings`), from what the
/// frame has already planned: the frame itself keeps no count for it.
///
/// The triangles are of the cells a tile draws (`BuildingTileCells`), without the buildings a
/// model stands in for. A quarter past the view's edge, which the drawing
/// leaves out, is counted, and the shadow passes are not.
package struct DebugOverlayBuildingTiles: Equatable {
    package enum State: Int, Equatable {
        /// Draws over the ground in view.
        case drawn
        /// Asked for, and not in yet: a map tile with its ground, or a
        /// closer one.
        case loading
        /// Next to the view, for the models that reach into it.
        case beside
        /// In memory, and not in the frame.
        case kept
        /// No buildings there.
        case empty
    }

    package struct Row: Equatable {
        package let tile: Tile
        package let state: State
        /// Drawn in place of a tile on its way.
        package var isStandIn = false
        /// How much of the tile's ground it draws, 0 to 1.
        package var share: Double = 0
        package var buildingTriangles = 0
        package var modelTriangles = 0
        /// The models the tile carries.
        package var models = 0
        package var bytes = 0

        package var triangles: Int { buildingTriangles + modelTriangles }
    }

    /// The drawn first, then as `State` lists them, the deepest zoom first.
    package let rows: [Row]
    /// The drawn tiles from above, as the map's own on the Tiles tab.
    package let coverage: DebugOverlayTileCoverage

    package func count(_ state: State) -> Int { rows.lazy.filter { $0.state == state }.count }

    /// The summary, a value a line. The triangles are the drawn tiles': of a
    /// tile beside the view only the models that reach into it draw, and its
    /// row has the geometry of them all.
    package var lines: [String] {
        let drawnRows = rows.filter { $0.state == .drawn }
        let buildings = drawnRows.reduce(0) { $0 + $1.buildingTriangles }
        let models = drawnRows.reduce(0) { $0 + $1.modelTriangles }
        var lines = ["triangles:\(Self.format(count: buildings + models))",
                     "buildings:\(Self.format(count: buildings))",
                     "models:\(Self.format(count: models))"]
        let drawn = Dictionary(grouping: drawnRows, by: \.tile.z)
        lines += drawn.sorted { $0.key > $1.key }.map { zoom, rows in
            "z\(zoom): \(rows.count) tiles, \(Self.format(count: rows.reduce(0) { $0 + $1.triangles })) tri"
        }
        lines += ["drawn:\(count(.drawn))",
                  "loading:\(count(.loading))",
                  "beside the view:\(count(.beside))",
                  "kept in memory:\(count(.kept))",
                  "empty:\(count(.empty))",
                  "memory:\(Self.format(bytes: rows.reduce(0) { $0 + $1.bytes }))"]
        return lines
    }

    package static func format(count: Int) -> String {
        switch count {
        case ..<1_000: "\(count)"
        case ..<1_000_000: String(format: "%.1fk", Double(count) / 1_000)
        default: String(format: "%.2fM", Double(count) / 1_000_000)
        }
    }

    package static func format(bytes: Int) -> String {
        String(format: "%.1f MB", Double(bytes) / 1_048_576)
    }

    /// `resident` are the map tiles on the GPU, and `store` has the closer
    /// ones.
    static func make(frameContext: FrameContext,
                     resident: [Tile: MetalTile],
                     store: BuildingTileStore,
                     view: DebugOverlayTileCoverage) -> DebugOverlayBuildingTiles {
        let state = frameContext.state[BuildingFrameState.self]
        let inView = state.placements
        let drawnModels = frameContext.state[SceneModelFrameState.self].drawnModelIDs
        let onGround = frameContext.renderSurfaceMode == .flat
            ? frameContext.visibleContent.visibleTiles.map(\.tile).filter { $0.z >= BuildingTile.coarsestZoom } : []
        let wanted = Set(onGround + state.closerTiles)
        let held = store.heldContentsForInspection().merging(resident.compactMapValues(\.buildings)) { closer, _ in closer }

        // A tile drawn in two copies of the world is one row with the
        // geometry of both.
        var rows: [Tile: Row] = [:]
        func add(_ placement: BuildingPlacement, state: State, drawsBuildings: Bool) {
            let building = placement.buildingTile
            var row = rows[building.tile] ?? Row(tile: building.tile,
                                                 state: state,
                                                 isStandIn: state == .drawn && wanted.contains(building.tile) == false,
                                                 models: modelCount(of: building),
                                                 bytes: building.costInBytes)
            row.share = max(row.share, Double(placement.cells.nonzeroBitCount) / 64)
            if drawsBuildings {
                row.buildingTriangles += buildingTriangles(of: building, cells: placement.cells, hiding: drawnModels)
            }
            row.modelTriangles += [building.models, building.generated].compactMap { $0 }.reduce(0) {
                $0 + modelTriangles(of: $1, cells: placement.cells, drawn: drawnModels)
            }
            rows[building.tile] = row
        }
        let squaresInView = Set(inView.map(\.placeIn))
        inView.forEach { add($0, state: .drawn, drawsBuildings: true) }
        for placement in state.besidePlacements where squaresInView.contains(placement.placeIn) == false {
            add(placement, state: .beside, drawsBuildings: false)
        }
        for tile in wanted where rows[tile] == nil {
            if store.isKnownEmpty(tile) || resident[tile].map({ $0.buildings == nil }) == true {
                rows[tile] = Row(tile: tile, state: .empty)
            } else if held[tile] == nil {
                rows[tile] = Row(tile: tile, state: .loading)
            }
        }
        for (tile, building) in held where rows[tile] == nil {
            rows[tile] = Row(tile: tile, state: .kept, models: modelCount(of: building), bytes: building.costInBytes)
        }
        let coverage = DebugOverlayTileCoverage(
            placements: inView.map {
                DebugOverlayTileCoverage.Placement(slot: $0.placeIn.tile, source: $0.buildingTile.tile, worldWrap: $0.placeIn.worldWrap)
            },
            footprint: view.footprint,
            center: view.center,
            eye: view.eye)
        return DebugOverlayBuildingTiles(rows: ordered(Array(rows.values)), coverage: coverage)
    }

    static func ordered(_ rows: [Row]) -> [Row] {
        rows.sorted { a, b in
            if a.state != b.state { return a.state.rawValue < b.state.rawValue }
            if a.tile.z != b.tile.z { return a.tile.z > b.tile.z }
            if a.tile.x != b.tile.x { return a.tile.x < b.tile.x }
            return a.tile.y < b.tile.y
        }
    }

    private static func modelCount(of building: BuildingTile) -> Int {
        (building.models?.modelIDs.count ?? 0) + (building.generated?.modelIDs.count ?? 0)
    }

    private static func buildingTriangles(of building: BuildingTile, cells: UInt64, hiding models: Set<String>) -> Int {
        let whole = 0..<building.indices.count
        let inCells = BuildingTileCells.runs(starts: building.cellIndexStarts, whole: whole, mask: cells)
        let shown = building.indexRuns(hidingModels: models) ?? [whole]
        return triangles(ModelTileCells.intersection(of: inCells.map(ModelTileRun.init), and: shown.map(ModelTileRun.init)))
    }

    /// None of a tile whose models the frame does not draw. A tile over the
    /// frame's limits on repeated parts keeps its other models alone
    /// (`ModelPartLimits`).
    private static func modelTriangles(of mesh: ModelTileMesh, cells: UInt64, drawn: Set<String>) -> Int {
        guard mesh.modelIDs.isDisjoint(with: drawn) == false else { return 0 }
        let inCells = ModelTileCells.runs(of: mesh.modelPlaces, in: cells)
        let runs = inCells ?? [ModelTileRun(indices: 0..<mesh.indexCount)]
        guard let parts = mesh.instances else { return triangles(runs) }
        let drawsParts = mesh.partLoad.map { $0.owners.isDisjoint(with: drawn) == false } ?? true
        return triangles(ModelTileCells.intersection(of: runs, and: parts.ordinary))
            + (drawsParts ? parts.triangleCount(visible: inCells) : 0)
    }

    private static func triangles(_ runs: [ModelTileRun]) -> Int {
        runs.reduce(0) { $0 + $1.indices.count } / 3
    }
}
