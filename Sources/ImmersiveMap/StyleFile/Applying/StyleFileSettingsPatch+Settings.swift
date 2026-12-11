// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import CoreGraphics
import Foundation

/// The schema's settings laid over this engine's, group by group, in the
/// order of `settings.proto`. A setting is named by the engine's key, the
/// schema's, and lands in the Swift setting of the same meaning.
extension StyleFileGroup {
    func applySettings(to settings: inout ImmersiveMapSettings) {
        group("renderLoop", &settings.renderLoop) { g, s in
            g.set("forceContinuousRendering", &s.forceContinuousRendering)
            g.set("interactionFramesPerSecond", &s.interactionFramesPerSecond)
            g.set("labelFadeFramesPerSecond", &s.labelFadeFramesPerSecond)
        }
        group("camera", &settings.camera) { g, s in g.applyCamera(to: &s) }
        group("presentation", &settings.presentation) { g, s in
            g.set("automaticTransitionStartZoom", &s.automaticTransitionStartZoom)
            g.set("automaticTransitionSpan", &s.automaticTransitionSpan)
            g.set("globeRadiusScale", &s.globeRadiusScale)
            g.set("isGlobeEnabled", &s.isGlobeEnabled)
            g.set("airHandoverStart", &s.airHandoverStart)
            g.set("airHandoverEnd", &s.airHandoverEnd)
        }
        // The built-in style in its theme: laid over the settings' theme,
        // or over the default theme where the settings draw another style.
        group("mapStyle", &settings.mapStyle) { g, style in
            var theme = style.basemapTheme ?? .default
            g.group("theme", &theme) { g, theme in g.applyTheme(to: &theme) }
            style = AnyImmersiveMapMapStyle(ProtomapsBasemapMapStyle(theme: theme))
        }
        group("tiles", &settings.tiles) { g, s in g.applyTiles(to: &s) }
        group("labels", &settings.labels) { g, s in g.applyLabels(to: &s) }
        group("scene", &settings.scene) { g, s in g.applyScene(to: &s) }
        group("pins", &settings.pins) { g, s in g.applyPins(to: &s) }
        group("attribution", &settings.attribution) { g, s in g.applyAttribution(to: &s) }
        group("postProcessing", &settings.postProcessing) { g, s in
            g.set("fxaaEnabled", &s.fxaaEnabled)
            g.set("multisampleCount", &s.multisampleCount)
        }
        group("viewReuse", &settings.viewReuse) { g, s in
            g.set("isEnabled", &s.isEnabled)
            g.set("parkedTimeToLive", &s.parkedTimeToLive)
        }
        group("debug", &settings.debug) { g, s in
            g.set("enableDebugPanel", &s.enableDebugPanel)
            g.set("showsZoomBadge", &s.showsZoomBadge)
            g.set("coordinateScale", &s.coordinateScale)
            g.set("diagnosticsScale", &s.diagnosticsScale)
            g.set("leftPadding", &s.leftPadding)
            g.set("topPadding", &s.topPadding)
            g.set("sectionSpacing", &s.sectionSpacing)
            g.set("textColor", &s.textColor)
        }
        group("controls", &settings.controls) { g, s in
            g.set("isHidden", &s.isHidden)
        }
        group("modelArchive", &settings.modelArchive) { g, s in
            g.set("archiveURL", &s.archiveURL)
            g.set("requestHeaders", &s.requestHeaders)
            g.set("memoryBudgetInBytes", &s.memoryBudgetInBytes)
            g.set("diskCacheSizeInBytes", &s.diskCacheSizeInBytes)
            g.set("depthBias", &s.depthBias)
            g.set("minimumZoom", &s.minimumZoom)
            g.set("mediumDetailZoom", &s.mediumDetailZoom)
            g.set("highDetailZoom", &s.highDetailZoom)
            g.set("detailSwitchMargin", &s.detailSwitchMargin)
        }
        group("tileGrid", &settings.tileGrid) { g, s in g.applyTileGrid(to: &s) }
    }

    // MARK: - Camera

