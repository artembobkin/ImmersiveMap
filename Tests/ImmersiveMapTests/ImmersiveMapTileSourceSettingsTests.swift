// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
@testable import ImmersiveMapDebug
import XCTest

@MainActor
final class ImmersiveMapTileSourceSettingsTests: XCTestCase {
    @MainActor
    func testImmersiveMapViewModifiersAttachControllersAndInitialCameraPosition() {
        let pins = ImmersiveMapPinsController()
        let camera = ImmersiveMapCameraController()
        let selection = ImmersiveMapSelectionController()
        let cameraPosition = ImmersiveMapCameraPosition(latitudeDegrees: 55.7558,
                                                        longitudeDegrees: 37.6173,
                                                        zoom: 12,
                                                        bearing: .pi / 10,
                                                        pitch: .pi / 5)

        let view = ImmersiveMapView()
            .pins(pins)
            .cameraController(camera)
            .cameraPosition(cameraPosition)
            .selection(selection)

        let reflectedPins: ImmersiveMapPinsController? = reflectedObject("pinsController", in: view)
        let reflectedCamera: ImmersiveMapCameraController? = reflectedObject("cameraController", in: view)
        let reflectedSelection: ImmersiveMapSelectionController? = reflectedObject("selectionController", in: view)

        XCTAssertTrue(reflectedPins === pins)
        XCTAssertTrue(reflectedCamera === camera)
        XCTAssertTrue(reflectedSelection === selection)
        XCTAssertEqual(reflectedValue("cameraPosition", in: view), cameraPosition)
    }

    func testImmersiveMapViewCameraControllerAndUIControlsAreSeparateModifiers() {
        let camera = ImmersiveMapCameraController()
        let cameraPosition = ImmersiveMapCameraPosition(latitudeDegrees: 55.7558,
                                                        longitudeDegrees: 37.6173,
                                                        zoom: 12,
                                                        bearing: .pi / 10,
                                                        pitch: .pi / 5)

        let controlledView = ImmersiveMapView()
            .cameraController(camera)
            .cameraPosition(cameraPosition)
        let controlsView = controlledView
            .enableCameraUIControls()

        let reflectedCamera: ImmersiveMapCameraController? = reflectedObject("cameraController", in: controlledView)
        XCTAssertTrue(reflectedCamera === camera)
        XCTAssertEqual(reflectedValue("cameraPosition", in: controlledView), cameraPosition)
        XCTAssertFalse(String(describing: type(of: controlsView)).isEmpty)
    }

    func testCameraUIControlsPreserveImmersiveMapViewBuilderModifiers() throws {
        let camera = ImmersiveMapCameraController()

        let view = ImmersiveMapView()
            .cameraController(camera)
            .enableCameraUIControls()
            .debugPanel(.hud)

        let settings: ImmersiveMapSettings? = reflectedValue("settings", in: view)
        let unwrappedSettings = try XCTUnwrap(settings)
        XCTAssertTrue(unwrappedSettings.debug.enableDebugPanel)
    }

    func testDebugPanelEnablesDebugOverlaySettings() {
        let settings = ImmersiveMapSettings.day.debugPanel()

        XCTAssertTrue(settings.debug.enableDebugPanel)
    }

    func testMapStyleSettingsModifierStoresBuiltInConfiguration() {
        let style = ProtomapsBasemapTheme.day.labels { labels in
            labels.town.haloEm = 0.125
        }

        let mapStyle = ProtomapsBasemapMapStyle(theme: style)
        let settings = ImmersiveMapSettings.day
            .mapStyle(mapStyle)

        XCTAssertEqual(settings.mapStyle, AnyImmersiveMapMapStyle(mapStyle))
        XCTAssertNotEqual(settings, ImmersiveMapSettings.day)
    }

