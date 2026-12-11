// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

final class TileSourceAndStyleSettingsTests: XCTestCase {
    func testArchiveAndMapStyleConfigureSourceAndStyleSeparately() {
        let style = ProtomapsBasemapTheme.default.labels { labels in
            labels.town.haloEm = 0.125
        }

        let settings = ImmersiveMapSettings.default
            .tileArchive(URL(string: "https://tiles.example.com/planet.pmtiles")!)
            .mapStyle(ProtomapsBasemapMapStyle(theme: style))

        XCTAssertEqual(settings.tiles.network.tileArchiveURL,
                       URL(string: "https://tiles.example.com/planet.pmtiles"))
        XCTAssertEqual(settings.mapStyle.configurationFingerprint,
                       AnyImmersiveMapMapStyle(ProtomapsBasemapMapStyle(theme: style)).configurationFingerprint)
        XCTAssertNil(settings.tiles.coverage.maximumZoomLevel, "The archive's own depth")
    }

    func testDefaultSettingsPointAtTheHostedService() {
        let network = ImmersiveMapSettings.default.tiles.network

        XCTAssertEqual(network.tileSource, .hosted)
        XCTAssertNil(network.tileArchiveURL, "The tiles come by address, not out of the archive")
        XCTAssertTrue(network.tileRequestHeaders.isEmpty)
        XCTAssertEqual(ImmersiveMapTilesService.tileArchiveURL.pathExtension, "pmtiles", "The archive stays readable")
    }

    /// An app that names an archive, whichever way, reads that archive.
    func testAnArchiveNamedAnyWayIsTheSource() {
        let url = URL(string: "https://tiles.example.com/planet.pmtiles")!
        typealias Network = ImmersiveMapSettings.TileSettings.NetworkSettings
        XCTAssertEqual(Network(maxConcurrentFetches: 5, pendingRequestQueueCapacity: 50, tileArchiveURL: url).tileSource, .archive(url))

        var network = Network(maxConcurrentFetches: 5, pendingRequestQueueCapacity: 50)
        XCTAssertEqual(network.tileSource, .hosted)
        network.tileArchiveURL = url
        XCTAssertEqual(network.tileSource, .archive(url))

        let hosted = ImmersiveMapSettings.default.tileArchive(ImmersiveMapTilesService.tileArchiveURL)
        XCTAssertEqual(hosted.tiles.network.tileSource, .archive(ImmersiveMapTilesService.tileArchiveURL),
                       "The hosted archive by its URL is read as an archive")
    }

    func testTilesByAddressAreTheSourceAndStateTheirDepth() {
        let settings = ImmersiveMapSettings.default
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
        let hosted = ImmersiveMapSettings.default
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
        let oldSettings = ImmersiveMapSettings.default
            .mapStyle(ProtomapsBasemapMapStyle(theme: .default))
        let newSettings = ImmersiveMapSettings.default
            .mapStyle(ProtomapsBasemapMapStyle(theme: .default.layers { layers in
                layers.water = SIMD4<Float>(0.12, 0.34, 0.56, 1.0)
                layers.land = SIMD4<Float>(0.9, 0.9, 0.8, 1.0)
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
        let oldSettings = ImmersiveMapSettings.default
            .mapStyle(ProtomapsBasemapMapStyle(theme: .default))
        let newSettings = ImmersiveMapSettings.default
            .mapStyle(ProtomapsBasemapMapStyle(theme: .default.layers { layers in
                layers.water = SIMD4<Float>(0.12, 0.34, 0.56, 0.5)
            }))

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.changedDomains, [.style])
        XCTAssertEqual(plan.actions, [.invalidateCaches, .rebuildPreparedData, .rebuildGPUResources, .recreateRenderer])
        XCTAssertTrue(plan.requiresRendererRecreation)
    }

    /// The labels' colours are the palette's too: a recolour of a name
    /// applies live, and only its size or weight prepares the tiles again.
    func testMapStyleLabelColourAppliesLiveAndItsSizeRebuilds() {
        let oldSettings = ImmersiveMapSettings.default
            .mapStyle(ProtomapsBasemapMapStyle(theme: .default))
        let recoloured = ImmersiveMapSettings.default
            .mapStyle(ProtomapsBasemapMapStyle(theme: .default.labels { labels in
                labels.city.fillColor = SIMD3<Float>(1, 0, 0)
            }))
        let resized = ImmersiveMapSettings.default
            .mapStyle(ProtomapsBasemapMapStyle(theme: .default.labels { labels in
                labels.city.sizePoints += 2
            }))

        XCTAssertEqual(ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: recoloured).actions,
                       [.liveApply])
        let resizedPlan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: resized)
        XCTAssertTrue(resizedPlan.requiresRendererRecreation)
        XCTAssertTrue(resizedPlan.actions.contains(.rebuildPreparedData))
    }

    /// The overview is laid into the tiles by the load pipeline, built with
    /// the renderer, and baked into the prepared tiles: switching it
    /// rebuilds both.
    func testOverviewTilesChangeRebuildsThePipelineAndThePreparedData() {
        let oldSettings = ImmersiveMapSettings.default
        XCTAssertTrue(oldSettings.tiles.overview.isEnabled, "The overview is on by default")
        let newSettings = oldSettings.overviewTiles(isEnabled: false)

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.changedDomains, [.tiles, .attribution],
                       "The overview's credit leaves the badge with the overview")
        XCTAssertEqual(plan.actions, [.invalidateCaches, .rebuildPreparedData, .recreateRenderer, .liveApply])
        XCTAssertTrue(plan.requiresRendererRecreation)
    }
}
