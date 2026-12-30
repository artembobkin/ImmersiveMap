// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import CoreGraphics
import Foundation

/// The engine's settings built from a file's, group by group. A setting is
/// named by the engine's key, the schema's, and makes the Swift setting of
/// the same meaning. Where the engine holds a setting in another form (the
/// tile source, a pin's shape, the labels' language) it is converted here.
extension StyleFileGroup {
    func renderLoopSettings() throws -> ImmersiveMapSettings.RenderLoopSettings {
        ImmersiveMapSettings.RenderLoopSettings(forceContinuousRendering: try value("forceContinuousRendering"),
                                                interactionFramesPerSecond: try value("interactionFramesPerSecond"),
                                                labelFadeFramesPerSecond: try value("labelFadeFramesPerSecond"))
    }

    func cameraSettingsControlZoneSettings() throws -> ImmersiveMapSettings.CameraSettings.ControlZoneSettings {
        ImmersiveMapSettings.CameraSettings.ControlZoneSettings(isPitchZoneEnabled: try value("isPitchZoneEnabled"),
                                                                isZoomZoneEnabled: try value("isZoomZoneEnabled"))
    }

    func cameraSettingsGlobeBearingLimit() throws -> ImmersiveMapSettings.CameraSettings.GlobeBearingLimit {
        ImmersiveMapSettings.CameraSettings.GlobeBearingLimit(minimumAbsoluteBearing: try value("minimumAbsoluteBearing"),
                                                              unlockZoom: try value("unlockZoom"))
    }

    func cameraSettingsGlobeUprightPull() throws -> ImmersiveMapSettings.CameraSettings.GlobeUprightPull {
        ImmersiveMapSettings.CameraSettings.GlobeUprightPull(zoomRange: try closedRange("zoomRange"),
                                                             halfLife: try value("halfLife"))
    }

    func cameraSettingsBounds() throws -> ImmersiveMapSettings.CameraSettings.Bounds {
        ImmersiveMapSettings.CameraSettings.Bounds(southWest: try group("southWest") { try $0.coordinate() },
                                                   northEast: try group("northEast") { try $0.coordinate() },
                                                   pullZoomRange: try closedRange("pullZoomRange"),
                                                   pullCurve: try group("pullCurve") { try $0.pullCurve() },
                                                   edgeBehavior: try edgeBehavior())
    }

    func cameraSettings() throws -> ImmersiveMapSettings.CameraSettings {
        ImmersiveMapSettings.CameraSettings(maximumPitch: try value("maximumPitch"),
                                            minimumPitch: try value("minimumPitch"),
                                            minimumZoom: try value("minimumZoom"),
                                            maximumZoom: try value("maximumZoom"),
                                            maximumAbsoluteBearing: try nullable("maximumAbsoluteBearing"),
                                            globeBearingLimit: try optionalGroup("globeBearingLimit") { try $0.cameraSettingsGlobeBearingLimit() },
                                            globeUprightPull: try optionalGroup("globeUprightPull") { try $0.cameraSettingsGlobeUprightPull() },
                                            bounds: try optionalGroup("bounds") { try $0.cameraSettingsBounds() },
                                            padding: try group("padding") { try $0.cameraPadding() },
                                            highZoomPitchExtension: try value("highZoomPitchExtension"),
                                            highZoomPitchExtensionStartZoom: try value("highZoomPitchExtensionStartZoom"),
                                            highZoomPitchExtensionEndZoom: try value("highZoomPitchExtensionEndZoom"),
                                            extraHighZoomPitchExtension: try value("extraHighZoomPitchExtension"),
                                            extraHighZoomPitchExtensionStartZoom: try value("extraHighZoomPitchExtensionStartZoom"),
                                            extraHighZoomPitchExtensionEndZoom: try value("extraHighZoomPitchExtensionEndZoom"),
                                            gesturePanTranslationScale: try value("gesturePanTranslationScale"),
                                            worldPanSensitivity: try value("worldPanSensitivity"),
                                            worldPanSpeed: try value("worldPanSpeed"),
                                            pinchZoomFactor: try value("pinchZoomFactor"),
                                            pinchZoomVelocityFactor: try value("pinchZoomVelocityFactor"),
                                            pinchZoomVelocityLimit: try value("pinchZoomVelocityLimit"),
                                            zoomAnchorFactor: try value("zoomAnchorFactor"),
                                            dragZoomFactor: try value("dragZoomFactor"),
                                            dragZoomVelocityFactor: try value("dragZoomVelocityFactor"),
                                            dragZoomVelocityLimit: try value("dragZoomVelocityLimit"),
                                            rotationGestureSensitivity: try value("rotationGestureSensitivity"),
                                            isDoubleTapZoomEnabled: try value("isDoubleTapZoomEnabled"),
                                            tapMovementTolerancePoints: try value("tapMovementTolerancePoints"),
                                            tiltGestureSensitivity: try value("tiltGestureSensitivity"),
                                            globePanInertiaEnabled: try value("globePanInertiaEnabled"),
                                            globePanInertiaHalfLife: try value("globePanInertiaHalfLife"),
                                            globePanInertiaActivationVelocity: try value("globePanInertiaActivationVelocity"),
                                            globePanInertiaStopVelocity: try value("globePanInertiaStopVelocity"),
                                            globePanInertiaMaxInitialVelocity: try value("globePanInertiaMaxInitialVelocity"),
                                            pitchFollowEnabled: try value("pitchFollowEnabled"),
                                            pitchFollowHalfLife: try value("pitchFollowHalfLife"),
                                            bearingFollowEnabled: try value("bearingFollowEnabled"),
                                            bearingFollowHalfLife: try value("bearingFollowHalfLife"),
                                            animatedZoomHalfLife: try value("animatedZoomHalfLife"),
                                            controlZones: try group("controlZones") { try $0.cameraSettingsControlZoneSettings() })
    }