    private func applyCamera(to s: inout ImmersiveMapSettings.CameraSettings) {
        set("maximumPitch", &s.maximumPitch)
        set("minimumPitch", &s.minimumPitch)
        set("minimumZoom", &s.minimumZoom)
        set("maximumZoom", &s.maximumZoom)
        set("maximumAbsoluteBearing", &s.maximumAbsoluteBearing)
        optionalGroup("globeBearingLimit", &s.globeBearingLimit,
                      whole: .init(minimumAbsoluteBearing: 0, unlockZoom: 0)) { g, limit in
            g.set("minimumAbsoluteBearing", &limit.minimumAbsoluteBearing)
            g.set("unlockZoom", &limit.unlockZoom)
        }
        optionalGroup("globeUprightPull", &s.globeUprightPull, whole: .init()) { g, pull in
            g.closedRange("zoomRange", &pull.zoomRange)
            g.set("halfLife", &pull.halfLife)
        }
        optionalGroup("bounds", &s.bounds,
                      whole: .init(southWest: GeoCoordinate(latitude: 0, longitude: 0),
                                   northEast: GeoCoordinate(latitude: 0, longitude: 0))) { g, bounds in
            g.group("southWest", &bounds.southWest) { g, c in g.applyCoordinate(to: &c) }
            g.group("northEast", &bounds.northEast) { g, c in g.applyCoordinate(to: &c) }
            g.closedRange("pullZoomRange", &bounds.pullZoomRange)
            g.group("pullCurve", &bounds.pullCurve) { g, curve in
                g.set("x1", &curve.x1)
                g.set("y1", &curve.y1)
                g.set("x2", &curve.x2)
                g.set("y2", &curve.y2)
                // The curve's own rule: its control points' x within 0...1.
                curve = .init(x1: curve.x1, y1: curve.y1, x2: curve.x2, y2: curve.y2)
            }
            g.applyEdgeBehavior(to: &bounds.edgeBehavior)
        }
        set("highZoomPitchExtension", &s.highZoomPitchExtension)
        set("highZoomPitchExtensionStartZoom", &s.highZoomPitchExtensionStartZoom)
        set("highZoomPitchExtensionEndZoom", &s.highZoomPitchExtensionEndZoom)
        set("extraHighZoomPitchExtension", &s.extraHighZoomPitchExtension)
        set("extraHighZoomPitchExtensionStartZoom", &s.extraHighZoomPitchExtensionStartZoom)
        set("extraHighZoomPitchExtensionEndZoom", &s.extraHighZoomPitchExtensionEndZoom)
        set("gesturePanTranslationScale", &s.gesturePanTranslationScale)
        set("worldPanSensitivity", &s.worldPanSensitivity)
        set("worldPanSpeed", &s.worldPanSpeed)
        set("pinchZoomFactor", &s.pinchZoomFactor)
        set("pinchZoomVelocityFactor", &s.pinchZoomVelocityFactor)
        set("pinchZoomVelocityLimit", &s.pinchZoomVelocityLimit)
        set("zoomAnchorFactor", &s.zoomAnchorFactor)
        set("dragZoomFactor", &s.dragZoomFactor)
        set("dragZoomVelocityFactor", &s.dragZoomVelocityFactor)
        set("dragZoomVelocityLimit", &s.dragZoomVelocityLimit)
        set("rotationGestureSensitivity", &s.rotationGestureSensitivity)
        set("isDoubleTapZoomEnabled", &s.isDoubleTapZoomEnabled)
        set("tapMovementTolerancePoints", &s.tapMovementTolerancePoints)
        set("tiltGestureSensitivity", &s.tiltGestureSensitivity)
        set("globePanInertiaEnabled", &s.globePanInertiaEnabled)
        set("globePanInertiaHalfLife", &s.globePanInertiaHalfLife)
        set("globePanInertiaActivationVelocity", &s.globePanInertiaActivationVelocity)
        set("globePanInertiaStopVelocity", &s.globePanInertiaStopVelocity)
        set("globePanInertiaMaxInitialVelocity", &s.globePanInertiaMaxInitialVelocity)
        set("pitchFollowEnabled", &s.pitchFollowEnabled)
        set("pitchFollowHalfLife", &s.pitchFollowHalfLife)
        set("bearingFollowEnabled", &s.bearingFollowEnabled)
        set("bearingFollowHalfLife", &s.bearingFollowHalfLife)
        set("animatedZoomHalfLife", &s.animatedZoomHalfLife)
        group("controlZones", &s.controlZones) { g, zones in
            g.set("isPitchZoneEnabled", &zones.isPitchZoneEnabled)
            g.set("isZoomZoneEnabled", &zones.isZoomZoneEnabled)
        }
    }