    func testMapStyleViewModifierStoresBuiltInConfiguration() throws {
        let style = ProtomapsBasemapTheme.day.labels { labels in
            labels.poi.haloEm = 0.35
        }
        let mapStyle = ProtomapsBasemapMapStyle(theme: style)

        let view = ImmersiveMapView()
            .mapStyle(mapStyle)

        let settings: ImmersiveMapSettings? = reflectedValue("settings", in: view)
        let unwrappedSettings = try XCTUnwrap(settings)
        XCTAssertEqual(unwrappedSettings.mapStyle, AnyImmersiveMapMapStyle(mapStyle))
    }

    func testTileArchiveModifierStoresArchiveURLAndHeadersInNetworkSettings() throws {
        let view = ImmersiveMapView()
            .tileArchive(URL(string: "https://tiles.com/planet.pmtiles?apiKey=xxx")!,
                         headers: ["X-Client": "demo"])

        let settings: ImmersiveMapSettings? = reflectedValue("settings", in: view)
        let unwrappedSettings = try XCTUnwrap(settings)
        XCTAssertEqual(unwrappedSettings.tiles.network.tileArchiveURL,
                       URL(string: "https://tiles.com/planet.pmtiles?apiKey=xxx"))
        XCTAssertEqual(unwrappedSettings.tiles.network.tileRequestHeaders, ["X-Client": "demo"])
    }


    func testTileCacheSettingsModifierUpdatesOnlyProvidedCacheValues() {
        var baseTiles = ImmersiveMapSettings.day.tiles
        baseTiles.network.maxConcurrentFetches = 11
        baseTiles.network.pendingRequestQueueCapacity = 27
        baseTiles.parsing.addTestBorders = true
        baseTiles.cache.clearDiskCachesOnLaunch = false
        baseTiles.cache.preparedDiskTimeToLive = 34
        baseTiles.cache.preparedDiskCacheSizeInBytes = 45

        let settings = ImmersiveMapSettings.day
            .tileSettings(baseTiles)
            .tileSettings(clearDiskCachesOnLaunch: true,
                          preparedDiskTimeToLive: 78,
                          preparedDiskCacheSizeInBytes: 89)

        XCTAssertEqual(settings.tiles.network, baseTiles.network)
        XCTAssertEqual(settings.tiles.parsing, baseTiles.parsing)
        XCTAssertEqual(settings.tiles.coverage, baseTiles.coverage)
        XCTAssertTrue(settings.tiles.cache.clearDiskCachesOnLaunch)
        XCTAssertEqual(settings.tiles.cache.preparedDiskTimeToLive, 78)
        XCTAssertEqual(settings.tiles.cache.preparedDiskCacheSizeInBytes, 89)
    }

    func testPreparedTileDiskCacheSizeModifierWritesTheCacheField() {
        let settings = ImmersiveMapSettings.day
            .preparedTileDiskCacheSize(.gigabytes(4))

        XCTAssertEqual(settings.tiles.cache.preparedDiskCacheSizeInBytes, 4_294_967_296)
        XCTAssertEqual(settings.tiles.cache.preparedDiskTimeToLive,
                       ImmersiveMapSettings.day.tiles.cache.preparedDiskTimeToLive)
    }

    func testImmersiveMapViewPreparedTileDiskCacheSizeModifierWritesTheCacheField() {
        let view = ImmersiveMapView().preparedTileDiskCacheSize(.megabytes(512))

        let settings: ImmersiveMapSettings? = reflectedValue("settings", in: view)
        XCTAssertEqual(settings?.tiles.cache.preparedDiskCacheSizeInBytes, 536_870_912)
    }

    /// A size is written in the unit that reads best, a gigabyte 1024
    /// megabytes, and a negative one is zero.
    func testAByteCountReadsInItsUnit() {
        XCTAssertEqual(ImmersiveMapByteCount.gigabytes(2).bytes, 2_147_483_648)
        XCTAssertEqual(ImmersiveMapByteCount.megabytes(1.5).bytes, 1_572_864)
        XCTAssertEqual(ImmersiveMapByteCount.kilobytes(1).bytes, 1_024)
        XCTAssertEqual(ImmersiveMapByteCount.bytes(-5).bytes, 0)
        XCTAssertEqual(ImmersiveMapByteCount.megabytes(-1).bytes, 0)
        XCTAssertLessThan(ImmersiveMapByteCount.megabytes(1_023), .gigabytes(1))
    }