    func controlsSettings() throws -> ImmersiveMapSettings.ControlsSettings {
        ImmersiveMapSettings.ControlsSettings(isHidden: try value("isHidden"))
    }

    func viewReuseSettings() throws -> ImmersiveMapSettings.ViewReuseSettings {
        ImmersiveMapSettings.ViewReuseSettings(isEnabled: try value("isEnabled"),
                                               parkedTimeToLive: try value("parkedTimeToLive"))
    }

    func presentationSettings() throws -> ImmersiveMapSettings.PresentationSettings {
        ImmersiveMapSettings.PresentationSettings(automaticTransitionStartZoom: try value("automaticTransitionStartZoom"),
                                                  automaticTransitionSpan: try value("automaticTransitionSpan"),
                                                  globeRadiusScale: try value("globeRadiusScale"),
                                                  isGlobeEnabled: try value("isGlobeEnabled"),
                                                  airHandoverStart: try value("airHandoverStart"),
                                                  airHandoverEnd: try value("airHandoverEnd"))
    }

    func tileSettingsCoverageSettings() throws -> ImmersiveMapSettings.TileSettings.CoverageSettings {
        // The archive's own depth is read from its header by the map, never
        // set by a file.
        ignore("archiveMaximumZoomLevel")
        return ImmersiveMapSettings.TileSettings.CoverageSettings(maximumZoomLevel: try nullable("maximumZoomLevel"),
                                                                  rasterBandMarginShare: try value("rasterBandMarginShare"))
    }

    func tileSettingsNetworkSettings() throws -> ImmersiveMapSettings.TileSettings.NetworkSettings {
        ImmersiveMapSettings.TileSettings.NetworkSettings(maxConcurrentFetches: try value("maxConcurrentFetches"),
                                                          pendingRequestQueueCapacity: try value("pendingRequestQueueCapacity"),
                                                          tileSource: try tileSource(),
                                                          tileRequestHeaders: try value("tileRequestHeaders"))
    }

    func tileSettingsCacheSettings() throws -> ImmersiveMapSettings.TileSettings.CacheSettings {
        ImmersiveMapSettings.TileSettings.CacheSettings(clearDiskCachesOnLaunch: try value("clearDiskCachesOnLaunch"),
                                                        preparedTileCacheEnabled: try value("preparedTileCacheEnabled"),
                                                        preparedDiskCompressionEnabled: try value("preparedDiskCompressionEnabled"),
                                                        preparedDiskTimeToLive: try value("preparedDiskTimeToLive"),
                                                        preparedDiskCacheSizeInBytes: try value("preparedDiskCacheSizeInBytes"))
    }

    func tileSettingsParsingSettings() throws -> ImmersiveMapSettings.TileSettings.ParsingSettings {
        ImmersiveMapSettings.TileSettings.ParsingSettings(addTestBorders: try value("addTestBorders"),
                                                          maximumConcurrentParses: try value("maximumConcurrentParses"))
    }

    func tileSettingsGroundFlatteningSettings() throws -> ImmersiveMapSettings.TileSettings.GroundFlatteningSettings {
        ImmersiveMapSettings.TileSettings.GroundFlatteningSettings(isEnabled: try value("isEnabled"),
                                                                   fromTileZoom: try nullable("fromTileZoom"),
                                                                   grid: try value("grid"),
                                                                   gridByTileZoom: try value("gridByTileZoom"))
    }