    private func applyCoordinate(to coordinate: inout GeoCoordinate) {
        set("latitude", &coordinate.latitude)
        set("longitude", &coordinate.longitude)
    }

    private func applyEdgeBehavior(to behavior: inout ImmersiveMapSettings.CameraSettings.Bounds.EdgeBehavior) {
        let currentKind: String
        var current = (maximumStretch: 200.0, pullHalfLife: 0.35, pullProgression: 2.0)
        switch behavior {
        case .hard:
            currentKind = "hard"
        case .elastic(let maximumStretch, let pullHalfLife, let pullProgression):
            currentKind = "elastic"
            current = (maximumStretch, pullHalfLife, pullProgression)
        }
        union("edgeBehavior", &behavior, kind: currentKind) { kind, g, _, behavior in
            switch kind {
            case "elastic":
                g.set("maximumStretch", &current.maximumStretch)
                g.set("pullHalfLife", &current.pullHalfLife)
                g.set("pullProgression", &current.pullProgression)
                behavior = .elastic(maximumStretch: current.maximumStretch,
                                    pullHalfLife: current.pullHalfLife,
                                    pullProgression: current.pullProgression)
            default:
                behavior = .hard
            }
        }
    }

    // MARK: - Tiles

    private func applyTiles(to s: inout ImmersiveMapSettings.TileSettings) {
        group("coverage", &s.coverage) { g, coverage in
            g.set("maximumZoomLevel", &coverage.maximumZoomLevel)
            // The archive's own depth is read from its header by the map,
            // never set by a file.
            g.ignore("archiveMaximumZoomLevel")
            g.set("rasterBandMarginShare", &coverage.rasterBandMarginShare)
        }
        group("network", &s.network) { g, network in g.applyNetwork(to: &network) }
        group("cache", &s.cache) { g, cache in
            g.set("clearDiskCachesOnLaunch", &cache.clearDiskCachesOnLaunch)
            g.set("preparedTileCacheEnabled", &cache.preparedTileCacheEnabled)
            g.set("preparedDiskCompressionEnabled", &cache.preparedDiskCompressionEnabled)
            g.set("preparedDiskTimeToLive", &cache.preparedDiskTimeToLive)
            g.set("preparedDiskCacheSizeInBytes", &cache.preparedDiskCacheSizeInBytes)
        }
        group("parsing", &s.parsing) { g, parsing in
            g.set("addTestBorders", &parsing.addTestBorders)
            g.set("maximumConcurrentParses", &parsing.maximumConcurrentParses)
        }
        group("groundFlattening", &s.groundFlattening) { g, flattening in
            g.set("isEnabled", &flattening.isEnabled)
            g.set("fromTileZoom", &flattening.fromTileZoom)
            g.set("grid", &flattening.grid)
            g.set("gridByTileZoom", &flattening.gridByTileZoom)
        }
        group("groundRelief", &s.groundRelief) { g, relief in
            g.set("isEnabled", &relief.isEnabled)
            g.group("source", &relief.source) { g, source in
                g.set("tileURLTemplate", &source.tileURLTemplate)
                g.set("encoding", &source.encoding)
                g.set("credit", &source.credit)
            }
            g.set("exaggeration", &relief.exaggeration)
            g.set("appearZoom", &relief.appearZoom)
            g.set("collapseZoom", &relief.collapseZoom)
            g.set("collapsesWhereTerrainIsMissing", &relief.collapsesWhereTerrainIsMissing)
            g.set("transitionSeconds", &relief.transitionSeconds)
            g.set("minimumSourceZoom", &relief.minimumSourceZoom)
            g.set("cameraTerrainZoom", &relief.cameraTerrainZoom)
            g.set("displacementMaximumZoom", &relief.displacementMaximumZoom)
            g.set("maximumConcurrentLoads", &relief.maximumConcurrentLoads)
            g.set("releasedCacheBytes", &relief.releasedCacheBytes)
            g.set("cameraClearanceMetres", &relief.cameraClearanceMetres)
            g.set("castsShadows", &relief.castsShadows)
            g.group("surroundings", &relief.surroundings) { g, surroundings in
                g.set("sampleRadiusMetres", &surroundings.sampleRadiusMetres)
                g.set("plainBelowMetres", &surroundings.plainBelowMetres)
                g.set("mountainsAboveMetres", &surroundings.mountainsAboveMetres)
                g.set("smoothingHalfLife", &surroundings.smoothingHalfLife)
            }
        }
        group("rasterization", &s.rasterization) { g, rasterization in
            g.set("maximumAnisotropy", &rasterization.maximumAnisotropy)
            g.set("mipLevelBias", &rasterization.mipLevelBias)
        }
        group("overview", &s.overview) { g, overview in
            g.set("isEnabled", &overview.isEnabled)
            g.set("creditMaximumZoom", &overview.creditMaximumZoom)
            g.applyOverviewSource(to: &overview.source)
        }
    }