    func testPinSettingsModifierUpdatesOnlyProvidedPinValues() {
        let settings = ImmersiveMapSettings.day
            .pinSettings(size: .px128,
                            sizeScale: 2.0,
                            borderWidthPx: 4.0)

        XCTAssertEqual(settings.pins.size, .px128)
        XCTAssertEqual(settings.pins.sizeScale, 2.0)
        XCTAssertEqual(settings.pins.borderWidthPx, 4.0)
        XCTAssertEqual(settings.pins.compressedScale, ImmersiveMapSettings.day.pins.compressedScale)
        XCTAssertEqual(settings.pins.groupingThreshold, ImmersiveMapSettings.day.pins.groupingThreshold)
        XCTAssertEqual(settings.pins.collisionPaddingPx, ImmersiveMapSettings.day.pins.collisionPaddingPx)
    }

    func testPinSettingsSizeSupportsLargeTextureGrid() {
        XCTAssertEqual(ImmersiveMapSettings.PinSettings.Size.px64.rawValue, 64)
        XCTAssertEqual(ImmersiveMapSettings.PinSettings.Size.px128.rawValue, 128)
        XCTAssertEqual(ImmersiveMapSettings.PinSettings.Size.px256.rawValue, 256)
        XCTAssertEqual(ImmersiveMapSettings.PinSettings.Size.px512.rawValue, 512)
        XCTAssertEqual(ImmersiveMapSettings.PinSettings.Size.px1024.rawValue, 1024)
        XCTAssertEqual(ImmersiveMapSettings.PinSettings.Size.px2048.rawValue, 2048)
    }

    func testImmersiveMapViewTileCacheSettingsModifierUpdatesOnlyProvidedCacheValues() {
        let view = ImmersiveMapView()
            .tileSettings(clearDiskCachesOnLaunch: true,
                          preparedDiskCacheSizeInBytes: 64)

        let settings: ImmersiveMapSettings? = reflectedValue("settings", in: view)

        XCTAssertTrue(settings?.tiles.cache.clearDiskCachesOnLaunch == true)
        XCTAssertEqual(settings?.tiles.cache.preparedDiskCacheSizeInBytes, 64)
        XCTAssertEqual(settings?.tiles.cache.preparedDiskTimeToLive,
                       ImmersiveMapSettings.day.tiles.cache.preparedDiskTimeToLive)
    }

    func testImmersiveMapViewPinSettingsModifierUpdatesOnlyProvidedPinValues() throws {
        let view = ImmersiveMapView()
            .pinSettings(size: .px128,
                            sizeScale: 2.0,
                            borderWidthPx: 4.0)

        let settings: ImmersiveMapSettings? = reflectedValue("settings", in: view)
        let pins = try XCTUnwrap(settings?.pins)

        XCTAssertEqual(pins.size, .px128)
        XCTAssertEqual(pins.sizeScale, 2.0)
        XCTAssertEqual(pins.borderWidthPx, 4.0)
        XCTAssertEqual(pins.compressedScale, ImmersiveMapSettings.day.pins.compressedScale)
        XCTAssertEqual(pins.groupingThreshold, ImmersiveMapSettings.day.pins.groupingThreshold)
        XCTAssertEqual(pins.collisionPaddingPx, ImmersiveMapSettings.day.pins.collisionPaddingPx)
    }