    func tileSettingsGroundReliefSettings() throws -> ImmersiveMapSettings.TileSettings.GroundReliefSettings {
        ImmersiveMapSettings.TileSettings.GroundReliefSettings(isEnabled: try value("isEnabled"),
                                                               source: try group("source") { try $0.terrainSource() },
                                                               exaggeration: try value("exaggeration"),
                                                               appearZoom: try value("appearZoom"),
                                                               collapseZoom: try value("collapseZoom"),
                                                               collapsesWhereTerrainIsMissing: try value("collapsesWhereTerrainIsMissing"),
                                                               transitionSeconds: try value("transitionSeconds"),
                                                               minimumSourceZoom: try value("minimumSourceZoom"),
                                                               cameraTerrainZoom: try value("cameraTerrainZoom"),
                                                               displacementMaximumZoom: try value("displacementMaximumZoom"),
                                                               maximumConcurrentLoads: try value("maximumConcurrentLoads"),
                                                               releasedCacheBytes: try value("releasedCacheBytes"),
                                                               cameraClearanceMetres: try value("cameraClearanceMetres"),
                                                               castsShadows: try value("castsShadows"),
                                                               surroundings: try group("surroundings") { try $0.tileSettingsTerrainSurroundingsSettings() })
    }

    func tileSettingsTerrainSurroundingsSettings() throws -> ImmersiveMapSettings.TileSettings.TerrainSurroundingsSettings {
        ImmersiveMapSettings.TileSettings.TerrainSurroundingsSettings(sampleRadiusMetres: try value("sampleRadiusMetres"),
                                                                      plainBelowMetres: try value("plainBelowMetres"),
                                                                      mountainsAboveMetres: try value("mountainsAboveMetres"),
                                                                      smoothingHalfLife: try value("smoothingHalfLife"))
    }

    func tileSettingsRasterizationSettings() throws -> ImmersiveMapSettings.TileSettings.RasterizationSettings {
        ImmersiveMapSettings.TileSettings.RasterizationSettings(maximumAnisotropy: try value("maximumAnisotropy"),
                                                                mipLevelBias: try value("mipLevelBias"))
    }

    func tileSettingsOverviewSettings() throws -> ImmersiveMapSettings.TileSettings.OverviewSettings {
        ImmersiveMapSettings.TileSettings.OverviewSettings(isEnabled: try value("isEnabled"),
                                                           creditMaximumZoom: try value("creditMaximumZoom"),
                                                           source: try overviewSource())
    }

    func tileSettings() throws -> ImmersiveMapSettings.TileSettings {
        ImmersiveMapSettings.TileSettings(coverage: try group("coverage") { try $0.tileSettingsCoverageSettings() },
                                          network: try group("network") { try $0.tileSettingsNetworkSettings() },
                                          cache: try group("cache") { try $0.tileSettingsCacheSettings() },
                                          parsing: try group("parsing") { try $0.tileSettingsParsingSettings() },
                                          groundFlattening: try group("groundFlattening") { try $0.tileSettingsGroundFlatteningSettings() },
                                          groundRelief: try group("groundRelief") { try $0.tileSettingsGroundReliefSettings() },
                                          rasterization: try group("rasterization") { try $0.tileSettingsRasterizationSettings() },
                                          overview: try group("overview") { try $0.tileSettingsOverviewSettings() })
    }

    func labelSettingsBaseSettings() throws -> ImmersiveMapSettings.LabelSettings.BaseSettings {
        ImmersiveMapSettings.LabelSettings.BaseSettings(gridCellSizePoints: try value("gridCellSizePoints"),
                                                        fadeInSeconds: try value("fadeInSeconds"),
                                                        fadeOutSeconds: try value("fadeOutSeconds"),
                                                        collisionSpacingPoints: try value("collisionSpacingPoints"),
                                                        perspectiveMinimumScale: try value("perspectiveMinimumScale"),
                                                        localDetailMaximumDistanceMeters: try value("localDetailMaximumDistanceMeters"))
    }

    func labelSettingsRoadSettings() throws -> ImmersiveMapSettings.LabelSettings.RoadSettings {
        ImmersiveMapSettings.LabelSettings.RoadSettings(maxGlyphTurnRadians: try value("maxGlyphTurnRadians"),
                                                        hidesBehindBuildingsFromZoom: try nullable("hidesBehindBuildingsFromZoom"))
    }

    func labelSettings() throws -> ImmersiveMapSettings.LabelSettings {
        ImmersiveMapSettings.LabelSettings(isEnabled: try value("isEnabled"),
                                           isPrepared: try value("isPrepared"),
                                           glyphs: try textGlyphs(),
                                           language: try labelLanguage(),
                                           fallbackPolicy: try value("fallbackPolicy"),
                                           base: try group("base") { try $0.labelSettingsBaseSettings() },
                                           road: try group("road") { try $0.labelSettingsRoadSettings() })
    }

    func spaceSettings() throws -> ImmersiveMapSettings.SpaceSettings {
        ImmersiveMapSettings.SpaceSettings(clearColor: try value("clearColor"),
                                           isTransparent: try value("isTransparent"))
    }