    /// The overview's archive: the engine's own, one carried in the file
    /// (kept in a file of the engine's, `StyleFileAssetStore`), or one at
    /// a URL. The engine holds the last two as one, an archive at a URL.
    private func applyOverviewSource(to source: inout ImmersiveMapOverviewSource) {
        var currentURL = ""
        let currentKind: String
        switch source {
        case .builtIn:
            currentKind = "builtIn"
        case .archive(let url):
            currentKind = "url"
            currentURL = url.absoluteString
        }
        union("source", &source, kind: currentKind) { kind, g, sameKind, source in
            switch kind {
            case "asset":
                var name = ""
                g.set("name", &name)
                if let url = g.application.assets[name] {
                    source = .archive(url)
                } else {
                    g.problem(ImmersiveMapStyleFileProblem.join(g.path, "name"), "the file carries no asset named \"\(name)\"")
                }
            case "url":
                var text = sameKind ? currentURL : ""
                g.set("url", &text)
                if let url = URL(string: text), url.scheme != nil {
                    source = .archive(url)
                } else {
                    g.problem(ImmersiveMapStyleFileProblem.join(g.path, "url"), "\"\(text)\" is not a URL")
                }
            default:
                source = .builtIn
            }
        }
    }

    /// The schema states the tile source as its three values (the address,
    /// its deepest zoom, and an archive that takes the place of both), the
    /// engine as one `ImmersiveMapTileSource`.
    private func applyNetwork(to network: inout ImmersiveMapSettings.TileSettings.NetworkSettings) {
        set("maxConcurrentFetches", &network.maxConcurrentFetches)
        set("pendingRequestQueueCapacity", &network.pendingRequestQueueCapacity)
        var template = ImmersiveMapTilesService.tileURLTemplate
        var maximumZoom = ImmersiveMapTilesService.maximumTileZoomLevel
        var archive: URL?
        switch network.tileSource {
        case .archive(let url):
            archive = url
        case .tileURLTemplate(let address, let zoom):
            template = address
            maximumZoom = zoom
        }
        let changes = ["tileURLTemplate", "tileURLMaximumZoom", "tileArchiveURL"].contains { values[$0] != nil }
        set("tileURLTemplate", &template)
        set("tileURLMaximumZoom", &maximumZoom)
        set("tileArchiveURL", &archive)
        if changes {
            network.tileSource = archive.map { .archive($0) } ?? .tileURLTemplate(template, maximumZoom: maximumZoom)
        }
        set("tileRequestHeaders", &network.tileRequestHeaders)
    }

    // MARK: - Labels

