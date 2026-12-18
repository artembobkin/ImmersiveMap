// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

final class TileSourceAndStyleSettingsTests: XCTestCase {
    func testArchiveAndMapStyleConfigureSourceAndStyleSeparately() {
        let style = ProtomapsBasemapTheme.day.labels { labels in
            labels.town.haloEm = 0.125
        }

        let settings = ImmersiveMapSettings.day
            .tileArchive(URL(string: "https://tiles.example.com/planet.pmtiles")!)
            .mapStyle(ProtomapsBasemapMapStyle(theme: style))

        XCTAssertEqual(settings.tiles.network.tileArchiveURL,
                       URL(string: "https://tiles.example.com/planet.pmtiles"))
        XCTAssertEqual(settings.mapStyle.configurationFingerprint,
                       AnyImmersiveMapMapStyle(ProtomapsBasemapMapStyle(theme: style)).configurationFingerprint)
        XCTAssertNil(settings.tiles.coverage.maximumZoomLevel, "The archive's own depth")
    }

    func testTheDaysFilePointsAtTheHostedService() {
        let network = ImmersiveMapSettings.day.tiles.network

        guard case .tileURLTemplate(let template, _) = network.tileSource else {
            return XCTFail("The day's tiles come by address")
        }
        XCTAssertEqual(template, ImmersiveMapTilesService.tileURLTemplate)
        XCTAssertNil(network.tileArchiveURL, "The tiles come by address, not out of the archive")
        XCTAssertTrue(network.tileRequestHeaders.isEmpty)
        XCTAssertEqual(ImmersiveMapTilesService.tileArchiveURL.pathExtension, "pmtiles", "The archive stays readable")
    }

    func testTheStyleFilesTakeTheBuildingsFromTheHostedService() {
        let hosted = ImmersiveMapBuildingTileSource.tileURLTemplate(ImmersiveMapTilesService.buildingTileURLTemplate)

        XCTAssertEqual(ImmersiveMapSettings.day.buildingTiles.source, hosted)
        XCTAssertEqual(ImmersiveMapSettings.night.buildingTiles.source, hosted)
        XCTAssertNil(ImmersiveMapSettings.day.buildingTiles(nil).buildingTiles.source, "nil leaves the buildings out")
    }

    /// An app that names an archive, whichever way, reads that archive.
    func testAnArchiveNamedAnyWayIsTheSource() {
        let url = URL(string: "https://tiles.example.com/planet.pmtiles")!
        typealias Network = ImmersiveMapSettings.TileSettings.NetworkSettings
        let network = Network(maxConcurrentFetches: 5,
                              pendingRequestQueueCapacity: 50,
                              tileArchiveURL: url,
                              tileRequestHeaders: [:])
        XCTAssertEqual(network.tileSource, .archive(url))
        XCTAssertEqual(network.tileArchiveURL, url)

        let hosted = ImmersiveMapSettings.day.tileArchive(ImmersiveMapTilesService.tileArchiveURL)
        XCTAssertEqual(hosted.tiles.network.tileSource, .archive(ImmersiveMapTilesService.tileArchiveURL),
                       "The hosted archive by its URL is read as an archive")
    }

    func testTilesByAddressAreTheSourceAndStateTheirDepth() {
        let settings = ImmersiveMapSettings.day
            .tileURLTemplate("https://tiles.example.com/{z}/{x}/{y}.mvt", maximumZoom: 12, headers: ["X-Client": "demo"])

        XCTAssertEqual(settings.tiles.network.tileSource,
                       .tileURLTemplate("https://tiles.example.com/{z}/{x}/{y}.mvt", maximumZoom: 12))
        XCTAssertEqual(settings.tiles.network.tileRequestHeaders, ["X-Client": "demo"])
        XCTAssertEqual(settings.resolvingArchiveDepth().tiles.coverage.resolvedMaximumZoomLevel, 12,
                       "No header to read: the depth is the one given")
    }

