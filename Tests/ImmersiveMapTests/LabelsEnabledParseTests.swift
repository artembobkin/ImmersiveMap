// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// The labels' parse switch (`LabelSettings.isPrepared`): off, the parser
/// bakes no text label and no road label into the tile. The flag is
/// prepared-cache identity, pinned alongside. Whether the labels show
/// (`LabelSettings.isEnabled`) is no part of a parse.
final class LabelsEnabledParseTests: XCTestCase {
    private static let tile = Tile(x: 9908, y: 5140, z: 14)

    private func makeParser(labelsEnabled: Bool) -> TileMvtParser {
        var config = ImmersiveMapSettings.defaultWithoutRelief
        config.labels.isPrepared = labelsEnabled
        return TileMvtParser.forTests(settings: config,
                                      mapStyle: ProtomapsBasemapDefaultMapStyle())
    }

    /// A named peak and a named primary road: one point label, one road label.
    private func parseNamedTile(labelsEnabled: Bool) throws -> ParsedTile {
        let data = VectorTileFixture.layersTile([
            (layerName: "pois",
             features: [.poi(id: 1, at: (2048, 2048), kind: "peak", name: "Peak", minZoom: 10)]),
            (layerName: "roads",
             features: [.road(id: 2, points: [(256, 2048), (3840, 2048)], name: "Main Street")])
        ])
        return try makeParser(labelsEnabled: labelsEnabled).parse(tile: Self.tile, mvtData: data)
    }

    func testLabelsOffBakesNoText() throws {
        let labelled = try parseNamedTile(labelsEnabled: true)
        XCTAssertFalse(labelled.textLabels.isEmpty, "Labels on bake the peak's name")
        XCTAssertFalse(labelled.roadTextLabels.isEmpty, "Labels on bake the road's name")

        let unlabelled = try parseNamedTile(labelsEnabled: false)
        XCTAssertTrue(unlabelled.textLabels.isEmpty, "Labels off bake no point label")
        XCTAssertTrue(unlabelled.roadTextLabels.isEmpty, "Labels off bake no road label")
    }

    func testTheSwitchIsPreparedCacheIdentity() {
        func namespace(labelsEnabled: Bool) -> String {
            PreparedTileCacheIdentity(preparedFormatVersion: 88,
                                      styleRevision: 1,
                                      tileSourceRevision: 2,
                                      textRevision: 3,
                                      labelLanguage: .english,
                                      labelFallbackPolicy: .international,
                                      capitalMaximumZoom: 10,
                                      cityMaximumZoom: 12,
                                      smallSettlementMaximumZoom: 14,
                                      landmarkMinimumZoom: 15,
                                      addTestBorders: false,
                                      labelsEnabled: labelsEnabled).namespaceComponent
        }
        XCTAssertNotEqual(namespace(labelsEnabled: true), namespace(labelsEnabled: false),
                          "A tile prepared without labels must not answer a map that wants them")
    }

    func testHiddenLabelsAreStillBaked() {
        let shown = TileParseOptions(settings: ImmersiveMapSettings.defaultWithoutRelief)
        let hidden = TileParseOptions(settings: ImmersiveMapSettings.defaultWithoutRelief.labels(isEnabled: false))
        XCTAssertTrue(hidden.labelsEnabled, "Labels that are only hidden stay in the tiles")
        XCTAssertEqual(shown, hidden, "Hiding the labels changes nothing a parse depends on")
    }

    func testLabelsAreOnByDefault() {
        XCTAssertTrue(ImmersiveMapSettings.default.labels.isEnabled)
        XCTAssertTrue(ImmersiveMapSettings.default.labels.isPrepared)
    }
}