    private func applyLabels(to s: inout ImmersiveMapSettings.LabelSettings) {
        set("isEnabled", &s.isEnabled)
        var code = s.language.code
        group("language", &code) { g, code in g.set("code", &code) }
        if code != s.language.code {
            s.language = .init(code)
        }
        set("fallbackPolicy", &s.fallbackPolicy)
        group("base", &s.base) { g, base in
            g.set("gridCellSizePoints", &base.gridCellSizePoints)
            g.set("fadeInSeconds", &base.fadeInSeconds)
            g.set("fadeOutSeconds", &base.fadeOutSeconds)
            g.set("collisionSpacingPoints", &base.collisionSpacingPoints)
            g.set("perspectiveMinimumScale", &base.perspectiveMinimumScale)
            g.set("localDetailMaximumDistanceMeters", &base.localDetailMaximumDistanceMeters)
        }
        group("road", &s.road) { g, road in
            g.set("maxGlyphTurnRadians", &road.maxGlyphTurnRadians)
            g.set("hidesBehindBuildingsFromZoom", &road.hidesBehindBuildingsFromZoom)
        }
        if let (value, here) = take("glyphs") {
            if let glyphs = textGlyphs(value) {
                s.glyphs = glyphs
            } else {
                problem(here, "the glyphs \(value.string ?? "?") are not ones this app linked: hand them to ImmersiveMapStyleFile (glyphs: [.baked])")
            }
        }
        set("isPrepared", &s.isPrepared)
    }

    /// The glyph source a file names: the system's, which every map has, or
    /// one the app handed the reader.
    private func textGlyphs(_ value: StyleFileValue) -> ImmersiveMapTextGlyphs? {
        guard let literal = value.string else { return nil }
        if literal == ImmersiveMapTextGlyphs.system.identity {
            return .system
        }
        return application.glyphs.first { $0.identity == literal }
    }

    // MARK: - Scene

    private func applyScene(to s: inout ImmersiveMapSettings.SceneSettings) {
        group("space", &s.space) { g, space in
            g.set("clearColor", &space.clearColor)
            g.set("isTransparent", &space.isTransparent)
        }
        group("starfield", &s.starfield) { g, starfield in
            g.set("starCount", &starfield.starCount)
            g.set("sizeMin", &starfield.sizeMin)
            g.set("sizeMax", &starfield.sizeMax)
            g.set("brightnessMin", &starfield.brightnessMin)
            g.set("brightnessMax", &starfield.brightnessMax)
            g.set("near", &starfield.near)
            g.set("far", &starfield.far)
            g.set("radiusScale", &starfield.radiusScale)
        }
        group("light", &s.light) { g, light in
            g.set("direction", &light.direction)
        }
        group("shadows", &s.shadows) { g, shadows in
            g.set("isEnabled", &shadows.isEnabled)
            g.set("strength", &shadows.strength)
            g.set("mapResolution", &shadows.mapResolution)
            g.set("nearCoverageMeters", &shadows.nearCoverageMeters)
            g.set("farCoverageMeters", &shadows.farCoverageMeters)
            g.set("maxCasterHeightMeters", &shadows.maxCasterHeightMeters)
            g.set("normalOffsetTexels", &shadows.normalOffsetTexels)
            g.set("softness", &shadows.softness)
            g.set("tint", &shadows.tint)
        }
        group("atmosphere", &s.atmosphere) { g, atmosphere in
            g.set("isEnabled", &atmosphere.isEnabled)
            g.set("color", &atmosphere.color)
            g.set("intensity", &atmosphere.intensity)
            g.set("thickness", &atmosphere.thickness)
            g.set("sunInfluence", &atmosphere.sunInfluence)
        }
        group("globeLight", &s.globeLight) { g, light in
            g.set("isEnabled", &light.isEnabled)
            g.set("subsolarLatitudeDegrees", &light.subsolarLatitudeDegrees)
            g.set("subsolarLongitudeDegrees", &light.subsolarLongitudeDegrees)
            g.set("strength", &light.strength)
            g.set("terminatorSoftness", &light.terminatorSoftness)
            g.set("nightColor", &light.nightColor)
        }
        group("fog", &s.fog) { g, fog in
            g.set("isEnabled", &fog.isEnabled)
            g.set("skyColor", &fog.skyColor)
            g.set("horizonColor", &fog.horizonColor)
        }
        group("groundFog", &s.groundFog) { g, fog in g.applyGroundFog(to: &fog) }
        optionalGroup("mountainGroundFog", &s.mountainGroundFog, whole: .init()) { g, fog in g.applyGroundFog(to: &fog) }
        group("extrusion", &s.extrusion) { g, extrusion in
            g.set("buildingsMinimumZoom", &extrusion.buildingsMinimumZoom)
            g.set("riseSeconds", &extrusion.riseSeconds)
        }
        group("trees", &s.trees) { g, trees in
            g.set("isEnabled", &trees.isEnabled)
            g.set("minimumZoom", &trees.minimumZoom)
            g.set("fullDensityZoom", &trees.fullDensityZoom)
            g.set("nearDetailZoom", &trees.nearDetailZoom)
            g.set("maximumPerTile", &trees.maximumPerTile)
        }
    }

