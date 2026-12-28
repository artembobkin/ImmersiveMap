// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// Simple 3D Buildings without a building id: an outline that parts
/// standing on the ground already trace is left out, so the outline and the
/// part never put two lids in one plane. The Protomaps basemap ships the
/// Four Seasons block on Okhotny Ryad this way: a 24 m outline with a
/// courtyard, and a 20 m part with a vertex less and a larger courtyard.
final class BuildingOutlineCoveredByPartsTests: XCTestCase {
    func testAnOutlineTracedByAGroundPartIsLeftOut() {
        let outline = candidate(id: 1, isPart: false,
                                exterior: rectangle(0, 0, 1000, 800),
                                courtyard: rectangle(300, 250, 400, 300),
                                base: 0, top: 96)
        // The part traces the outline a little inside, with a vertex more on
        // one side and a courtyard drawn larger than the outline's.
        let part = candidate(id: 2, isPart: true,
                             exterior: [SIMD2(4, 3), SIMD2(500, 2), SIMD2(996, 4),
                                        SIMD2(997, 797), SIMD2(3, 796)],
                             courtyard: rectangle(280, 230, 440, 340),
                             base: 0, top: 80)

        let kept = BuildingExtrusionResolver.resolveExterior([outline, part])

        XCTAssertEqual(kept.map(\.buildingId), [2], "Only the part rises: the outline it traces goes")
    }

    func testPartsFloatingAboveTheGroundNeverReplaceTheOutline() {
        let outline = candidate(id: 1, isPart: false, exterior: rectangle(0, 0, 1000, 800),
                                courtyard: nil, base: 0, top: 96)
        let roofSlab = candidate(id: 2, isPart: true, exterior: rectangle(0, 0, 1000, 800),
                                 courtyard: nil, base: 80, top: 96)

        let kept = BuildingExtrusionResolver.resolveExterior([outline, roofSlab])

        // The outline stays: a slab does not stand in for the walls below
        // it. The slab itself lies wholly inside the outline, lid in the
        // plane of the outline's, so it is the one that goes.
        XCTAssertEqual(kept.map(\.buildingId), [1])
    }

    func testAnOutlineOnlyPartlyCoveredByPartsStays() {
        let outline = candidate(id: 1, isPart: false, exterior: rectangle(0, 0, 1000, 800),
                                courtyard: nil, base: 0, top: 96)
        let wing = candidate(id: 2, isPart: true, exterior: rectangle(0, 0, 400, 800),
                             courtyard: nil, base: 0, top: 120)

        let kept = BuildingExtrusionResolver.resolveExterior([outline, wing])

        XCTAssertEqual(Set(kept.map(\.buildingId)), [1, 2],
                       "A part over two fifths of the footprint leaves the rest to the outline")
    }

    func testTheCourtyardIsNotCountedAsFootprint() {
        // The part covers the building's wings but not its courtyard. The
        // courtyard is no footprint, so the wings alone are full coverage.
        let outline = candidate(id: 1, isPart: false,
                                exterior: rectangle(0, 0, 1000, 800),
                                courtyard: rectangle(200, 200, 600, 400),
                                base: 0, top: 96)
        let part = candidate(id: 2, isPart: true,
                             exterior: rectangle(0, 0, 1000, 800),
                             courtyard: rectangle(200, 200, 600, 400),
                             base: 0, top: 80)

        let kept = BuildingExtrusionResolver.resolveExterior([outline, part])

        XCTAssertEqual(kept.map(\.buildingId), [2])
    }

    func testADuplicateOutlineIsDrawnOnce() {
        let first = candidate(id: 1, isPart: false, exterior: rectangle(0, 0, 500, 400),
                              courtyard: nil, base: 0, top: 20)
        let second = candidate(id: 2, isPart: false, exterior: rectangle(0, 0, 500, 400),
                               courtyard: nil, base: 0, top: 20)

        let kept = BuildingExtrusionResolver.resolveExterior([first, second])

        XCTAssertEqual(kept.map(\.buildingId), [1], "Of two identical volumes the first stays")
    }

    func testAPartStandingAboveItsOutlineStays() {
        let outline = candidate(id: 1, isPart: false, exterior: rectangle(0, 0, 1000, 800),
                                courtyard: nil, base: 0, top: 96)
        let tower = candidate(id: 2, isPart: true, exterior: rectangle(100, 100, 200, 200),
                              courtyard: nil, base: 0, top: 200)

        let kept = BuildingExtrusionResolver.resolveExterior([outline, tower])

        XCTAssertEqual(Set(kept.map(\.buildingId)), [1, 2], "A tower rising out of the roof is seen")
    }

    // MARK: - Fixtures

    private func rectangle(_ x: Float, _ y: Float, _ width: Float, _ height: Float) -> [SIMD2<Float>] {
        [SIMD2(x, y), SIMD2(x + width, y), SIMD2(x + width, y + height), SIMD2(x, y + height)]
    }

