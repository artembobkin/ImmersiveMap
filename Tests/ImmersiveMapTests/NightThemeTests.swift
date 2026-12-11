// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// The map of a night out of the box: the style file the engine ships
/// (`ImmersiveMapStyleFile.night`), the night palette and the night's air.
final class NightThemeTests: XCTestCase {
    /// The night's settings: the file over the defaults.
    private static let nightSettings = ImmersiveMapSettings.default.styleFile(.night)
    /// The night's theme, as the file sets it.
    private static let night: ProtomapsBasemapTheme = nightSettings.mapStyle.basemapTheme ?? .default

    /// The night is its own palette over the day's tiles: a dark land
    /// and water, light grey labels, the globe's biomes sunk into the dark,
    /// with the day's metrics and visibility.
    func testTheNightPaletteIsDarkOverTheDaysTiles() throws {
        let day = ProtomapsBasemapTheme.default
        let night = Self.night

        XCTAssertEqual(night.cacheFingerprint, day.cacheFingerprint)
        XCTAssertLessThan(night.layers.land.x + night.layers.land.y + night.layers.land.z, 0.5)
        XCTAssertLessThan(night.layers.water.y, day.layers.water.y)
        XCTAssertGreaterThan(night.labels.city.fillColor.x, 0.75, "Labels are light on the dark")
        XCTAssertLessThan(night.labels.city.fillColor.x, 0.9, "but never white, a lamp on a dark map")
        XCTAssertGreaterThan(night.labels.city.fillColor.x, night.labels.town.fillColor.x, "Graded as the day's greys")
        XCTAssertGreaterThan(night.labels.town.fillColor.x, night.labels.district.fillColor.x)
        XCTAssertLessThan(night.labels.city.strokeColor.x, 0.1)
        XCTAssertLessThan(night.layers.biomes.temperateBroadleafForest.y, day.layers.biomes.temperateBroadleafForest.y * 0.5,
                          "The biomes sink into the night")
        let forest = night.layers.biomes.temperateBroadleafForest
        let desert = night.layers.biomes.desert
        XCTAssertGreaterThan(forest.y - forest.x, desert.y - desert.x, "A forest stays a greener dark than a desert")
        XCTAssertEqual(night.roadMetrics, day.roadMetrics, "The night changes colours, not the road metrics")
        let plate = try XCTUnwrap(night.routeShields.fallback)
        XCTAssertLessThan(plate.fillColor.x, 0.6, "A white plate is a grey one in the night")
        XCTAssertGreaterThan(plate.fillColor.x, 0.4)
        XCTAssertLessThan(plate.borderColor.x, plate.fillColor.x, "The edge does not ring the plate")
        let food = night.labels.poiCategories.food
        XCTAssertLessThan(food.x, day.labels.poiCategories.food.x * 0.6, "The POI plates are sunk too")
        XCTAssertGreaterThan(food.x, food.z * 2, "and keep their hue")
        XCTAssertEqual(plate.textColor, day.routeShields.fallback?.textColor, "A dark number stays")
        let russia = try XCTUnwrap(night.routeShields.rules.first { $0.network == "ru:national" }?.appearance)
        let dayRussia = try XCTUnwrap(day.routeShields.rules.first { $0.network == "ru:national" }?.appearance)
        XCTAssertLessThan(russia.fillColor.x, dayRussia.fillColor.x, "The red plate is a dark red")
        XCTAssertGreaterThan(russia.fillColor.x, russia.fillColor.y * 3, "and still red")
        XCTAssertLessThan(russia.textColor.x, 1, "The white number a shade under white")
        XCTAssertEqual(night.routeShields.rules.map(\.network), day.routeShields.rules.map(\.network))
        XCTAssertEqual(night.routeShields.minimumTileZoom, day.routeShields.minimumTileZoom)
        XCTAssertEqual(night.labelVisibility, day.labelVisibility)
        XCTAssertEqual(night.baseColors.map, night.layers.land, "What no tile paints follows the night's land")
    }