    private func applyGroundFog(to fog: inout ImmersiveMapSettings.GroundFogSettings) {
        set("isEnabled", &fog.isEnabled)
        set("densityPerKilometer", &fog.densityPerKilometer)
        set("heightMeters", &fog.heightMeters)
        set("startDistanceMeters", &fog.startDistanceMeters)
        set("startSoftnessMeters", &fog.startSoftnessMeters)
        set("color", &fog.color)
        set("maximumOpacity", &fog.maximumOpacity)
        set("veilsBuildings", &fog.veilsBuildings)
        set("takesSkyColor", &fog.takesSkyColor)
        set("heightsFromSeaLevel", &fog.heightsFromSeaLevel)
        set("baseAltitudeMeters", &fog.baseAltitudeMeters)
    }

    // MARK: - Pins

    private func applyPins(to s: inout ImmersiveMapSettings.PinSettings) {
        set("size", &s.size)
        set("sizeScale", &s.sizeScale)
        set("compressedScale", &s.compressedScale)
        set("atlasSizePx", &s.atlasSizePx)
        set("atlasPagesMax", &s.atlasPagesMax)
        applyPinShape(to: &s.shape)
        set("borderWidthPx", &s.borderWidthPx)
        set("borderColor", &s.borderColor)
        set("fillColor", &s.fillColor)
        set("contentInset", &s.contentInset)
        set("beamColor", &s.beamColor)
        set("collisionPaddingPx", &s.collisionPaddingPx)
        set("groupingThreshold", &s.groupingThreshold)
        set("maxOffsetPx", &s.maxOffsetPx)
        set("collisionIterations", &s.collisionIterations)
        set("springK", &s.springK)
        set("smoothing", &s.smoothing)
        set("spreadsApart", &s.spreadsApart)
    }

    /// A pin's shape: a built-in one by its kind, a path as SVG path data,
    /// a picture of the shape by its URL (a `data:` URL, or a file).
    private func applyPinShape(to shape: inout PinShape) {
        let currentKind: String
        switch shape.outline {
        case .bubble: currentKind = "bubble"
        case .paths: currentKind = "paths"
        case .mask: currentKind = "mask"
        case .picture: currentKind = "picture"
        }
        union("shape", &shape, kind: currentKind) { kind, g, sameKind, shape in
            var anchor = sameKind ? shape.anchor : .zero
            var area = sameKind ? shape.pictureArea : .zero
            g.group("anchor", &anchor) { g, point in
                var x = Double(point.x), y = Double(point.y)
                g.set("x", &x)
                g.set("y", &y)
                point = CGPoint(x: x, y: y)
            }
            g.group("pictureArea", &area) { g, rect in
                var x = Double(rect.origin.x), y = Double(rect.origin.y)
                var width = Double(rect.width), height = Double(rect.height)
                g.set("x", &x)
                g.set("y", &y)
                g.set("width", &width)
                g.set("height", &height)
                rect = CGRect(x: x, y: y, width: width, height: height)
            }
            let outline: PinShape.Outline
            switch kind {
            case "paths":
                var paths: [CGPath] = []
                if sameKind, case .paths(let current) = shape.outline {
                    paths = current
                }
                if let (value, here) = g.take("paths") {
                    guard case .array(let items) = value else {
                        g.problem(here, "an array was expected")
                        return
                    }
                    paths = []
                    for (index, item) in items.enumerated() {
                        guard let data = item.string, let path = StyleFileSVGPath.path(data) else {
                            g.problem("\(here)[\(index)]", "SVG path data was expected")
                            return
                        }
                        paths.append(path)
                    }
                }
                outline = .paths(paths)
            case "mask":
                var image: CGImage?
                if sameKind, case .mask(let current) = shape.outline {
                    image = current
                }
                if let (value, here) = g.take("maskURL") {
                    guard let url = value.string.flatMap(URL.init(string:)), let picture = StyleFilePicture.image(at: url) else {
                        g.problem(here, "the picture of a data: URL or a file was expected")
                        return
                    }
                    image = picture
                }
                guard let image else { return }
                outline = .mask(image)
            case "picture":
                outline = .picture
            default:
                outline = .bubble
            }
            shape = PinShape(outline: outline,
                             anchor: CGPoint(x: min(max(anchor.x, 0), 1), y: min(max(anchor.y, 0), 1)),
                             pictureArea: area)
        }
    }