    func starfieldSettings() throws -> ImmersiveMapSettings.StarfieldSettings {
        ImmersiveMapSettings.StarfieldSettings(starCount: try value("starCount"),
                                               sizeMin: try value("sizeMin"),
                                               sizeMax: try value("sizeMax"),
                                               brightnessMin: try value("brightnessMin"),
                                               brightnessMax: try value("brightnessMax"),
                                               near: try value("near"),
                                               far: try value("far"),
                                               radiusScale: try value("radiusScale"))
    }

    func sceneLightSettings() throws -> ImmersiveMapSettings.SceneLightSettings {
        ImmersiveMapSettings.SceneLightSettings(direction: try value("direction"))
    }

    func shadowSettings() throws -> ImmersiveMapSettings.ShadowSettings {
        ImmersiveMapSettings.ShadowSettings(isEnabled: try value("isEnabled"),
                                            strength: try value("strength"),
                                            mapResolution: try value("mapResolution"),
                                            nearCoverageMeters: try value("nearCoverageMeters"),
                                            farCoverageMeters: try value("farCoverageMeters"),
                                            maxCasterHeightMeters: try value("maxCasterHeightMeters"),
                                            normalOffsetTexels: try value("normalOffsetTexels"),
                                            softness: try value("softness"),
                                            tint: try value("tint"),
                                            maximumReach: try value("maximumReach"),
                                            groundSoftness: try value("groundSoftness"),
                                            groundShadeStrength: try value("groundShadeStrength"),
                                            groundShadeReachMeters: try value("groundShadeReachMeters"),
                                            groundShadeContact: try value("groundShadeContact"),
                                            groundShadeClose: try value("groundShadeClose"),
                                            groundShadeWide: try value("groundShadeWide"))
    }

    func atmosphereSettings() throws -> ImmersiveMapSettings.AtmosphereSettings {
        ImmersiveMapSettings.AtmosphereSettings(isEnabled: try value("isEnabled"),
                                                color: try value("color"),
                                                intensity: try value("intensity"),
                                                thickness: try value("thickness"),
                                                sunInfluence: try value("sunInfluence"))
    }

    func fogSettings() throws -> ImmersiveMapSettings.FogSettings {
        ImmersiveMapSettings.FogSettings(isEnabled: try value("isEnabled"),
                                         skyColor: try value("skyColor"),
                                         horizonColor: try value("horizonColor"))
    }

    func extrusionSettings() throws -> ImmersiveMapSettings.ExtrusionSettings {
        // The schema still names the fall of the detail with the distance,
        // which no frame reads: it goes with the schema's next change.
        let _: Double = try value("buildingsDistanceZoomDrop")
        return ImmersiveMapSettings.ExtrusionSettings(buildingsMinimumZoom: try value("buildingsMinimumZoom"),
                                               riseSeconds: try value("riseSeconds"),
                                               buildingHeightColors: try list("buildingHeightColors") { try $0.buildingHeightColor() })
    }

    func buildingHeightColor() throws -> ImmersiveMapSettings.BuildingHeightColor {
        ImmersiveMapSettings.BuildingHeightColor(heightMeters: try value("heightMeters"),
                                                 color: try value("color"))
    }

    func cityLightingSettings() throws -> ImmersiveMapSettings.CityLightingSettings {
        ImmersiveMapSettings.CityLightingSettings(buildingVariation: try value("buildingVariation"),
                                                  buildingVariationTint: try value("buildingVariationTint"),
                                                  roofLight: try value("roofLight"),
                                                  wallTint: try value("wallTint"),
                                                  wallTintAxis: try value("wallTintAxis"))
    }

    func treeSettings() throws -> ImmersiveMapSettings.TreeSettings {
        ImmersiveMapSettings.TreeSettings(isEnabled: try value("isEnabled"),
                                          minimumZoom: try value("minimumZoom"),
                                          fullDensityZoom: try value("fullDensityZoom"),
                                          nearDetailZoom: try value("nearDetailZoom"),
                                          maximumPerTile: try value("maximumPerTile"),
                                          spriteScreenHeight: try value("spriteScreenHeight"),
                                          infillGrowthZooms: try value("infillGrowthZooms"))
    }

    func modelLightingSettings() throws -> ImmersiveMapSettings.ModelLightingSettings {
        ImmersiveMapSettings.ModelLightingSettings(darkness: try value("darkness"),
                                                   nightTint: try value("nightTint"),
                                                   lights: try list("lights") { try $0.modelLight() },
                                                   glassReflection: try value("glassReflection"))
    }

    func modelLight() throws -> ImmersiveMapSettings.ModelLight {
        ImmersiveMapSettings.ModelLight(on: try value("on"),
                                        off: try nullable("off"),
                                        color: try nullable("color"),
                                        brightness: try value("brightness"))
    }