    /// A low outline whose tall part covers three quarters of it: the outline
    /// stays, without the walls the part's walls stand over, and its long
    /// walls are cut where the part ends.
    func testAnOutlinesWallsUnderATallerPartsWallsAreLeftOut() throws {
        let outline = candidate(id: 1, isPart: false, exterior: rectangle(100, 100, 400, 100), courtyard: nil, base: 0, top: 8)
        let part = candidate(id: 1, isPart: true, exterior: rectangle(100, 100, 300, 100), courtyard: nil, base: 0, top: 60)
        let resolved = BuildingExtrusionResolver.resolveExterior([outline, part])
        XCTAssertEqual(resolved.count, 2)
        let keptOutline = try XCTUnwrap(resolved.first { $0.isPart == false })
        let keptPart = try XCTUnwrap(resolved.first { $0.isPart })
        XCTAssertTrue(keptPart.coveredEdges.isEmpty, "The taller wall stands")
        XCTAssertEqual(keptOutline.clippedExterior.count, 6, "The part's two corners on the long walls")
        func isCovered(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Bool {
            keptOutline.coveredEdges.contains { $0.joins(a, b) }
        }
        XCTAssertTrue(isCovered(SIMD2(100, 100), SIMD2(400, 100)))
        XCTAssertTrue(isCovered(SIMD2(100, 200), SIMD2(400, 200)))
        XCTAssertTrue(isCovered(SIMD2(100, 100), SIMD2(100, 200)))
        XCTAssertEqual(keptOutline.coveredEdges.count, 3, "The walls past the part stand")

        let mesh = try XCTUnwrap(BuildingExtrusionMeshBuilder.build(clippedExterior: keptOutline.clippedExterior,
                                                                    clippedInteriors: [],
                                                                    roof: keptOutline.roof,
                                                                    baseHeight: 0,
                                                                    topHeight: 8,
                                                                    tileExtent: 4096,
                                                                    coveredEdges: keptOutline.coveredEdges))
        XCTAssertEqual(mesh.indices.count, 3 + 3 * 6, "The lid and the three walls past the part")
    }

    /// Two houses wall to wall: the lower one's wall looks into the taller
    /// one, whose own wall stands. Of two of one height neither is seen.
    func testAWallThatLooksIntoANeighbourNoLowerIsLeftOut() {
        func coveredCounts(_ left: Float, _ right: Float) -> [UInt64: Int] {
            let resolved = BuildingExtrusionResolver.resolveExterior([
                candidate(id: 1, isPart: false, exterior: rectangle(100, 100, 100, 100), courtyard: nil, base: 0, top: left),
                candidate(id: 2, isPart: false, exterior: rectangle(200, 100, 100, 100), courtyard: nil, base: 0, top: right)
            ])
            return Dictionary(uniqueKeysWithValues: resolved.map { ($0.buildingId, $0.coveredEdges.count) })
        }
        XCTAssertEqual(coveredCounts(10, 30), [1: 1, 2: 0])
        XCTAssertEqual(coveredCounts(20, 20), [1: 1, 2: 1])
    }

    /// Two volumes of one height with a wall in one place, facing one way:
    /// one of the two walls stands.
    func testOfTwoWallsOfOneHeightInOnePlaceOneStands() {
        let resolved = BuildingExtrusionResolver.resolveExterior([
            candidate(id: 1, isPart: false, exterior: rectangle(100, 100, 200, 100), courtyard: nil, base: 0, top: 20),
            candidate(id: 2, isPart: false, exterior: rectangle(100, 100, 100, 200), courtyard: nil, base: 0, top: 20)
        ])
        let atTheCorner = resolved.map { volume in
            volume.coveredEdges.filter { $0.a == SIMD2(100, 100) || $0.b == SIMD2(100, 100) }.count
        }
        XCTAssertEqual(atTheCorner.sorted(), [0, 2])
    }

    private func candidate(id: UInt64,
                           isPart: Bool,
                           exterior: [SIMD2<Float>],
                           courtyard: [SIMD2<Float>]?,
                           base: Float,
                           top: Float) -> BuildingExtrusionCandidate {
        let pack: ([SIMD2<Float>]) -> [UInt64] = { ring in
            ring.map { UInt64(UInt32(bitPattern: Int32($0.x.rounded()))) << 32
                | UInt64(UInt32(bitPattern: Int32($0.y.rounded()))) }
        }
        let interiors = courtyard.map { [Array($0.reversed())] } ?? []
        return BuildingExtrusionCandidate(
            styleKey: 1,
            buildingId: id,
            isPart: isPart,
            footprintSignature: BuildingFootprintSignature(exterior: pack(exterior),
                                                           interiors: interiors.map(pack)),
            clippedExterior: exterior,
            clippedInteriors: interiors,
            roof: ParsedPolygon(vertices: exterior.map { SIMD2<Float>($0.x, $0.y) },
                                indices: [0, 1, 2]),
            baseHeight: base,
            topHeight: top
        )
    }
}