    /// The night is the map's, not the planet's: the globe wears the day's
    /// palette, its caps included, and the palette is part of the tiles'
    /// identity.
    func testTheGlobeOfTheNightIsTheDays() {
        let day = ProtomapsBasemapTheme.default
        let night = Self.night

        XCTAssertEqual(night.globeLayers, day.layers)
        XCTAssertEqual(night.globeLabels, day.labels, "The globe's names are the day's lettering")
        XCTAssertNil(day.globeLayers, "The day's globe is the day's own palette")
        XCTAssertNil(day.globeLabels)
        let planetLetteredByNight = night.apply { $0.globeLabels = nil }
        XCTAssertEqual(planetLetteredByNight.cacheFingerprint, night.cacheFingerprint,
                       "The globe's labels are the palette's, read by the frame")
        XCTAssertNotEqual(ProtomapsBasemapDefaultMapStyle(theme: planetLetteredByNight).palette,
                          ProtomapsBasemapDefaultMapStyle(theme: night).palette)
        let ownLettering = day.globeLabels { $0.country.fillColor = SIMD3<Float>(1, 0, 1) }
        XCTAssertEqual(ownLettering.globeLabels?.country.fillColor, SIMD3<Float>(1, 0, 1))
        XCTAssertEqual(ownLettering.globeLabels?.city, day.labels.city, "The builder starts from the plane's labels")
        XCTAssertEqual(night.baseColors.northCap, day.layers.water, "The caps are the globe's")
        XCTAssertEqual(night.baseColors.southCap, day.layers.ice)
        let planetOfTheNight = night.apply { $0.globeLayers = nil }
        XCTAssertEqual(planetOfTheNight.cacheFingerprint, night.cacheFingerprint,
                       "The globe's colours are the palette's, read by the frame, not baked into the tiles")
        XCTAssertNotEqual(ProtomapsBasemapDefaultMapStyle(theme: planetOfTheNight).palette,
                          ProtomapsBasemapDefaultMapStyle(theme: night).palette)
        let ownGlobe = day.globeLayers { $0.water = SIMD4<Float>(1, 0, 1, 1) }
        XCTAssertEqual(ownGlobe.globeLayers?.water, SIMD4<Float>(1, 0, 1, 1))
        XCTAssertEqual(ownGlobe.globeLayers?.land, day.layers.land, "The builder starts from the plane's palette")
    }

    /// Every fill and stroke of the overview zooms states the day's colour
    /// as what it wears on the globe, under the night's own for the plane,
    /// and a theme without a globe palette states none.
    func testTheNightsGroundWearsTheDaysColoursOnTheGlobe() throws {
        let day = ProtomapsBasemapTheme.default
        let night = ProtomapsBasemapDefaultMapStyle(theme: Self.night)
        func fill(_ style: FeatureStyle, of mapStyle: ProtomapsBasemapDefaultMapStyle) throws -> ImmersiveMapPaletteColor {
            guard case .fill(let fill) = style else { throw XCTSkip("not a fill") }
            return mapStyle.palette[fill.color]
        }
        func line(_ style: FeatureStyle, of mapStyle: ProtomapsBasemapDefaultMapStyle) throws -> ImmersiveMapPaletteColor {
            guard case .line(let line) = style else { throw XCTSkip("not a line") }
            return mapStyle.palette[line.pass.color]
        }
        func rgb(_ color: SIMD4<Float>) -> SIMD3<Float> { SIMD3<Float>(color.x, color.y, color.z) }

        let forest = try fill(night.biomeStyle(kind: "temperate_broadleaf_forest", tileZoom: 3), of: night)
        XCTAssertEqual(forest.color, Self.night.layers.biomes.temperateBroadleafForest)
        XCTAssertEqual(forest.globeColor, rgb(day.layers.biomes.temperateBroadleafForest))
        let lake = try fill(night.overviewLakeStyle(tileZoom: 0), of: night)
        XCTAssertEqual(lake.globeColor, rgb(day.layers.water))
        let ocean = try fill(night.makeStyle(data: DetFeatureStyleData(layerName: "water", properties: [:],
                                                                       tile: Tile(x: 0, y: 0, z: 2))), of: night)
        XCTAssertEqual(ocean.color, Self.night.layers.water)
        XCTAssertEqual(ocean.globeColor, rgb(day.layers.water))
        let earth = try fill(night.makeStyle(data: DetFeatureStyleData(layerName: "earth", properties: [:],
                                                                       tile: Tile(x: 0, y: 0, z: 2))), of: night)
        XCTAssertEqual(earth.globeColor, rgb(day.layers.land))
        let cover = try fill(night.landcoverStyle(kind: "forest", tileZoom: 4), of: night)
        XCTAssertEqual(cover.globeColor, rgb(day.layers.biomes.forestCover))
        let highway = try line(night.overviewRoadNetworkStyle(rank: 1, tileZoom: 3), of: night)
        XCTAssertEqual(highway.globeColor, rgb(day.layers.overviewRoads.major))
        let border = try line(night.boundaryStyle(kind: "country", props: [:], tileZoom: 3), of: night)
        XCTAssertEqual(border.globeColor,
                       rgb(ProtomapsBasemapColor.softenedBoundaryColor(day.layers.boundary, towardWhite: 0.15, alpha: 0.55)))

        let dayStyle = ProtomapsBasemapDefaultMapStyle(theme: day)
        XCTAssertNil(try fill(dayStyle.biomeStyle(kind: "desert", tileZoom: 3), of: dayStyle).globeColor)
        XCTAssertNil(try fill(dayStyle.overviewLakeStyle(tileZoom: 0), of: dayStyle).globeColor)
        XCTAssertNil(try line(dayStyle.boundaryStyle(kind: "country", props: [:], tileZoom: 3), of: dayStyle).globeColor)
    }

