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
            ("tree_broadleaf", "immtree", "880400138f79cb1b0a756595b524275487acf5fce90f5dee3da672f0d6c67d7d"),
            ("tree_palm", "immtree", "9bbf5d3e49d6bf01edb6049318affd86df3c328ffacef12c1630626c5e93438f"),
            ("tree_conifer", "immtree", "562876ef985a031b492069eb40ec3a9153601d66c293011dee585f56847f3763"),
            ("tree_umbrella_pine", "immtree", "be99aac9caf93d65a44c3b9e11782d54e903e2f1b8af014c23d6bebb8bd485b5"),
            ("tree_acacia", "immtree", "cb2d6872b9820c8ea57d53908aac6ce749958a3c822337b81c35df8241b767f1"),
            ("tree_broadleaf_brush", "ktx", "9f2519e7da3f237f53e02fc794d4bb2b646498c601d9c93246c0714ae719a9b6"),
            ("tree_palm_brush", "ktx", "af3cb9f1cf15fb966f61ca5c9abfc429e92d3485e4d8aa596a790685878cab28"),
            ("tree_conifer_brush", "ktx", "4aebbbcaf352858a5981803dc17eee1826fc86f75694a87584f7d02091d8441e"),
            ("tree_umbrella_pine_brush", "ktx", "e3790939a3864e200a526cea1dab29d0be1828b290472de18e832e7faea65cc4"),
            ("tree_acacia_brush", "ktx", "a40027714a508f761bf402dc28ea950f557a6f74aa38118028e4490c93c4d7ff"),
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