    func testFluentSettingsModifiersReplaceEverySettingsDomain() {
        let renderLoop = ImmersiveMapSettings.RenderLoopSettings(forceContinuousRendering: true,
                                                                 interactionFramesPerSecond: 30,
                                                                 labelFadeFramesPerSecond: 15)
        let camera = changed(ImmersiveMapSettings.day.camera) {
            $0.maximumPitch = 1
            $0.maximumZoom = 17
            $0.globeBearingLimit = .init(minimumAbsoluteBearing: 0.5,
                unlockZoom: 4)
            $0.gesturePanTranslationScale = 1
            $0.worldPanSensitivity = 2
            $0.worldPanSpeed = 3
            $0.pinchZoomFactor = 4
            $0.pinchZoomVelocityFactor = 5
            $0.pinchZoomVelocityLimit = 6
            $0.dragZoomFactor = 7
            $0.dragZoomVelocityFactor = 8
            $0.dragZoomVelocityLimit = 9
            $0.rotationGestureSensitivity = 10
        }
        let presentation = changed(ImmersiveMapSettings.day.presentation) {
            $0.automaticTransitionStartZoom = 1
            $0.automaticTransitionSpan = 2
            $0.globeRadiusScale = 3
        }
        let tiles = ImmersiveMapSettings.day.tiles
        let labels = ImmersiveMapSettings.day.labels
        let scene = ImmersiveMapSettings.day.scene
        let pins = ImmersiveMapSettings.day.pins
        let attribution = changed(ImmersiveMapSettings.day.attribution) {
            $0.isVisible = false
            $0.size = .large
            $0.position = .topLeading
            $0.textColor = SIMD4<Float>(1, 0, 0, 1)
            $0.isProvidedExternally = true
            $0.attributionOverride = ImmersiveMapAttribution(credits: [.init("Tiles"), .init("Copyright")])
        }
        let postProcessing = changed(ImmersiveMapSettings.day.postProcessing) {
            $0.fxaaEnabled.toggle()
        }
        let debug = changed(ImmersiveMapSettings.day.debug) {
            $0.enableDebugPanel = true
            $0.coordinateScale = 1
            $0.diagnosticsScale = 2
            $0.leftPadding = 3
            $0.topPadding = 4
            $0.sectionSpacing = 5
            $0.textColor = SIMD3<Float>(6, 7, 8)
        }

        let settings = ImmersiveMapSettings.day
            .renderLoopSettings(renderLoop)
            .cameraSettings(camera)
            .presentationSettings(presentation)
            .tileSettings(tiles)
            .labelSettings(labels)
            .sceneSettings(scene)
            .pinSettings(pins)
            .attributionSettings(attribution)
            .postProcessingSettings(postProcessing)
            .debugSettings(debug)

        XCTAssertEqual(settings.renderLoop, renderLoop)
        XCTAssertEqual(settings.camera, camera)
        XCTAssertEqual(settings.presentation, presentation)
        XCTAssertEqual(settings.tiles, tiles)
        XCTAssertEqual(settings.labels, labels)
        XCTAssertEqual(settings.scene, scene)
        XCTAssertEqual(settings.pins, pins)
        XCTAssertEqual(settings.attribution, attribution)
        XCTAssertEqual(settings.postProcessing, postProcessing)
        XCTAssertEqual(settings.debug, debug)
    }

    func testArchiveWithHeadersConfiguresSourceAndCredentialsTogether() {
        let settings = ImmersiveMapSettings.day
            .tileArchive(URL(string: "https://tiles.example.com/vector/planet.pmtiles")!,
                         headers: ["Authorization": "Bearer public-token"])

        XCTAssertEqual(settings.tiles.network.tileArchiveURL,
                       URL(string: "https://tiles.example.com/vector/planet.pmtiles"))
        XCTAssertEqual(settings.tiles.network.tileRequestHeaders,
                       ["Authorization": "Bearer public-token"])
    }

    private func reflectedValue<T>(_ label: String, in value: Any) -> T? {
        Mirror(reflecting: value).children.first { $0.label == label }?.value as? T
    }

    private func reflectedObject<T: AnyObject>(_ label: String, in value: Any) -> T? {
        reflectedValue(label, in: value)
    }
}