    /// The names state the day's fill and halo as the colours they wear
    /// on the globe, in the night's own size and weight, and a POI's plate
    /// and a theme without globe labels state none.
    func testTheNightsNamesWearTheDaysLetteringOnTheGlobe() throws {
        let day = ProtomapsBasemapTheme.default
        let night = ProtomapsBasemapDefaultMapStyle(theme: Self.night)
        func text(_ style: FeatureStyle) throws -> LabelTextStyle {
            guard case .pointLabel(let label) = style else { throw XCTSkip("not a label") }
            return label.text
        }
        let palette = night.palette

        let country = try text(night.placeLabelStyle(kind: "country", kindDetail: nil, props: [:]))
        XCTAssertEqual(palette[country.fillColor].color,
                       SIMD4<Float>(Self.night.labels.country.fillColor, 1))
        XCTAssertEqual(palette[country.fillColor].globeColor, day.labels.country.fillColor)
        XCTAssertEqual(palette[country.strokeColor].globeColor, day.labels.country.strokeColor)
        let capital = try text(night.placeLabelStyle(kind: "locality", kindDetail: "city", props: ["capital": .string("yes")]))
        XCTAssertEqual(capital.weight, .bold, "The capital's weight is the night's own rule")
        XCTAssertEqual(palette[capital.fillColor].globeColor, day.labels.city.fillColor)
        let ocean = try text(night.waterLabelStyle(kind: "ocean", props: [:], tileZoom: 0))
        XCTAssertEqual(palette[ocean.fillColor].globeColor, day.labels.water.fillColor)
        let poi = try text(night.poiLabelStyle(kind: "park", props: [:]))
        XCTAssertNil(palette[poi.fillColor].globeColor, "A POI's plate is never on the globe")

        let dayStyle = ProtomapsBasemapDefaultMapStyle(theme: day)
        let dayCountry = try text(dayStyle.placeLabelStyle(kind: "country", kindDetail: nil, props: [:]))
        XCTAssertNil(dayStyle.palette[dayCountry.fillColor].globeColor)
        XCTAssertNil(dayStyle.palette[dayCountry.strokeColor].globeColor)
    }

    /// The labels read the frame's colours by their palette's places, RGB
    /// alone, and a place the palette has not is transparent.
    func testALabelReadsTheFramesColours() {
        var frame = TilePaletteFrame()
        frame.colors = [SIMD4<Float>(0, 0, 0, 0), SIMD4<Float>(1, 0, 0, 1), SIMD4<Float>(0.2, 0.4, 0.6, 0.5)]
        XCTAssertEqual(frame.rgb(ImmersiveMapColorID(index: 2)), SIMD3<Float>(0.2, 0.4, 0.6))
        XCTAssertEqual(frame.color(ImmersiveMapColorID(index: 9)), SIMD4<Float>(repeating: 0))
    }

    /// Day and night are one map in two sets of colours: the night draws
    /// from the day's prepared tiles, and the switch applies to an open map.
    func testTheNightIsTheDayRecoloured() {
        let day = AnyImmersiveMapMapStyle(ProtomapsBasemapMapStyle(theme: .default))
        let night = AnyImmersiveMapMapStyle(ProtomapsBasemapMapStyle(theme: Self.night))
        XCTAssertEqual(Self.night.cacheFingerprint, ProtomapsBasemapTheme.default.cacheFingerprint)
        XCTAssertTrue(day.preparesTilesAlike(night))
        XCTAssertNotEqual(day, night)
        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: ImmersiveMapSettings.default.mapStyle(ProtomapsBasemapMapStyle(theme: .default)),
                                                                   to: ImmersiveMapSettings.default.mapStyle(ProtomapsBasemapMapStyle(theme: Self.night)))
        XCTAssertEqual(plan.actions, [.liveApply])
    }

    /// The one file sets the palette and the air.
    func testTheNightFileSetsThePaletteAndTheAir() {
        let night = Self.nightSettings
        XCTAssertNotEqual(night.mapStyle, ImmersiveMapSettings.default.mapStyle)
        XCTAssertEqual(night.scene.fog.skyColor, SIMD3<Float>(0.03, 0.05, 0.11))
        XCTAssertEqual(night.scene.fog.horizonColor, SIMD3<Float>(0.09, 0.12, 0.22))
        XCTAssertNil(night.scene.groundFog.color, "The ground fog follows the night's horizon")
        XCTAssertEqual(night.mapStyle.frameLook.treePalette.trunkColor, SIMD3<Float>(0.14, 0.12, 0.11))
        var rest = night
        rest.mapStyle = ImmersiveMapSettings.default.mapStyle
        rest.scene.fog = ImmersiveMapSettings.default.scene.fog
        XCTAssertTrue(rest == ImmersiveMapSettings.default, "And nothing else")
    }

    /// The night is a change of style that the frame reads, the palette
    /// and the air alike, so it applies live with no tile prepared again.
    func testTheNightIsAStyleChangeForThePlanner() {
        let day = ImmersiveMapSettings.default
        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: day, to: Self.nightSettings)

        XCTAssertTrue(plan.changedDomains.contains(.style))
        XCTAssertFalse(plan.actions.contains(.rebuildPreparedData))
        XCTAssertFalse(plan.requiresRendererRecreation)
    }
}
