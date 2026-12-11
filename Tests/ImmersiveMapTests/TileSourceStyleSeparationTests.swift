// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// The tile source and the map style are independent settings: the source is
/// only a URL bytes come from, and everything about interpreting them (style,
/// label profile) is configured on the style side.
final class TileSourceStyleSeparationTests: XCTestCase {
    func testSettingsDoNotKeepLegacyCombinedProviderState() {
        let settings = ImmersiveMapSettings.default

        let settingLabels = Mirror(reflecting: settings).children.compactMap(\.label)

        XCTAssertFalse(settingLabels.contains("provider"))
        XCTAssertFalse(settingLabels.contains("tileProvider"))
    }

    func testArchiveConfiguresSourceAndStyleConfiguresParsingSeparately() {
        let mapStyle = VectorTileMapStyle(style: BasicVectorTileStyle(cacheFingerprint: 77),
                                          schema: TitledTileSchema())

        let settings = ImmersiveMapSettings.default
            .tileArchive(URL(string: "https://example.com/api/v1/map/planet.pmtiles")!)
            .mapStyle(mapStyle)

        XCTAssertEqual(settings.tiles.network.tileArchiveURL,
                       URL(string: "https://example.com/api/v1/map/planet.pmtiles"))
        XCTAssertEqual(settings.mapStyle.configurationFingerprint,
                       AnyImmersiveMapMapStyle(mapStyle).configurationFingerprint)

        let runtime = MapStyleRuntime(settings: settings)
        XCTAssertEqual(runtime.style.cacheFingerprint, 77)
        XCTAssertEqual(runtime.styleID, AnyImmersiveMapMapStyle.genericStyleID)
        XCTAssertEqual(runtime.readFacts(layerName: "poi", properties: ["title": .string("Cafe")],
                                         tile: Tile(x: 0, y: 0, z: 14), geometryType: .point).label?.name,
                       "Cafe")
    }

    func testChangingOnlyMapStyleIsAStyleChangeNotATileSourceChange() {
        let oldSettings = ImmersiveMapSettings.default
            .tileArchive(URL(string: "https://example.com/planet.pmtiles")!)
            .mapStyle(VectorTileMapStyle(style: BasicVectorTileStyle(cacheFingerprint: 1)))
        let newSettings = ImmersiveMapSettings.default
            .tileArchive(URL(string: "https://example.com/planet.pmtiles")!)
            .mapStyle(VectorTileMapStyle(style: BasicVectorTileStyle(cacheFingerprint: 2)))

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.changedDomains, [.style])
        XCTAssertEqual(plan.actions, [.invalidateCaches, .rebuildPreparedData, .rebuildGPUResources, .recreateRenderer])
    }

    func testChangingOnlyTheArchiveIsATileChange() {
        let oldSettings = ImmersiveMapSettings.default
            .tileArchive(URL(string: "https://example.com/api/v1/map/planet.pmtiles")!)
            .mapStyle(VectorTileMapStyle(style: BasicVectorTileStyle(cacheFingerprint: 1)))
        let newSettings = ImmersiveMapSettings.default
            .tileArchive(URL(string: "https://example.com/api/v2/map/planet.pmtiles")!)
            .mapStyle(VectorTileMapStyle(style: BasicVectorTileStyle(cacheFingerprint: 1)))

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.changedDomains, [.tiles])
        XCTAssertEqual(plan.actions, [.invalidateCaches, .recreateRenderer])
    }
}

/// A reading of a schema whose labels carry their text in `title`.
private struct TitledTileSchema: ImmersiveMapTileSchema {
    let cacheFingerprint: UInt32 = 1

    func read(_ feature: ImmersiveMapFeature) -> ImmersiveMapFeatureFacts {
        .labelled(ImmersiveMapLabelFacts(name: feature.properties.string("title")))
    }
}