    func groundFogSettings() throws -> ImmersiveMapSettings.GroundFogSettings {
        ImmersiveMapSettings.GroundFogSettings(isEnabled: try value("isEnabled"),
                                               densityPerKilometer: try value("densityPerKilometer"),
                                               heightMeters: try value("heightMeters"),
                                               startDistanceMeters: try value("startDistanceMeters"),
                                               startSoftnessMeters: try value("startSoftnessMeters"),
                                               color: try nullable("color"),
                                               maximumOpacity: try value("maximumOpacity"),
                                               veilsBuildings: try value("veilsBuildings"),
                                               takesSkyColor: try value("takesSkyColor"),
                                               heightsFromSeaLevel: try value("heightsFromSeaLevel"),
                                               baseAltitudeMeters: try value("baseAltitudeMeters"))
    }

    func globeLightSettings() throws -> ImmersiveMapSettings.GlobeLightSettings {
        ImmersiveMapSettings.GlobeLightSettings(isEnabled: try value("isEnabled"),
                                                subsolarLatitudeDegrees: try value("subsolarLatitudeDegrees"),
                                                subsolarLongitudeDegrees: try value("subsolarLongitudeDegrees"),
                                                strength: try value("strength"),
                                                terminatorSoftness: try value("terminatorSoftness"),
                                                nightColor: try value("nightColor"))
    }

    func sceneSettings() throws -> ImmersiveMapSettings.SceneSettings {
        ImmersiveMapSettings.SceneSettings(space: try group("space") { try $0.spaceSettings() },
                                           starfield: try group("starfield") { try $0.starfieldSettings() },
                                           light: try group("light") { try $0.sceneLightSettings() },
                                           shadows: try group("shadows") { try $0.shadowSettings() },
                                           atmosphere: try group("atmosphere") { try $0.atmosphereSettings() },
                                           globeLight: try group("globeLight") { try $0.globeLightSettings() },
                                           fog: try group("fog") { try $0.fogSettings() },
                                           groundFog: try group("groundFog") { try $0.groundFogSettings() },
                                           mountainGroundFog: try optionalGroup("mountainGroundFog") { try $0.groundFogSettings() },
                                           extrusion: try group("extrusion") { try $0.extrusionSettings() },
                                           trees: try group("trees") { try $0.treeSettings() },
                                           modelLighting: try group("modelLighting") { try $0.modelLightingSettings() },
                                           cityLighting: try group("cityLighting") { try $0.cityLightingSettings() })
    }

    func debugSettings() throws -> ImmersiveMapSettings.DebugSettings {
        ImmersiveMapSettings.DebugSettings(enableDebugPanel: try value("enableDebugPanel"),
                                           coordinateScale: try value("coordinateScale"),
                                           diagnosticsScale: try value("diagnosticsScale"),
                                           leftPadding: try value("leftPadding"),
                                           topPadding: try value("topPadding"),
                                           sectionSpacing: try value("sectionSpacing"),
                                           textColor: try value("textColor"),
                                           showsZoomBadge: try value("showsZoomBadge"))
    }

    func postProcessingSettings() throws -> ImmersiveMapSettings.PostProcessingSettings {
        // The master switch is not in the style file's schema yet: a file
        // says which effects are on, and the post-processing as a whole is
        // on until the app turns it off (`ImmersiveMapView.postProcessing`).
        ImmersiveMapSettings.PostProcessingSettings(isEnabled: true,
                                                    fxaaEnabled: try value("fxaaEnabled"),
                                                    multisampleCount: try value("multisampleCount"),
                                                    bloomEnabled: try value("bloomEnabled"),
                                                    bloomThreshold: try value("bloomThreshold"),
                                                    bloomIntensity: try value("bloomIntensity"),
                                                    bloomScatter: try value("bloomScatter"))
    }

    func attributionSettings() throws -> ImmersiveMapSettings.AttributionSettings {
        ImmersiveMapSettings.AttributionSettings(isVisible: try value("isVisible"),
                                                 size: try value("size"),
                                                 position: try value("position"),
                                                 margin: try value("margin"),
                                                 respectsBottomSafeArea: try value("respectsBottomSafeArea"),
                                                 textColor: try nullable("textColor"),
                                                 emphasizesLeadingCredit: try value("emphasizesLeadingCredit"),
                                                 isProvidedExternally: try value("isProvidedExternally"),
                                                 showsEngineCredit: try value("showsEngineCredit"),
                                                 scrollsWhenOverflowing: try value("scrollsWhenOverflowing"),
                                                 scrollSpeed: try value("scrollSpeed"),
                                                 scrollPauseSeconds: try value("scrollPauseSeconds"),
                                                 attributionOverride: try optionalGroup("attributionOverride") { try $0.attribution() })
    }

