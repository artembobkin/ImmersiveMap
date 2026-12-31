// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// The building coverage: the buildings stand where the ground of their
/// tile is drawn, none on the ground of another tile's, and the closer ones
/// take the place of one tile's.
final class BuildingCoveragePlannerTests: XCTestCase {
    private let cell = Tile(x: 9908, y: 5140, z: 14)
    private var children: [Tile] { (0..<4).map { TileQuarters.child(of: cell, quarter: $0) } }

    private func mapTile(_ tile: Tile, hasBuildings: Bool = true) throws -> MetalTile {
        MetalTile(tile: tile,
                  tileBuffers: try TileBuffersFixtures.makeEmptyTileBuffers(),
                  buildings: MapTileBuildings.Made(buildings: hasBuildings ? try BuildingTileFixture.tile(tile) : nil, localTag: nil))
    }

    private func cells(_ placements: [BuildingPlacement]) -> [VisibleTile: UInt64] {
        Dictionary(uniqueKeysWithValues: placements.map { ($0.placeIn, $0.cells) })
    }

    func testATileDrawsItsBuildingsWithItsGround() throws {
        let copy = VisibleTile(tile: cell, worldWrap: 1)
        let coarse = Tile(x: 619, y: 321, z: BuildingTile.coarsestZoom - 1)
        let ground = [PlaceTile(metalTile: try mapTile(cell), placeIn: VisibleTile(tile: cell)),
                      PlaceTile(metalTile: try mapTile(cell), placeIn: copy),
                      PlaceTile(metalTile: try mapTile(Tile(x: cell.x + 1, y: cell.y, z: 14), hasBuildings: false),
                                placeIn: VisibleTile(x: cell.x + 1, y: cell.y, z: 14)),
                      PlaceTile(metalTile: try mapTile(coarse, hasBuildings: false), placeIn: VisibleTile(tile: coarse))]
        XCTAssertEqual(cells(BuildingCoveragePlanner.placements(onGround: ground)),
                       [VisibleTile(tile: cell): BuildingTileCells.all, copy: BuildingTileCells.all])
    }

    /// Zooming in: the coarser tile stands in on the ground of the three
    /// tiles on their way, once, and its buildings with it.
    func testAStandInDrawsTheBuildingsOfItsGroundAlone() throws {
        let over = try mapTile(cell)
        let ground = [PlaceTile(metalTile: try mapTile(children[0]), placeIn: VisibleTile(tile: children[0]))]
            + children[1...].map { PlaceTile(metalTile: over, placeIn: VisibleTile(tile: $0)) }
        let placed = BuildingCoveragePlanner.placements(onGround: ground)
        XCTAssertEqual(placed.count, 2)
        XCTAssertEqual(cells(placed), [VisibleTile(tile: children[0]): BuildingTileCells.all,
                                       VisibleTile(tile: cell): BuildingTileCells.mask(ofQuarters: 0b1110)])
    }

    /// The tiles beside the view, as far as they are in.
    func testTheTilesBesideTheViewAreTheResidentOnes() throws {
        let beside = [Tile(x: cell.x + 1, y: cell.y, z: 14), Tile(x: cell.x - 1, y: cell.y, z: 14)]
            .map { PyramidCoverage.Piece(square: VisibleTile(tile: $0), tile: VisibleTile(tile: $0)) }
        let resident = [beside[0].tile.tile: try mapTile(beside[0].tile.tile)]
        XCTAssertEqual(cells(BuildingCoveragePlanner.placements(beside: beside, resident: resident)),
                       [beside[0].tile: BuildingTileCells.all])
    }

    /// A closer tile takes its own ground from the map tile there, wherever
    /// that stands, and the map tile keeps the rest until it has none left.
    func testACloserTileTakesItsOwnGroundAlone() throws {
        let map = try BuildingTileFixture.tile(children[0])
        let other = BuildingPlacement(buildingTile: try BuildingTileFixture.tile(children[1]), placeIn: VisibleTile(tile: children[1]))
        let closer = try (0..<4).map { try BuildingTileFixture.tile(TileQuarters.child(of: children[0], quarter: $0)) }
        let copy = VisibleTile(tile: children[0], worldWrap: 1)
        let placed = [BuildingPlacement(buildingTile: map, placeIn: VisibleTile(tile: children[0])), other,
                      BuildingPlacement(buildingTile: map, placeIn: copy)]

        let one = cells(BuildingCoveragePlanner.placements(placed, with: [closer[2]]))
        let left = BuildingTileCells.mask(ofQuarters: 0b1011)
        XCTAssertEqual(one, [VisibleTile(tile: children[0]): left, copy: left, other.placeIn: BuildingTileCells.all,
                             VisibleTile(tile: closer[2].tile): BuildingTileCells.all,
                             VisibleTile(tile: closer[2].tile, worldWrap: 1): BuildingTileCells.all])

        let all = BuildingCoveragePlanner.placements(placed, with: closer)
        XCTAssertEqual(Set(all.map(\.placeIn)), Set(closer.map { VisibleTile(tile: $0.tile) } + [other.placeIn]
            + closer.map { VisibleTile(tile: $0.tile, worldWrap: 1) }))
    }

    /// The tiles the buildings rise in, by the camera zoom they rise from:
    /// the far ground's coarser tiles lie flat.
    func testTheCoarsestZoomThatRises() {
        XCTAssertEqual(BuildingCoveragePlanner.coarsestRaisedZoom(minimumZoom: 12), 12)
        XCTAssertEqual(BuildingCoveragePlanner.coarsestRaisedZoom(minimumZoom: 14.9), 14)
        XCTAssertEqual(BuildingCoveragePlanner.coarsestRaisedZoom(minimumZoom: 15), 15)
        XCTAssertEqual(BuildingCoveragePlanner.coarsestRaisedZoom(minimumZoom: 17), 15)
        XCTAssertEqual(BuildingCoveragePlanner.coarsestRaisedZoom(minimumZoom: .infinity), 15)
    }
}