    // MARK: - Attribution

    private func applyAttribution(to s: inout ImmersiveMapSettings.AttributionSettings) {
        set("isVisible", &s.isVisible)
        set("size", &s.size)
        set("position", &s.position)
        set("margin", &s.margin)
        set("respectsBottomSafeArea", &s.respectsBottomSafeArea)
        set("textColor", &s.textColor)
        set("emphasizesLeadingCredit", &s.emphasizesLeadingCredit)
        set("isProvidedExternally", &s.isProvidedExternally)
        set("showsEngineCredit", &s.showsEngineCredit)
        optionalGroup("attributionOverride", &s.attributionOverride, whole: .none) { g, attribution in
            g.list("credits", &attribution.credits, whole: { ImmersiveMapAttribution.Credit("") }) { g, credit in
                g.set("text", &credit.text)
                if let (value, here) = g.take("zoomRange") {
                    if value == .null {
                        credit.zoomRange = nil
                    } else if let lower = value.object?["lowerBound"]?.number,
                              let upper = value.object?["upperBound"]?.number, lower <= upper {
                        credit.zoomRange = lower..<upper
                    } else {
                        g.problem(here, "a lower and an upper bound, the lower no greater, were expected")
                    }
                }
            }
            g.set("linkURL", &attribution.linkURL)
        }
        set("scrollsWhenOverflowing", &s.scrollsWhenOverflowing)
        set("scrollSpeed", &s.scrollSpeed)
        set("scrollPauseSeconds", &s.scrollPauseSeconds)
    }

    // MARK: - Tile grid

    private func applyTileGrid(to s: inout ImmersiveMapSettings.TileGridSettings) {
        if let (value, here) = take("zoomRange") {
            if case .array(let pair) = value, pair.count == 2,
               let lower = pair[0].number.flatMap({ Int(styleFile: .number($0)) }),
               let upper = pair[1].number.flatMap({ Int(styleFile: .number($0)) }), lower <= upper {
                s.zoomRange = lower...upper
            } else {
                problem(here, "two whole zooms, the first no greater, were expected")
            }
        }
        set("minimumTileScreenPoints", &s.minimumTileScreenPoints)
        set("labelMinimumTileScreenPoints", &s.labelMinimumTileScreenPoints)
        set("maximumDrawnTiles", &s.maximumDrawnTiles)
        set("lineColor", &s.lineColor)
        set("lineWidthPoints", &s.lineWidthPoints)
        set("labelColor", &s.labelColor)
        set("labelHaloColor", &s.labelHaloColor)
        set("labelHaloWidthPoints", &s.labelHaloWidthPoints)
        set("selectedFillColor", &s.selectedFillColor)
        set("labelFormat", &s.labelFormat)
        set("labelMaximumWidthShare", &s.labelMaximumWidthShare)
        set("labelMaximumHeightShare", &s.labelMaximumHeightShare)
        set("isTapSelectionEnabled", &s.isTapSelectionEnabled)
        set("selectionGesture", &s.selectionGesture)
        set("selectionMode", &s.selectionMode)
        set("selectionLimit", &s.selectionLimit)
        optionalGroup("selectableBounds", &s.selectableBounds,
                      whole: .init(southWest: GeoCoordinate(latitude: 0, longitude: 0),
                                   northEast: GeoCoordinate(latitude: 0, longitude: 0))) { g, bounds in
            g.group("southWest", &bounds.southWest) { g, c in g.applyCoordinate(to: &c) }
            g.group("northEast", &bounds.northEast) { g, c in g.applyCoordinate(to: &c) }
        }
    }
}
