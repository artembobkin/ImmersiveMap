// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import MvtTestSupport
import XCTest

/// Settings changed on an open map reach the tile store without the
/// renderer made anew: where what a prepared tile holds has changed, the
/// tiles on screen stay and are asked for again, and where only how the
/// tiles are loaded has changed, they stay as they are.
final class TileRenderStoreReconfigureTests: XCTestCase {
    private static let tile = Tile(x: 0, y: 0, z: 1)

    func testAChangeOfWhatATileHoldsAsksForTheResidentTilesAgain() async throws {
        let settings = FixtureTiles.tilelessSettings()
        let store = try await makeStore(settings: settings)
        XCTAssertEqual(store.requestTiles([Self.tile]).requestedTilesCount, 0)

        // The labels' language is baked by the parser.
        var changed = settings
        changed.labels.language = ImmersiveMapSettings.LabelLanguage("de")
        await MainActor.run {
            store.reconfigure(styleRuntime: MapStyleRuntime(settings: changed), config: changed)
        }
        let request = store.requestTiles([Self.tile])
        XCTAssertEqual(request.readyTilesCount, 1, "The tile on screen stays and draws")
        XCTAssertEqual(request.requestedTilesCount, 1, "And is prepared again behind it")
        XCTAssertTrue(store.isResident(Self.tile))
        store.cancelLoading()
    }

    func testAChangeOfHowTheTilesAreLoadedLeavesThemAsTheyAre() async throws {
        let settings = FixtureTiles.tilelessSettings()
        let store = try await makeStore(settings: settings)
        let version = store.cacheContentVersion

        var changed = settings
        changed.tiles.network.maxConcurrentFetches += 1
        changed.tiles.cache.preparedDiskCacheSizeInBytes += 1024
        await MainActor.run {
            store.reconfigure(styleRuntime: MapStyleRuntime(settings: changed), config: changed)
        }
        XCTAssertEqual(store.requestTiles([Self.tile]).requestedTilesCount, 0)
        XCTAssertNotEqual(store.cacheContentVersion, version, "The demand pass runs again, for the new loader")

        // The same settings again are nothing to do.
        let settled = store.cacheContentVersion
        await MainActor.run {
            store.reconfigure(styleRuntime: MapStyleRuntime(settings: changed), config: changed)
        }
        XCTAssertEqual(store.cacheContentVersion, settled)
        store.cancelLoading()
    }

    private func makeStore(settings: ImmersiveMapSettings) async throws -> TileRenderStore {
        let device = try MetalTestEnvironment.requireDevice()
        let store = TileRenderStore(styleRuntime: MapStyleRuntime(settings: settings),
                                    metalDevice: device,
                                    textLayout: TextLayout(source: ImmersiveMapTextGlyphs.system.makeSource()),
                                    config: settings,
                                    tileTraceRecorder: TileTraceRecorder(),
                                    tileLoadingStatusReporter: nil)
        let data = VectorTileFixture.layerTile(layerName: "pois", features: [])
        let loaded = await store.parseTile(tile: Self.tile, data: data)
        XCTAssertTrue(loaded, "The fixture tile must parse")
        return store
    }
}