    func pinSettings() throws -> ImmersiveMapSettings.PinSettings {
        ImmersiveMapSettings.PinSettings(size: try value("size"),
                                         sizeScale: try value("sizeScale"),
                                         compressedScale: try value("compressedScale"),
                                         atlasSizePx: try value("atlasSizePx"),
                                         atlasPagesMax: try value("atlasPagesMax"),
                                         borderWidthPx: try value("borderWidthPx"),
                                         borderColor: try value("borderColor"),
                                         beamColor: try value("beamColor"),
                                         collisionPaddingPx: try value("collisionPaddingPx"),
                                         groupingThreshold: try value("groupingThreshold"),
                                         maxOffsetPx: try value("maxOffsetPx"),
                                         collisionIterations: try value("collisionIterations"),
                                         springK: try value("springK"),
                                         smoothing: try value("smoothing"),
                                         spreadsApart: try value("spreadsApart"),
                                         shape: try pinShape(),
                                         fillColor: try value("fillColor"),
                                         contentInset: try value("contentInset"))
    }

    func modelArchiveSettings() throws -> ImmersiveMapSettings.ModelArchiveSettings {
        // The schema still names the fall of the detail with the distance,
        // which no frame reads: it goes with the schema's next change.
        let _: Double = try value("distanceZoomDrop")
        return ImmersiveMapSettings.ModelArchiveSettings(tileURLTemplate: try nullable("tileURLTemplate"),
                                                  archiveURL: try nullable("archiveURL"),
                                                  requestHeaders: try value("requestHeaders"),
                                                  memoryBudgetInBytes: try value("memoryBudgetInBytes"),
                                                  diskCacheSizeInBytes: try value("diskCacheSizeInBytes"),
                                                  depthBias: try value("depthBias"),
                                                  minimumZoom: try value("minimumZoom"))
    }

    func roadArchiveSettings() throws -> ImmersiveMapSettings.RoadArchiveSettings {
        // The schema still names the fall of the detail with the distance,
        // which no frame reads: it goes with the schema's next change.
        let _: Double = try value("distanceZoomDrop")
        return ImmersiveMapSettings.RoadArchiveSettings(archiveURL: try nullable("archiveURL"),
                                                 tileURLTemplate: try nullable("tileURLTemplate"),
                                                 requestHeaders: try value("requestHeaders"),
                                                 memoryBudgetInBytes: try value("memoryBudgetInBytes"),
                                                 diskCacheSizeInBytes: try value("diskCacheSizeInBytes"),
                                                 isEnabled: try value("isEnabled"),
                                                 minimumZoom: try value("minimumZoom"),
                                                 materials: try group("materials") { try $0.roadMaterials() },
                                                 paints: try group("paints") { try $0.roadPaints() })
    }

    func roadMaterials() throws -> ImmersiveMapSettings.RoadArchiveSettings.Materials {
        ImmersiveMapSettings.RoadArchiveSettings.Materials(asphalt: try value("asphalt"),
                                                           concreteDeck: try value("concreteDeck"),
                                                           boards: try value("boards"),
                                                           cycleLane: try value("cycleLane"),
                                                           body: try value("body"),
                                                           rail: try value("rail"),
                                                           pier: try value("pier"),
                                                           steel: try value("steel"),
                                                           stone: try value("stone"),
                                                           cable: try value("cable"),
                                                           tunnel: try value("tunnel"))
    }

    func roadPaints() throws -> ImmersiveMapSettings.RoadArchiveSettings.Paints {
        ImmersiveMapSettings.RoadArchiveSettings.Paints(white: try value("white"), yellow: try value("yellow"))
    }

    /// The schema states the source as two values (the address, and an
    /// archive that takes its place), the engine as one
    /// `ImmersiveMapBuildingTileSource`.
    func buildingTilesSettings() throws -> ImmersiveMapSettings.BuildingTilesSettings {
        let template: String? = try nullable("tileURLTemplate")
        let archive: URL? = try nullable("archiveURL")
        return ImmersiveMapSettings.BuildingTilesSettings(source: archive.map { .archive($0) } ?? template.map { .tileURLTemplate($0) },
                                                          requestHeaders: try value("requestHeaders"),
                                                          memoryBudgetInBytes: try value("memoryBudgetInBytes"),
                                                          diskCacheSizeInBytes: try value("diskCacheSizeInBytes"),
                                                          partLimits: try group("partLimits") { try $0.modelPartLimits() })
    }

    func modelPartLimits() throws -> ImmersiveMapSettings.ModelPartLimits {
        ImmersiveMapSettings.ModelPartLimits(tileTriangles: try value("tileTriangles"),
                                             tilePlacements: try value("tilePlacements"),
                                             tileShapes: try value("tileShapes"),
                                             tileBytes: try value("tileBytes"),
                                             frameTriangles: try value("frameTriangles"),
                                             framePlacements: try value("framePlacements"),
                                             frameDrawCalls: try value("frameDrawCalls"))
    }

