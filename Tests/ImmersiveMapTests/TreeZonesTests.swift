// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import CryptoKit
import XCTest
@testable import ImmersiveMap

/// Each land stands its own tree, by the zone of the tile.
final class TreeZonesTests: XCTestCase {
    /// The files are ImmersiveMapCore's (`crates/map-assets/trees`, whose
    /// README records these digests), so a copy that drifted fails here.
    func testTheFilesAreTheOnesImmersiveMapCoreRecords() throws {
        for (name, fileExtension, digest) in [
            ("tree_broadleaf", "immtree", "20bef50b94cd5184a3095eca360a717a9c7922fbe7731d8e9c4f805cf596192d"),
            ("tree_palm", "immtree", "a62f1982bb2af7aeba31c96762c8fbc6ffd098ee40687268706a024f6e191458"),
            ("tree_conifer", "immtree", "80b92513fcc1c554f25dffccd9960715812b3c77a0d44a613e27068dfed42c35"),
            ("tree_umbrella_pine", "immtree", "08dc9fc3c8f5348fea4fd85b1a7e64264e60c4e9ed423095276301ada343ec02"),
            ("tree_acacia", "immtree", "93a4620a2ae8ae77819e887417a4047f2a92ec4078529a20f7161125468a2dce"),
            ("tree_zones", "imtz", "37fdd2863523d42dc3d2dc1f61a70adaaffb4100fad87fde29280bc8fe2cb3f8"),
        ] {
            let url = try XCTUnwrap(ImmersiveMapResourceBundle.bundle().url(forResource: name, withExtension: fileExtension))
            let hash = SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
            XCTAssertEqual(hash, digest, name)
        }
    }

    func testEveryKindHasAModelOfTwoLevels() throws {
        for kind in ImmersiveMapTreeKind.allCases {
            let url = try XCTUnwrap(ImmersiveMapResourceBundle.bundle().url(forResource: kind.resourceName,
                                                                            withExtension: TreeModelStore.resourceExtension))
            let contents = try TreeModelContents.read(Data(contentsOf: url))
            XCTAssertEqual(contents.levels.count, 2, kind.resourceName)
        }
    }

    func testEachLandStandsItsTree() throws {
        let zones = try XCTUnwrap(TreeZones.bundled())
        let places: [(String, Double, Double, [ImmersiveMapTreeKind])] = [
            ("Dubai", 25.2174, 55.2827, [.palm]),
            ("Singapore", 1.29, 103.85, [.palm, .broadleaf]),
            ("Helsinki", 60.17, 24.94, [.conifer]),
            ("Rome", 41.9, 12.49, [.umbrellaPine]),
            ("Nairobi", -1.29, 36.82, [.acacia]),
            ("Moscow", 55.75, 37.62, [.broadleaf]),
            ("the Gobi", 43, 105, [.broadleaf])
        ]
        for (name, latitude, longitude, kinds) in places {
            for z in [11, 14, 15] {
                let side = Double(1 << z)
                let tile = Tile(x: Int((longitude + 180) / 360 * side),
                                y: Int((1 - asinh(tan(latitude * .pi / 180)) / .pi) / 2 * side),
                                z: z)
                XCTAssertEqual(zones.stands(in: tile).map(\.kind), kinds, "\(name) at \(z)")
            }
        }
    }

    func testATileOutsideTheTableStandsTheBroadleafTree() throws {
        let zones = try XCTUnwrap(TreeZones.bundled())
        for tile in [Tile(x: 5, y: 5, z: 10), Tile(x: -1, y: 3, z: 14), Tile(x: 1 << 14, y: 3, z: 14)] {
            XCTAssertEqual(zones.stands(in: tile), [TreeZones.Stand(kind: .broadleaf, share: .all)])
        }
    }

    func testACutTableIsRefused() throws {
        let url = try XCTUnwrap(ImmersiveMapResourceBundle.bundle().url(forResource: TreeZones.resourceName,
                                                                        withExtension: TreeZones.resourceExtension))
        XCTAssertNil(TreeZones(try Data(contentsOf: url).dropLast(4)))
        XCTAssertNil(TreeZones(Data("IMTR".utf8)))
    }

    /// A tropical tile's two draws take every tree once, about half each, and
    /// the sides are the numbers Core's `tree_side` gives.
    func testTheSidesSplitTheTreesInHalf() {
        XCTAssertEqual([0, 1, 2, 3].map(TreeShare.side(of:)), [0, 1, 0, 1])
        let ones = (0..<UInt32(65_536)).map { TreeShare.side(of: $0 &* 0x0101_0101) }.reduce(0, +)
        XCTAssertTrue((29_000..<36_500).contains(ones), "\(ones)")
    }
}