    /// Each source's prepared tiles are its own, and an archive's are where
    /// they were before there were addresses.
    func testEachSourceHasACacheOfItsOwn() {
        func revision(_ settings: ImmersiveMapSettings) -> UInt64 {
            PreparedTileCacheIdentity.tileSourceRevision(for: settings.tiles.network)
        }
        let hosted = ImmersiveMapSettings.day
        let revisions = [hosted,
                         hosted.tileArchive(ImmersiveMapTilesService.tileArchiveURL),
                         hosted.tileURLTemplate("https://tiles.example.com/a/{z}/{x}/{y}.mvt", maximumZoom: 14),
                         hosted.tileURLTemplate("https://tiles.example.com/b/{z}/{x}/{y}.mvt", maximumZoom: 14)].map(revision)
        XCTAssertEqual(Set(revisions).count, revisions.count)

        var archive = StableFNV1aHasher()
        archive.combine("https://tiles.example.com/planet.pmtiles")
        XCTAssertEqual(revision(hosted.tileArchive(URL(string: "https://tiles.example.com/planet.pmtiles")!)), archive.finalize())
    }

    /// A recolour is the palette's: the open map draws the new colours
    /// from the tiles it has, the renderer and the prepared tiles stay.
    func testMapStyleRecolourAppliesLive() {
        let oldSettings = ImmersiveMapSettings.day
            .mapStyle(ProtomapsBasemapMapStyle(theme: .day))
        let newSettings = ImmersiveMapSettings.day
            .mapStyle(ProtomapsBasemapMapStyle(theme: .day.layers { layers in
                layers.water = [0.12, 0.34, 0.56, 1.0]
                layers.land = [0.9, 0.9, 0.8, 1.0]
            }))
        XCTAssertNotEqual(oldSettings.mapStyle, newSettings.mapStyle)

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.changedDomains, [.style])
        XCTAssertEqual(plan.actions, [.liveApply])
        XCTAssertFalse(plan.requiresRendererRecreation)
    }

    /// A colour that turns translucent changes how the tiles are drawn
    /// (the passes are chosen by it), so the tiles are prepared again.
    func testMapStyleColourTurningTranslucentRebuildsPreparedData() {
        let oldSettings = ImmersiveMapSettings.day
            .mapStyle(ProtomapsBasemapMapStyle(theme: .day))
        let newSettings = ImmersiveMapSettings.day
            .mapStyle(ProtomapsBasemapMapStyle(theme: .day.layers { layers in
                layers.water = [0.12, 0.34, 0.56, 0.5]
            }))

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.changedDomains, [.style])
        XCTAssertEqual(plan.actions, [.invalidateCaches, .rebuildPreparedData])
        XCTAssertFalse(plan.requiresRendererRecreation)
    }

    /// The labels' colours are the palette's too: a recolour of a name
    /// applies live, and only its size or weight prepares the tiles again.
    func testMapStyleLabelColourAppliesLiveAndItsSizeRebuilds() {
        let oldSettings = ImmersiveMapSettings.day
            .mapStyle(ProtomapsBasemapMapStyle(theme: .day))
        let recoloured = ImmersiveMapSettings.day
            .mapStyle(ProtomapsBasemapMapStyle(theme: .day.labels { labels in
                labels.city.fillColor = [1, 0, 0]
            }))
        let resized = ImmersiveMapSettings.day
            .mapStyle(ProtomapsBasemapMapStyle(theme: .day.labels { labels in
                labels.city.sizePoints += 2
            }))

        XCTAssertEqual(ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: recoloured).actions,
                       [.liveApply])
        let resizedPlan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: resized)
        XCTAssertFalse(resizedPlan.requiresRendererRecreation)
        XCTAssertTrue(resizedPlan.actions.contains(.rebuildPreparedData))
    }

    /// The overview is laid into the tiles by the load pipeline and baked
    /// into the prepared tiles: switching it makes the pipeline again and
    /// prepares the tiles anew, behind the ones on screen.
    func testOverviewTilesChangeRebuildsThePipelineAndThePreparedData() {
        let oldSettings = ImmersiveMapSettings.day
        XCTAssertTrue(oldSettings.tiles.overview.isEnabled, "The overview is on by default")
        let newSettings = oldSettings.overviewTiles(isEnabled: false)

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.changedDomains, [.tiles, .attribution],
                       "The overview's credit leaves the badge with the overview")
        XCTAssertEqual(plan.actions, [.invalidateCaches, .rebuildPreparedData, .liveApply])
        XCTAssertFalse(plan.requiresRendererRecreation)
    }
}