    func tileGridSettings() throws -> ImmersiveMapSettings.TileGridSettings {
        ImmersiveMapSettings.TileGridSettings(zoomRange: try wholeZoomRange("zoomRange"),
                                              minimumTileScreenPoints: try value("minimumTileScreenPoints"),
                                              labelMinimumTileScreenPoints: try value("labelMinimumTileScreenPoints"),
                                              maximumDrawnTiles: try value("maximumDrawnTiles"),
                                              lineColor: try value("lineColor"),
                                              lineWidthPoints: try value("lineWidthPoints"),
                                              labelColor: try value("labelColor"),
                                              labelHaloColor: try value("labelHaloColor"),
                                              labelHaloWidthPoints: try value("labelHaloWidthPoints"),
                                              selectedFillColor: try value("selectedFillColor"),
                                              labelFormat: try value("labelFormat"),
                                              labelMaximumWidthShare: try value("labelMaximumWidthShare"),
                                              labelMaximumHeightShare: try value("labelMaximumHeightShare"),
                                              isTapSelectionEnabled: try value("isTapSelectionEnabled"),
                                              selectionGesture: try value("selectionGesture"),
                                              selectionMode: try value("selectionMode"),
                                              selectionLimit: try nullable("selectionLimit"),
                                              selectableBounds: try optionalGroup("selectableBounds") { try $0.geoBounds() })
    }

    func settings() throws -> ImmersiveMapSettings {
        ImmersiveMapSettings(renderLoop: try group("renderLoop") { try $0.renderLoopSettings() },
                             camera: try group("camera") { try $0.cameraSettings() },
                             presentation: try group("presentation") { try $0.presentationSettings() },
                             mapStyle: try group("mapStyle") { try $0.mapStyle() },
                             tiles: try group("tiles") { try $0.tileSettings() },
                             labels: try group("labels") { try $0.labelSettings() },
                             scene: try group("scene") { try $0.sceneSettings() },
                             pins: try group("pins") { try $0.pinSettings() },
                             attribution: try group("attribution") { try $0.attributionSettings() },
                             postProcessing: try group("postProcessing") { try $0.postProcessingSettings() },
                             viewReuse: try group("viewReuse") { try $0.viewReuseSettings() },
                             debug: try group("debug") { try $0.debugSettings() },
                             controls: try group("controls") { try $0.controlsSettings() },
                             modelArchive: try group("modelArchive") { try $0.modelArchiveSettings() },
                             tileGrid: try group("tileGrid") { try $0.tileGridSettings() },
                             buildingTiles: try group("buildingTiles") { try $0.buildingTilesSettings() },
                             roadArchive: try group("roadArchive") { try $0.roadArchiveSettings() })
    }

    // MARK: - What the engine holds in another form

    /// The built-in style in the file's theme.
    private func mapStyle() throws -> AnyImmersiveMapMapStyle {
        AnyImmersiveMapMapStyle(ProtomapsBasemapMapStyle(theme: try group("theme") { try $0.theme() }))
    }

    private func coordinate() throws -> GeoCoordinate {
        GeoCoordinate(latitude: try value("latitude"), longitude: try value("longitude"))
    }

    private func geoBounds() throws -> ImmersiveMapGeoBounds {
        ImmersiveMapGeoBounds(southWest: try group("southWest") { try $0.coordinate() },
                              northEast: try group("northEast") { try $0.coordinate() })
    }

    /// The curve's own rule holds: its control points' x within 0...1.
    private func pullCurve() throws -> ImmersiveMapSettings.CameraSettings.Bounds.PullCurve {
        ImmersiveMapSettings.CameraSettings.Bounds.PullCurve(x1: try value("x1"),
                                                             y1: try value("y1"),
                                                             x2: try value("x2"),
                                                             y2: try value("y2"))
    }

    private func edgeBehavior() throws -> ImmersiveMapSettings.CameraSettings.Bounds.EdgeBehavior {
        try union("edgeBehavior") { kind, g in
            switch kind {
            case "elastic":
                return .elastic(maximumStretch: try g.value("maximumStretch"),
                                pullHalfLife: try g.value("pullHalfLife"),
                                pullProgression: try g.value("pullProgression"))
            default:
                return .hard
            }
        }
    }

    private func cameraPadding() throws -> ImmersiveMapCameraPadding {
        ImmersiveMapCameraPadding(top: try value("top"),
                                  left: try value("left"),
                                  bottom: try value("bottom"),
                                  right: try value("right"))
    }

    /// The schema states the tile source as its three values (the address,
    /// its deepest zoom, and an archive that takes the place of both), the
    /// engine as one `ImmersiveMapTileSource`.
    private func tileSource() throws -> ImmersiveMapTileSource {
        let template: String = try value("tileURLTemplate")
        let maximumZoom: Int = try value("tileURLMaximumZoom")
        let archive: URL? = try nullable("tileArchiveURL")
        return archive.map { .archive($0) } ?? .tileURLTemplate(template, maximumZoom: maximumZoom)
    }

