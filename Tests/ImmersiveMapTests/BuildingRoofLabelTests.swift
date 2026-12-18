// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// A label standing on a roof: the roof over its anchor from the volumes a
/// building tile draws (`BuildingRoofLookup`), and which roof a label takes
/// by the building it names (`BuildingRoofs`).
final class BuildingRoofLabelTests: XCTestCase {
    /// A candidate over a square given in render space (y up), the space
    /// the resolver's candidates live in.
    private func makeCandidate(buildingId: UInt64,
                               exterior: [SIMD2<Float>],
                               interiors: [[SIMD2<Float>]] = [],
                               topHeight: Float) -> BuildingExtrusionCandidate {
        let signature = BuildingFootprintSignature(
            exterior: exterior.map { UInt64(UInt32(bitPattern: Int32($0.x.rounded()))) << 32
                | UInt64(UInt32(bitPattern: Int32($0.y.rounded()))) },
            interiors: []
        )
        let roofVertices = exterior.map { SIMD2<Float>($0.x, $0.y) }
        return BuildingExtrusionCandidate(styleKey: 1,
                                          buildingId: buildingId,
                                          isPart: false,
                                          footprintSignature: signature,
                                          clippedExterior: exterior,
                                          clippedInteriors: interiors,
                                          roof: ParsedPolygon(vertices: roofVertices, indices: [0, 1, 2]),
                                          baseHeight: 0,
                                          topHeight: topHeight)
    }

    private func square(x: Float, y: Float, size: Float) -> [SIMD2<Float>] {
        [SIMD2(x, y), SIMD2(x + size, y), SIMD2(x + size, y + size), SIMD2(x, y + size)]
    }

    /// The tile-space point (y down) over a render-space point.
    private func tilePoint(_ x: Float, _ renderY: Float) -> SIMD2<Float> {
        SIMD2(x, 4096 - renderY)
    }

    func testAPointInsideAFootprintTakesItsRoof() {
        let roofs = BuildingRoofLookup(candidates: [makeCandidate(buildingId: 1,
                                                                  exterior: square(x: 1000, y: 1000, size: 200),
                                                                  topHeight: 90)])

        XCTAssertEqual(roofs.roofHeight(atTilePoint: tilePoint(1100, 1100)), 90)
        XCTAssertEqual(roofs.roofHeight(atTilePoint: tilePoint(1300, 1100)), 0, "open ground has no roof")
    }

    /// A tower on its podium: the label takes the tower's top, the way the
    /// skyline reads.
    func testOverlappingVolumesAnswerTheTallest() {
        let roofs = BuildingRoofLookup(candidates: [
            makeCandidate(buildingId: 1, exterior: square(x: 1000, y: 1000, size: 400), topHeight: 20),
            makeCandidate(buildingId: 2, exterior: square(x: 1100, y: 1100, size: 100), topHeight: 300)
        ])

        XCTAssertEqual(roofs.roofHeight(atTilePoint: tilePoint(1150, 1150)), 300)
        XCTAssertEqual(roofs.roofHeight(atTilePoint: tilePoint(1350, 1350)), 20)
    }

    func testACourtyardIsNotUnderTheRoof() {
        let roofs = BuildingRoofLookup(candidates: [
            makeCandidate(buildingId: 1,
                          exterior: square(x: 1000, y: 1000, size: 300),
                          interiors: [square(x: 1100, y: 1100, size: 100)],
                          topHeight: 40)
        ])

        XCTAssertEqual(roofs.roofHeight(atTilePoint: tilePoint(1150, 1150)), 0)
        XCTAssertEqual(roofs.roofHeight(atTilePoint: tilePoint(1050, 1050)), 40)
    }

    /// A footprint spanning grid cells is found from every cell it covers.
    func testAFootprintAcrossGridCellsIsFoundFromEachCell() {
        let roofs = BuildingRoofLookup(candidates: [makeCandidate(buildingId: 1,
                                                                  exterior: square(x: 200, y: 200, size: 400),
                                                                  topHeight: 50)])

        XCTAssertEqual(roofs.roofHeight(atTilePoint: tilePoint(210, 210)), 50)
        XCTAssertEqual(roofs.roofHeight(atTilePoint: tilePoint(590, 590)), 50)
    }

    /// The building's id sits after the tile slot, in the layout the
    /// prepared tile format writes.
    func testTheBuildingKeepsThePointInputLayout() {
        XCTAssertEqual(MemoryLayout<TilePointInput>.stride, 48)
        XCTAssertEqual(MemoryLayout<TilePointInput>.offset(of: \.buildingFeatureID), 40)
    }

    /// Building 7 is an outline raised only by its part, number 8. Building
    /// 9 has a volume of its own, 60 high, with a taller neighbour over its
    /// anchor.
    private var roofs: BuildingRoofs {
        BuildingRoofs(tops: [8: 40, 9: 60, 10: 300],
                      outlineIDs: [7, 9, 10],
                      lookup: BuildingRoofLookup(candidates: [
                          makeCandidate(buildingId: 8, exterior: square(x: 1000, y: 1000, size: 200), topHeight: 40),
                          makeCandidate(buildingId: 10, exterior: square(x: 2000, y: 2000, size: 200), topHeight: 300)
                      ]))
    }

    func testALabelNamingAVolumeTakesItsOwnTop() {
        XCTAssertEqual(roofs.roof(ofLabelNaming: 9, atTilePoint: tilePoint(2100, 2100)), 60)
    }

    /// An outline raised only by its parts has no top of its own: its
    /// label rises to the roof of the parts over its anchor, and in a
    /// courtyard, where no part stands, stays on the ground.
    func testALabelNamingAnOutlineOfPartsTakesTheRoofOverItsAnchor() {
        XCTAssertEqual(roofs.roof(ofLabelNaming: 7, atTilePoint: tilePoint(1100, 1100)), 40)
        XCTAssertEqual(roofs.roof(ofLabelNaming: 7, atTilePoint: tilePoint(1500, 1500)), 0)
    }

    /// Something inside a building (a shop, a sight) is not the building.
    func testALabelOfSomethingInsideStaysOnTheGround() {
        XCTAssertEqual(roofs.roof(ofLabelNaming: 99, atTilePoint: tilePoint(1100, 1100)), 0)
    }
}
