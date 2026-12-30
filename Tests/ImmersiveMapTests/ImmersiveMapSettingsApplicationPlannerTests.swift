// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

final class ImmersiveMapSettingsApplicationPlannerTests: XCTestCase {
    /// Another archive or other budgets are another store of the models,
    /// made in place. The map's own tiles do not depend on the models, so
    /// no cache is invalidated and nothing is prepared again.
    func testModelArchiveChangeAppliesInPlaceAndKeepsTheTiles() {
        let oldSettings = ImmersiveMapSettings.day
        let newSettings = oldSettings.modelArchive(URL(string: "https://tiles.example.com/models.pmtiles")!)

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.changedDomains, [.modelArchive])
        XCTAssertEqual(plan.actions, [.liveApply])

        var resized = newSettings
        resized.modelArchive.memoryBudgetInBytes = 32 * 1_024 * 1_024
        XCTAssertEqual(ImmersiveMapSettingsApplicationPlanner.makePlan(from: newSettings, to: resized).actions,
                       [.liveApply])
        XCTAssertTrue(ImmersiveMapSettingsApplicationPlanner.makePlan(from: newSettings, to: newSettings).actions.isEmpty)
    }

    /// The modifier names the source alone and keeps how the models load
    /// and draw, set before it or after.
    func testModelArchiveModifierKeepsTheBudgets() {
        let settings = ImmersiveMapSettings.day
            .modelArchiveSettings(changed(ImmersiveMapSettings.day.modelArchive) {
                $0.tileURLTemplate = nil
                $0.archiveURL = URL(string: "https://tiles.example.com/a.pmtiles")!
                $0.memoryBudgetInBytes = 1_000
                $0.diskCacheSizeInBytes = 2_000
            })
            .modelArchive(URL(string: "https://tiles.example.com/b.pmtiles")!, headers: ["Authorization": "Bearer x"])

        XCTAssertEqual(settings.modelArchive.archiveURL?.lastPathComponent, "b.pmtiles")
        XCTAssertEqual(settings.modelArchive.requestHeaders, ["Authorization": "Bearer x"])
        XCTAssertEqual(settings.modelArchive.memoryBudgetInBytes, 1_000)
        XCTAssertEqual(settings.modelArchive.diskCacheSizeInBytes, 2_000)
        for file in [ImmersiveMapSettings.day, .night] {
            XCTAssertEqual(file.modelArchive.tileURLTemplate, ImmersiveMapTilesService.modelTileURLTemplate,
                           "The engine's files name the hosted models")
            XCTAssertNil(file.modelArchive.archiveURL)
        }

        let tunedFirst = ImmersiveMapSettings.day
            .modelArchiveSettings(depthBias: 0.02, minimumZoom: 15)
            .modelArchive(URL(string: "https://tiles.example.com/b.pmtiles")!)
        XCTAssertEqual(tunedFirst.modelArchive.depthBias, 0.02, "Tuned before the source is named")
        XCTAssertEqual(tunedFirst.modelArchive.minimumZoom, 15)
        XCTAssertEqual(ImmersiveMapSettings.day.modelArchive(nil)
                           .modelTileURLTemplate(ImmersiveMapTilesService.modelTileURLTemplate).modelArchive,
                       ImmersiveMapSettings.day.modelArchive,
                       "Pointing back at the hosted tiles turns them on with the file's budgets")
    }

    /// Each modifier of the models' source leaves the one it names alone.
    func testTheModelSourceModifiersReplaceEachOther() {
        let template = "https://tiles.example.com/models/{z}/{x}/{y}.tile"
        let url = URL(string: "https://tiles.example.com/models.pmtiles")!

        let archived = ImmersiveMapSettings.day.modelArchive(url).modelArchive
        XCTAssertEqual(archived.archiveURL, url)
        XCTAssertNil(archived.tileURLTemplate)

        let addressed = ImmersiveMapSettings.day.modelArchive(url)
            .modelTileURLTemplate(template, headers: ["Authorization": "Bearer x"]).modelArchive
        XCTAssertEqual(addressed.tileURLTemplate, template)
        XCTAssertNil(addressed.archiveURL)
        XCTAssertEqual(addressed.requestHeaders, ["Authorization": "Bearer x"])

        for settings in [ImmersiveMapSettings.day, .day.modelArchive(url)] {
            let none = settings.modelArchive(nil).modelArchive
            XCTAssertNil(none.tileURLTemplate)
            XCTAssertNil(none.archiveURL)
            XCTAssertFalse(none.hasSource)
        }
    }

    /// Another address, or other headers for it, is another store of the
    /// models. A change of how they draw alone is not.
    func testTheModelStoreFollowsTheTemplateAndTheHeaders() {
        let old = ImmersiveMapSettings.day
        let template = "https://tiles.example.com/models/{z}/{x}/{y}.tile"
        let moved = old.modelTileURLTemplate(template)
        let signed = old.modelTileURLTemplate(ImmersiveMapTilesService.modelTileURLTemplate, headers: ["X-Key": "1"])
        for new in [moved, signed] {
            XCTAssertNotEqual(old.modelArchive.withDrawing(of: new.modelArchive), new.modelArchive)
            let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: old, to: new)
            XCTAssertEqual(plan.changedDomains, [.modelArchive])
            XCTAssertEqual(plan.actions, [.liveApply])
        }
        let redrawn = old.modelArchiveSettings(depthBias: 0.02, minimumZoom: 15)
        XCTAssertEqual(old.modelArchive.withDrawing(of: redrawn.modelArchive), redrawn.modelArchive)
    }

    /// Hiding the controls hides views over the map: nothing is rebuilt,
    /// and the debug panel stays enabled with what was dragged in it.
    func testHidingTheControlsIsLiveApplied() {
        let shown = ImmersiveMapSettings.day.debugPanel()
        XCTAssertFalse(shown.controls.isHidden, "Shown by default")
        let hidden = shown.controlsHidden()
        XCTAssertTrue(hidden.debug.enableDebugPanel)
        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: shown, to: hidden)
        XCTAssertEqual(plan.changedDomains, [.controls])
        XCTAssertEqual(plan.actions, [.liveApply])
    }

    func testSceneLightDirectionChangeIsLiveApplied() {
        let oldSettings = ImmersiveMapSettings.day
        let newSettings = oldSettings.sceneLight(direction: SIMD3<Float>(0.5, -0.3, 1.0))

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.changedDomains, [.scene])
        XCTAssertEqual(plan.actions, [.liveApply])
        XCTAssertFalse(plan.requiresRendererRecreation)
    }

    func testShadowSettingsChangeIsLiveApplied() {
        let oldSettings = ImmersiveMapSettings.day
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
        let oldSettings = ImmersiveMapSettings.day
        var newSettings = oldSettings.atmosphere(isEnabled: false)
        newSettings.scene.atmosphere.color = [1, 0.8, 0.6]

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.changedDomains, [.scene])
        XCTAssertEqual(plan.actions, [.liveApply])
        XCTAssertFalse(plan.requiresRendererRecreation)
    }

    func testPostProcessingFXAAChangeIsLiveApplied() {
        let oldSettings = ImmersiveMapSettings.day
        let newSettings = oldSettings.fxaa(isEnabled: !oldSettings.postProcessing.fxaaEnabled)

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.changedDomains, [.postProcessing])
        XCTAssertEqual(plan.actions, [.liveApply])
        XCTAssertFalse(plan.requiresRendererRecreation)
    }

    func testDebugPanelEnabledChangeRecreatesRendererForTileStatusInstrumentation() {
        let oldSettings = ImmersiveMapSettings.day
        let newSettings = oldSettings.debugPanel()

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.changedDomains, [.debug])
        XCTAssertEqual(plan.actions, [.recreateRenderer])
        XCTAssertTrue(plan.requiresRendererRecreation)
    }

    /// Whether the labels show is read every frame: the tiles keep their
    /// text and the renderer stays.
    func testLabelsEnabledChangeAppliesLive() {
        let oldSettings = ImmersiveMapSettings.day
        let newSettings = oldSettings.labels(isEnabled: false)

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.changedDomains, [.labels])
        XCTAssertEqual(plan.actions, [.liveApply])
        XCTAssertFalse(plan.requiresRendererRecreation)
    }

    /// Without `isPrepared` the parser bakes no text, so it is a
    /// prepared-data change: the tiles are prepared again behind the
    /// ones on screen, and the renderer stays.
    func testLabelsPreparedChangeRebuildsPreparedData() {
        let oldSettings = ImmersiveMapSettings.day
        let newSettings = oldSettings.labels(isPrepared: false)

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.changedDomains, [.labels])
        XCTAssertEqual(plan.actions, [.invalidateCaches, .rebuildPreparedData])
        XCTAssertFalse(plan.requiresRendererRecreation)
    }

    /// A change of both in one update is the heavier of the two.
    func testLabelsEnabledChangeBesideAnotherLabelFieldRebuildsPreparedData() {
        let oldSettings = ImmersiveMapSettings.day
        let newSettings = oldSettings.labels(isEnabled: false, isPrepared: false)

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.actions, [.invalidateCaches, .rebuildPreparedData])
    }

    func testLabelFallbackPolicyChangeRebuildsPreparedData() {
        let oldSettings = ImmersiveMapSettings.day
        var newSettings = oldSettings
        newSettings.labels.fallbackPolicy = .localFirst

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.changedDomains, [.labels])
        XCTAssertEqual(plan.actions, [.invalidateCaches, .rebuildPreparedData])
        XCTAssertFalse(plan.requiresRendererRecreation)
    }

    /// The sample count is baked into every pipeline state, so switching
    /// MSAA rebuilds the GPU resources and the renderer, unlike FXAA.
    func testMultisampleCountChangeRecreatesTheRenderer() {
        let oldSettings = ImmersiveMapSettings.day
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
        let oldSettings = ImmersiveMapSettings.day
        let newSettings = oldSettings.globe(isEnabled: false)

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.changedDomains, [.presentation])
        XCTAssertEqual(plan.actions, [.liveApply])
        XCTAssertFalse(plan.requiresRendererRecreation)
    }

    func testMapStyleLabelPaletteChangeRebuildsPreparedData() {
        let oldSettings = ImmersiveMapSettings.day
            .mapStyle(ProtomapsBasemapMapStyle(theme: .day))
        let newSettings = ImmersiveMapSettings.day
            .mapStyle(ProtomapsBasemapMapStyle(theme: .day.labels { labels in
                labels.town.haloEm = 0.11
            }))

        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)

        XCTAssertEqual(plan.changedDomains, [.style])
        XCTAssertEqual(plan.actions, [.invalidateCaches, .rebuildPreparedData])
        XCTAssertFalse(plan.requiresRendererRecreation)
    }

    /// The depth bias of the models is a curve over the zoom whose every
    /// stop is kept within its range, and a stop that is not a number
    /// draws the models where they stand.
    func testTheModelDepthBiasIsKeptWithinItsRange() {
        typealias Archive = ImmersiveMapSettings.ModelArchiveSettings
        let url = URL(string: "https://tiles.example.com/models.pmtiles")!

        func archive(depthBias: ImmersiveMapZoomCurve) -> Archive {
            let day = ImmersiveMapSettings.day.modelArchive
            return Archive(tileURLTemplate: nil,
                           archiveURL: url,
                           requestHeaders: day.requestHeaders,
                           memoryBudgetInBytes: day.memoryBudgetInBytes,
                           diskCacheSizeInBytes: day.diskCacheSizeInBytes,
                           depthBias: depthBias,
                           minimumZoom: day.minimumZoom)
        }
        XCTAssertEqual(archive(depthBias: -1).depthBias, 0)
        XCTAssertEqual(archive(depthBias: 3).depthBias, ImmersiveMapZoomCurve(Archive.maximumDepthBias))
        XCTAssertEqual(archive(depthBias: [12: .nan, 16: 9]).depthBias,
                       [12: 0, 16: Archive.maximumDepthBias])
        var archive = archive(depthBias: 0)
        archive.depthBias = 9
        XCTAssertEqual(archive.depthBias, ImmersiveMapZoomCurve(Archive.maximumDepthBias))

        let kept = ImmersiveMapSettings.day.modelArchive(url).modelArchiveSettings(depthBias: 0.02).modelArchive(url)
        XCTAssertEqual(kept.modelArchive.depthBias, 0.02, "pointing at an archive again keeps the bias set")
    }

    /// The building a model stands in for is not drawn, so the shipped
    /// models stand at their own depth.
    func testTheStyleFilesDrawTheModelsWhereTheyStand() {
        XCTAssertEqual(ImmersiveMapSettings.day.modelArchive.depthBias, 0)
        XCTAssertEqual(ImmersiveMapSettings.night.modelArchive.depthBias, 0)
    }

    /// A bias that is a curve is read at the camera's zoom, held past its
    /// ends.
    func testTheModelDepthBiasIsReadAtTheCamerasZoom() {
        var archive = ImmersiveMapSettings.day.modelArchive
        archive.depthBias = [14: 0.05, 15.5: 0.01]
        XCTAssertEqual(archive.depthBias(atZoom: 13), 0.05)
        XCTAssertEqual(archive.depthBias(atZoom: 14), 0.05)
        XCTAssertEqual(archive.depthBias(atZoom: 15.5), 0.01)
        XCTAssertEqual(archive.depthBias(atZoom: 18), 0.01)
        XCTAssertGreaterThan(archive.depthBias(atZoom: 14.75), 0.01)
        XCTAssertLessThan(archive.depthBias(atZoom: 14.75), 0.05)
    }

    /// A change of the bias alone applies live: the models' source and the
    /// caches it would rebuild the renderer for are untouched.
    func testAChangeOfTheModelDepthBiasAloneAppliesLive() {
        let url = URL(string: "https://tiles.example.com/models.pmtiles")!
        let oldSettings = ImmersiveMapSettings.day.modelArchive(url)
        let newSettings = oldSettings.modelArchiveSettings(depthBias: [14: 0.1, 16: 0])
        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: oldSettings, to: newSettings)
        XCTAssertEqual(plan.changedDomains, [.modelArchive])
        XCTAssertEqual(plan.actions, [.liveApply])
        XCTAssertFalse(plan.requiresRendererRecreation)
    }

    /// What the frames place and collide the labels by is read every
    /// frame, so it applies to the open map: no tile carries it.
    func testTheLabelsPlacementSettingsApplyLive() {
        var newSettings = ImmersiveMapSettings.day
        newSettings.labels.base.collisionSpacingPoints = 24
        newSettings.labels.base.fadeInSeconds = 0.5
        newSettings.labels.road.maxGlyphTurnRadians = 0.2
        newSettings.labels.road.hidesBehindBuildingsFromZoom = 14
        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: .day, to: newSettings)
        XCTAssertEqual(plan.changedDomains, [.labels])
        XCTAssertEqual(plan.actions, [.liveApply])
    }

    /// The flattening's grid and the relief's standing are what the tiles
    /// and the drawers are built of: a change of either is applied, by the
    /// renderer made anew, and never left as it was.
    func testWhatIsBuiltWithTheRendererIsNeverLeftStale() {
        var flattening = ImmersiveMapSettings.day
        flattening.tiles.groundFlattening.isEnabled.toggle()
        var relief = ImmersiveMapSettings.day
        relief.tiles.groundRelief.appearZoom += 1
        for settings in [flattening, relief] {
            let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: .day, to: settings)
            XCTAssertTrue(plan.requiresRendererRecreation)
        }
    }

    /// The buildings and the trees draw by the frame's settings, and what
    /// the parser keeps of a tile by them is prepared again behind the
    /// tiles on screen: the renderer stays.
    func testTheBuildingsAndTheTreesNeverMakeTheRendererAnew() {
        var rise = ImmersiveMapSettings.day
        rise.scene.extrusion.riseSeconds += 1
        XCTAssertEqual(ImmersiveMapSettingsApplicationPlanner.makePlan(from: .day, to: rise).actions, [.liveApply])
        var trees = ImmersiveMapSettings.day
        trees.scene.trees.isEnabled.toggle()
        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: .day, to: trees)
        XCTAssertEqual(plan.actions, [.invalidateCaches, .rebuildPreparedData])
    }

    /// The models' darkness is a uniform of the frame: a change of it, or
    /// of any other of their lighting, prepares nothing again.
    func testTheModelsLightingAppliesLive() {
        let dark = ImmersiveMapSettings.day.modelLighting(darkness: 0.4, nightTint: [0.1, 0.1, 0.1], lights: [])
        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: .day, to: dark)
        XCTAssertEqual(plan.changedDomains, [.scene])
        XCTAssertEqual(plan.actions, [.liveApply])
    }

    /// How the frames draw the relief is taken in place: its height, where
    /// it collapses, its shadows, the camera's clearance over it.
    func testHowTheReliefIsDrawnAppliesLive() {
        var newSettings = ImmersiveMapSettings.day
        newSettings.tiles.groundRelief.castsShadows.toggle()
        newSettings.tiles.groundRelief.exaggeration += 1
        newSettings.tiles.groundRelief.collapseZoom -= 1
        newSettings.tiles.groundRelief.cameraClearanceMetres += 10
        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: .day, to: newSettings)
        XCTAssertEqual(plan.actions, [.liveApply])
    }

    /// The engine asks the store only when something it is made of has
    /// changed: a colour, a fog or a camera limit is none of it.
    func testOnlyWhatTheStoreIsMadeOfReachesIt() {
        let settings = ImmersiveMapSettings.day
        var recoloured = ProtomapsBasemapTheme.day
        recoloured.layers.water = [1, 0, 1, 1]
        XCTAssertTrue(RenderPersistentContext.preparesTilesAlike(settings, settings.mapStyle(ProtomapsBasemapMapStyle(theme: recoloured))))
        var fog = settings
        fog.scene.fog.skyColor = [1, 0, 0]
        XCTAssertTrue(RenderPersistentContext.preparesTilesAlike(settings, fog))
        var language = settings
        language.labels.language = ImmersiveMapSettings.LabelLanguage("de")
        XCTAssertFalse(RenderPersistentContext.preparesTilesAlike(settings, language))
        var source = settings
        source.tiles.network.tileSource = .archive(URL(string: "https://example.com/a.pmtiles")!)
        XCTAssertFalse(RenderPersistentContext.preparesTilesAlike(settings, source))
    }
}