    private func terrainSource() throws -> ImmersiveMapTerrainSource {
        ImmersiveMapTerrainSource(tileURLTemplate: try value("tileURLTemplate"),
                                  encoding: try value("encoding"),
                                  credit: try nullable("credit"))
    }

    /// The overview's archive: the engine's own, one carried in the file
    /// (kept in a file of the engine's, `StyleFileAssetStore`), or one at
    /// a URL. The engine holds the last two as one, an archive at a URL.
    private func overviewSource() throws -> ImmersiveMapOverviewSource {
        try union("source") { kind, g in
            switch kind {
            case "asset":
                let name: String = try g.value("name")
                guard let url = g.building.assets[name] else {
                    throw g.problem(g.path(of: "name"), "the file carries no asset named \"\(name)\"")
                }
                return .archive(url)
            case "url":
                let text: String = try g.value("url")
                guard let url = URL(string: text), url.scheme != nil else {
                    throw g.problem(g.path(of: "url"), "\"\(text)\" is not a URL")
                }
                return .archive(url)
            default:
                return .builtIn
            }
        }
    }

    /// The language the names are shown in: the file's, or the language of
    /// the person using the map where the file names none.
    private func labelLanguage() throws -> ImmersiveMapSettings.LabelLanguage {
        let code: String? = try optionalGroup("language") { try $0.value("code") }
        return code.map { ImmersiveMapSettings.LabelLanguage($0) } ?? .system
    }

    /// The glyph source a file names: the system's, which every map has, or
    /// one the app handed the reader.
    private func textGlyphs() throws -> ImmersiveMapTextGlyphs {
        let (value, here) = try take("glyphs")
        if let literal = value.string {
            if literal == ImmersiveMapTextGlyphs.system.identity {
                return .system
            }
            if let glyphs = building.glyphs.first(where: { $0.identity == literal }) {
                return glyphs
            }
        }
        throw problem(here, "the glyphs \(value.string ?? "?") are not ones this app linked: hand them to ImmersiveMapStyleFile (glyphs: [.baked])")
    }

    private func attribution() throws -> ImmersiveMapAttribution {
        let credits: [ImmersiveMapAttribution.Credit] = try list("credits") { g in
            let text: String = try g.value("text")
            let (value, here) = try g.take("zoomRange")
            if value == .null {
                return ImmersiveMapAttribution.Credit(text, zoomRange: nil)
            }
            guard let lower = value.object?["lowerBound"]?.number,
                  let upper = value.object?["upperBound"]?.number, lower <= upper else {
                throw g.problem(here, "a lower and an upper bound, the lower no greater, were expected")
            }
            return ImmersiveMapAttribution.Credit(text, zoomRange: lower..<upper)
        }
        return ImmersiveMapAttribution(credits: credits, linkURL: try nullable("linkURL"))
    }

    /// A range of whole zooms, written as its two ends.
    private func wholeZoomRange(_ key: String) throws -> ClosedRange<Int> {
        let (value, here) = try take(key)
        guard case .array(let pair) = value, pair.count == 2,
              let lower = Int(styleFile: pair[0]),
              let upper = Int(styleFile: pair[1]), lower <= upper else {
            throw problem(here, "two whole zooms, the first no greater, were expected")
        }
        return lower...upper
    }

    /// A pin's shape: a built-in one by its kind, a path as SVG path data,
    /// a picture of the shape by its URL (a `data:` URL, or a file).
    private func pinShape() throws -> PinShape {
        try union("shape") { kind, g in
            let anchor: CGPoint = try g.group("anchor") { g in
                let x: Double = try g.value("x")
                let y: Double = try g.value("y")
                return CGPoint(x: min(max(x, 0), 1), y: min(max(y, 0), 1))
            }
            let area: CGRect = try g.group("pictureArea") { g in
                let x: Double = try g.value("x")
                let y: Double = try g.value("y")
                let width: Double = try g.value("width")
                let height: Double = try g.value("height")
                return CGRect(x: x, y: y, width: width, height: height)
            }
            let outline: PinShape.Outline
            switch kind {
            case "paths":
                let (value, here) = try g.take("paths")
                guard case .array(let items) = value else {
                    throw g.problem(here, "an array was expected")
                }
                outline = .paths(try items.enumerated().map { index, item in
                    guard let data = item.string, let path = StyleFileSVGPath.path(data) else {
                        throw g.problem("\(here)[\(index)]", "SVG path data was expected")
                    }
                    return path
                })
            case "mask":
                let (value, here) = try g.take("maskURL")
                guard let url = value.string.flatMap(URL.init(string:)), let picture = StyleFilePicture.image(at: url) else {
                    throw g.problem(here, "the picture of a data: URL or a file was expected")
                }
                outline = .mask(picture)
            case "picture":
                outline = .picture
            default:
                outline = .bubble
            }
            return PinShape(outline: outline, anchor: anchor, pictureArea: area)
        }
    }
}
