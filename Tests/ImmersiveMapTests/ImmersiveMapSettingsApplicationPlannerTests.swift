// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

final class ImmersiveMapSettingsApplicationPlannerTests: XCTestCase {
    /// The archive client, the disk cache and the memory budget are built
    /// with the renderer. The map's own tiles do not depend on the models,
    /// so no cache is invalidated and nothing is prepared again.
    func testModelArchiveChangeRecreatesTheRendererAndKeepsTheTiles() {
        let oldSettings = ImmersiveMapSettings.default
        let newSettings = oldSettings.modelArchive(URL(string: "https://tiles.example.com/models.pmtiles")!)

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.changedDomains, [.modelArchive])
        XCTAssertEqual(plan.actions, [.recreateRenderer])

        var resized = newSettings
        resized.modelArchive.memoryBudgetInBytes = 32 * 1_024 * 1_024
        XCTAssertEqual(ImmersiveMapSettingsApplicationPlanner.makePlan(from: newSettings, to: resized).actions,
                       [.recreateRenderer])
        XCTAssertTrue(ImmersiveMapSettingsApplicationPlanner.makePlan(from: newSettings, to: newSettings).actions.isEmpty)
    }

    /// The modifier names the source alone and keeps how the models load
    /// and draw, set before it or after.
    func testModelArchiveModifierKeepsTheBudgets() {
        let settings = ImmersiveMapSettings.default
            .modelArchiveSettings(.init(archiveURL: URL(string: "https://tiles.example.com/a.pmtiles")!,
                                        memoryBudgetInBytes: 1_000,
                                        diskCacheSizeInBytes: 2_000))
            .modelArchive(URL(string: "https://tiles.example.com/b.pmtiles")!, headers: ["Authorization": "Bearer x"])

        XCTAssertEqual(settings.modelArchive.archiveURL?.lastPathComponent, "b.pmtiles")
        XCTAssertEqual(settings.modelArchive.requestHeaders, ["Authorization": "Bearer x"])
        XCTAssertEqual(settings.modelArchive.memoryBudgetInBytes, 1_000)
        XCTAssertEqual(settings.modelArchive.diskCacheSizeInBytes, 2_000)
        XCTAssertEqual(ImmersiveMapSettings.default.modelArchive.archiveURL, ImmersiveMapTilesService.modelArchiveURL,
                       "The hosted models by default")
        XCTAssertNil(settings.modelArchive(nil).modelArchive.archiveURL, "nil turns them off")

        let tunedFirst = ImmersiveMapSettings.default
            .modelArchiveSettings(depthBias: 0.02, minimumZoom: 15)
            .modelArchive(URL(string: "https://tiles.example.com/b.pmtiles")!)
        XCTAssertEqual(tunedFirst.modelArchive.depthBias, 0.02, "Tuned before the source is named")
        XCTAssertEqual(tunedFirst.modelArchive.minimumZoom, 15)
        XCTAssertEqual(ImmersiveMapSettings.default.modelArchive(nil).modelArchive(ImmersiveMapTilesService.modelArchiveURL).modelArchive,
                       ImmersiveMapSettings.ModelArchiveSettings(),
                       "Pointing back at the hosted archive turns them on with the default budgets")
    }


    /// Hiding the controls hides views over the map: nothing is rebuilt,
    /// and the debug panel stays enabled with what was dragged in it.
    func testHidingTheControlsIsLiveApplied() {
        let shown = ImmersiveMapSettings.default.debugPanel()
        XCTAssertFalse(shown.controls.isHidden, "Shown by default")
        let hidden = shown.controlsHidden()
        XCTAssertTrue(hidden.debug.enableDebugPanel)
        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: shown, to: hidden)
        XCTAssertEqual(plan.changedDomains, [.controls])
        XCTAssertEqual(plan.actions, [.liveApply])
    }

    func testSceneLightDirectionChangeIsLiveApplied() {
        let oldSettings = ImmersiveMapSettings.default
        let newSettings = oldSettings.sceneLight(direction: SIMD3<Float>(0.5, -0.3, 1.0))

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.changedDomains, [.scene])
        XCTAssertEqual(plan.actions, [.liveApply])
        XCTAssertFalse(plan.requiresRendererRecreation)
    }

    func testShadowSettingsChangeIsLiveApplied() {
        let oldSettings = ImmersiveMapSettings.default
        var newSettings = oldSettings.shadows(isEnabled: false)
        newSettings.scene.shadows.mapResolution = 512

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.changedDomains, [.scene])
        XCTAssertEqual(plan.actions, [.liveApply])
        XCTAssertFalse(plan.requiresRendererRecreation)
    }

    /// The atmosphere is a per-frame uniform: switching it, or recolouring
    /// it, must not recreate the renderer.
    func testAtmosphereSettingsChangeIsLiveApplied() {
        let oldSettings = ImmersiveMapSettings.default
        var newSettings = oldSettings.atmosphere(isEnabled: false)
        newSettings.scene.atmosphere.color = SIMD3<Float>(1, 0.8, 0.6)

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.changedDomains, [.scene])
        XCTAssertEqual(plan.actions, [.liveApply])
        XCTAssertFalse(plan.requiresRendererRecreation)
    }

    func testPostProcessingFXAAChangeIsLiveApplied() {
        let oldSettings = ImmersiveMapSettings.default
        let newSettings = oldSettings.fxaa(isEnabled: true)

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.changedDomains, [.postProcessing])
        XCTAssertEqual(plan.actions, [.liveApply])
        XCTAssertFalse(plan.requiresRendererRecreation)
    }

    func testDebugPanelEnabledChangeRecreatesRendererForTileStatusInstrumentation() {
        let oldSettings = ImmersiveMapSettings.default
        let newSettings = oldSettings.debugPanel()

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.changedDomains, [.debug])
        XCTAssertEqual(plan.actions, [.recreateRenderer])
        XCTAssertTrue(plan.requiresRendererRecreation)
    }

    /// Whether the labels show is read every frame: the tiles keep their
    /// text and the renderer stays.
    func testLabelsEnabledChangeAppliesLive() {
        let oldSettings = ImmersiveMapSettings.default
        let newSettings = oldSettings.labels(isEnabled: false)

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.changedDomains, [.labels])
        XCTAssertEqual(plan.actions, [.liveApply])
        XCTAssertFalse(plan.requiresRendererRecreation)
    }

    /// Without `isPrepared` the parser bakes no text, so it is a
    /// prepared-data change like every other label field: caches go,
    /// tiles re-prepare, the renderer is rebuilt.
    func testLabelsPreparedChangeRebuildsPreparedData() {
        let oldSettings = ImmersiveMapSettings.default
        let newSettings = oldSettings.labels(isPrepared: false)

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.changedDomains, [.labels])
        XCTAssertEqual(plan.actions, [.invalidateCaches, .rebuildPreparedData, .recreateRenderer])
        XCTAssertTrue(plan.requiresRendererRecreation)
    }

    /// A change of both in one update is the heavier of the two.
    func testLabelsEnabledChangeBesideAnotherLabelFieldRebuildsPreparedData() {
        let oldSettings = ImmersiveMapSettings.default
        let newSettings = oldSettings.labels(isEnabled: false, isPrepared: false)

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.actions, [.invalidateCaches, .rebuildPreparedData, .recreateRenderer])
    }

    func testLabelFallbackPolicyChangeRebuildsPreparedData() {
        let oldSettings = ImmersiveMapSettings.default
        var newSettings = oldSettings
        newSettings.labels.fallbackPolicy = .localFirst

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.changedDomains, [.labels])
        XCTAssertEqual(plan.actions, [.invalidateCaches, .rebuildPreparedData, .recreateRenderer])
        XCTAssertTrue(plan.requiresRendererRecreation)
    }

    /// The sample count is baked into every pipeline state, so switching
    /// MSAA rebuilds the GPU resources and the renderer, unlike FXAA.
    func testMultisampleCountChangeRecreatesTheRenderer() {
        let oldSettings = ImmersiveMapSettings.default
        let newSettings = oldSettings.msaa()

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.changedDomains, [.postProcessing])
        XCTAssertEqual(plan.actions, [.rebuildGPUResources, .recreateRenderer])
        XCTAssertTrue(plan.requiresRendererRecreation)
        XCTAssertEqual(newSettings.postProcessing.multisampleCount, 4)
        XCTAssertEqual(newSettings.msaa(isEnabled: false).postProcessing.multisampleCount, 1)
    }

    /// The globe switch is a per-frame input of the presentation resolver:
    /// no tile is prepared differently, so it applies live.
    func testGlobeEnabledChangeIsLiveApplied() {
        let oldSettings = ImmersiveMapSettings.default
        let newSettings = oldSettings.globe(isEnabled: false)

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.changedDomains, [.presentation])
        XCTAssertEqual(plan.actions, [.liveApply])
        XCTAssertFalse(plan.requiresRendererRecreation)
    }

    func testMapStyleLabelPaletteChangeRebuildsPreparedData() {
        let oldSettings = ImmersiveMapSettings.default
            .mapStyle(ProtomapsBasemapMapStyle(theme: .default))
        let newSettings = ImmersiveMapSettings.default
            .mapStyle(ProtomapsBasemapMapStyle(theme: .default.labels { labels in
                labels.town.haloEm = 0.11
            }))

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.changedDomains, [.style])
        XCTAssertEqual(plan.actions, [.invalidateCaches, .rebuildPreparedData, .rebuildGPUResources, .recreateRenderer])
        XCTAssertTrue(plan.requiresRendererRecreation)
    }

    /// The depth bias of the models is a curve over the zoom whose every
    /// stop is kept within its range, and a stop that is not a number
    /// draws the models where they stand.
    func testTheModelDepthBiasIsKeptWithinItsRange() {
        typealias Archive = ImmersiveMapSettings.ModelArchiveSettings
        let url = URL(string: "https://tiles.example.com/models.pmtiles")!

        XCTAssertEqual(Archive(archiveURL: url).depthBias, Archive.defaultDepthBias)
        XCTAssertEqual(Archive(archiveURL: url, depthBias: -1).depthBias, 0)
        XCTAssertEqual(Archive(archiveURL: url, depthBias: 3).depthBias, ImmersiveMapZoomCurve(Archive.maximumDepthBias))
        XCTAssertEqual(Archive(archiveURL: url, depthBias: [12: .nan, 16: 9]).depthBias,
                       [12: 0, 16: Archive.maximumDepthBias])
        var archive = Archive(archiveURL: url)
        archive.depthBias = 9
        XCTAssertEqual(archive.depthBias, ImmersiveMapZoomCurve(Archive.maximumDepthBias))

        let kept = ImmersiveMapSettings.default.modelArchive(url).modelArchiveSettings(depthBias: 0.02).modelArchive(url)
        XCTAssertEqual(kept.modelArchive.depthBias, 0.02, "pointing at an archive again keeps the bias set")
    }

    /// The default bias is there at the models' zoom and down to a trace
    /// from zoom 15.5, read at the camera's zoom.
    func testTheDefaultModelDepthBiasFallsByZoom15AndAHalf() {
        let archive = ImmersiveMapSettings.ModelArchiveSettings(archiveURL: URL(string: "https://tiles.example.com/models.pmtiles")!)
        XCTAssertEqual(archive.depthBias(atZoom: 13), 0.05)
        XCTAssertEqual(archive.depthBias(atZoom: 14), 0.05)
        XCTAssertEqual(archive.depthBias(atZoom: 15.5), 0.01)
        XCTAssertEqual(archive.depthBias(atZoom: 18), 0.01)
        XCTAssertGreaterThan(archive.depthBias(atZoom: 14.75), 0.01)
        XCTAssertLessThan(archive.depthBias(atZoom: 14.75), 0.05)
    }

    /// A change of the bias alone applies live: the archive client and the
    /// caches it would rebuild the renderer for are untouched.
    func testAChangeOfTheModelDepthBiasAloneAppliesLive() {
        let url = URL(string: "https://tiles.example.com/models.pmtiles")!
        let oldSettings = ImmersiveMapSettings.default.modelArchive(url)
        let newSettings = oldSettings.modelArchiveSettings(depthBias: [14: 0.1, 16: 0])
        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)
        XCTAssertEqual(plan.changedDomains, [.modelArchive])
        XCTAssertEqual(plan.actions, [.liveApply])
        XCTAssertFalse(plan.requiresRendererRecreation)
    }
}
