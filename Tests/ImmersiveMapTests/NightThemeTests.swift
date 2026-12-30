// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// The map of a night out of the box: the style file the engine ships
/// (`ImmersiveMapStyleFile.night`), the night palette and the night's air.
final class NightThemeTests: XCTestCase {
    /// The night's settings: the file over the defaults.
    private static let nightSettings = ImmersiveMapSettings.night
    /// The night's theme, as the file sets it.
    private static let night: ProtomapsBasemapTheme = nightSettings.mapStyle.basemapTheme ?? .day

    /// The night with the day's tones of the buildings. Whether a building
    /// takes a tone of its own is baked into a tile, and it is the one thing
    /// of the kind the two files may set apart.
    private static let nightInTheDaysTones: ProtomapsBasemapTheme = {
        var theme = night
        theme.features.buildingTones = ProtomapsBasemapTheme.day.features.buildingTones
        return theme
    }()

    /// The night is its own palette over the day's tiles: a dark land
    /// and water, light grey labels, the globe's biomes sunk into the dark,
    /// with the day's metrics and visibility.
    func testTheNightPaletteIsDarkOverTheDaysTiles() throws {
        let day = ProtomapsBasemapTheme.day
        let night = Self.night

        XCTAssertEqual(Self.nightInTheDaysTones.cacheFingerprint, day.cacheFingerprint)
        XCTAssertLessThan(night.layers.land.streets.x + night.layers.land.streets.y + night.layers.land.streets.z, 0.5)
        XCTAssertLessThan(night.layers.water.streets.y, day.layers.water.streets.y)
        XCTAssertGreaterThan(night.labels.city.fillColor.streets.x, 0.75, "Labels are light on the dark")
        XCTAssertLessThan(night.labels.city.fillColor.streets.x, 0.9, "but never white, a lamp on a dark map")
        XCTAssertGreaterThan(night.labels.city.fillColor.streets.x, night.labels.town.fillColor.streets.x, "Graded as the day's greys")
        XCTAssertGreaterThan(night.labels.town.fillColor.streets.x, night.labels.district.fillColor.streets.x)
        XCTAssertLessThan(night.labels.city.strokeColor.streets.x, 0.1)
        XCTAssertLessThan(night.layers.biomes.temperateBroadleafForest.streets.y, day.layers.biomes.temperateBroadleafForest.streets.y * 0.5,
                          "The biomes sink into the night")
        let forest = night.layers.biomes.temperateBroadleafForest.streets
        let desert = night.layers.biomes.desert.streets
        XCTAssertGreaterThan(forest.y - forest.x, desert.y - desert.x, "A forest stays a greener dark than a desert")
        XCTAssertEqual(night.roadMetrics, day.roadMetrics, "The night changes colours, not the road metrics")
        let plate = try XCTUnwrap(night.routeShields.fallback)
        XCTAssertLessThan(plate.fillColor.streets.x, 0.6, "A white plate is a grey one in the night")
        XCTAssertGreaterThan(plate.fillColor.streets.x, 0.4)
        XCTAssertLessThan(plate.borderColor.streets.x, plate.fillColor.streets.x, "The edge does not ring the plate")
        let food = night.labels.poiCategories.food.streets
        XCTAssertLessThan(food.x, day.labels.poiCategories.food.streets.x * 0.6, "The POI plates are sunk too")
        XCTAssertGreaterThan(food.x, food.z * 2, "and keep their hue")
        XCTAssertEqual(plate.textColor.streets, day.routeShields.fallback?.textColor.streets, "A dark number stays")
        let russia = try XCTUnwrap(night.routeShields.rules.first { $0.network == "ru:national" }?.appearance)
        let dayRussia = try XCTUnwrap(day.routeShields.rules.first { $0.network == "ru:national" }?.appearance)
        XCTAssertLessThan(russia.fillColor.streets.x, dayRussia.fillColor.streets.x, "The red plate is a dark red")
        XCTAssertGreaterThan(russia.fillColor.streets.x, russia.fillColor.streets.y * 3, "and still red")
        XCTAssertLessThan(russia.textColor.streets.x, 1, "The white number a shade under white")
        XCTAssertEqual(night.routeShields.rules.map(\.network), day.routeShields.rules.map(\.network))
        XCTAssertEqual(night.routeShields.minimumTileZoom, day.routeShields.minimumTileZoom)
        XCTAssertEqual(night.labelVisibility, day.labelVisibility)
        XCTAssertEqual(night.baseColors.map, night.layers.land, "What no tile paints follows the night's land")
    }

    /// The night is the map's, not the planet's, which its file says by the
    /// stops of its colours: the day's up to where its globe starts to hand
    /// its air over, the night's own from where it has.
    func testTheCountryViewOfTheNightIsTheDays() {
        let day = ProtomapsBasemapTheme.day
        let night = Self.night
        let tones: [KeyPath<ProtomapsBasemapTheme, ImmersiveMapRGBACurve>] = [
            \.layers.land, \.layers.water, \.layers.ice, \.layers.boundary, \.layers.overviewRoads.major,
            \.layers.biomes.temperateBroadleafForest, \.layers.biomes.forestCover
        ]
        for tone in tones {
            XCTAssertEqual(night[keyPath: tone].stops.map(\.zoom), [6.7, 6.9])
            XCTAssertEqual(night[keyPath: tone].country, day[keyPath: tone].country)
            XCTAssertNotEqual(night[keyPath: tone].streets, day[keyPath: tone].streets)
        }
        XCTAssertEqual(night.labels.country.fillColor.country, day.labels.country.fillColor.country)
        XCTAssertNotEqual(night.labels.country.fillColor.streets, day.labels.country.fillColor.streets)
        XCTAssertEqual(night.baseColors.northCap.country, day.layers.water.country, "The caps follow")
        XCTAssertEqual(night.baseColors.southCap.country, day.layers.ice.country)
    }

    /// A feature draws in its theme's colour with the stops the theme gives
    /// it, a fill, a stroke and a name alike.
    func testAFeatureDrawsInTheStopsOfItsColour() throws {
        let theme = Self.night
        let style = ProtomapsBasemapDefaultMapStyle(theme: theme)
        let palette = style.palette
        let forest = style.biomeStyle(kind: "temperate_broadleaf_forest", tileZoom: 3)
        XCTAssertEqual(palette[forest.color].color, theme.layers.biomes.temperateBroadleafForest)
        let border = style.boundaryStyle(kind: "country", props: [:], tileZoom: 3)
        XCTAssertEqual(palette[border.color].color.stops.map(\.zoom), theme.layers.boundary.stops.map(\.zoom))
        let country = try XCTUnwrap(style.placeLabelStyle(kind: "country", kindDetail: nil, props: [:]).labelTextStyle)
        for zoom in [3.0, 6.8, 14] {
            XCTAssertEqual(palette[country.fillColor].resolved(atZoom: zoom),
                           SIMD4<Float>(theme.labels.country.fillColor.value(atZoom: zoom), 1))
        }
    }

    /// The labels read the frame's colours by their palette's places, RGB
    /// alone, and a place the palette has not is transparent.
    func testALabelReadsTheFramesColours() {
        var frame = TilePaletteFrame()
        frame.colors = [SIMD4<Float>(0, 0, 0, 0), SIMD4<Float>(1, 0, 0, 1), SIMD4<Float>(0.2, 0.4, 0.6, 0.5)]
        XCTAssertEqual(frame.rgb(ImmersiveMapColorID(index: 2)), SIMD3<Float>(0.2, 0.4, 0.6))
        XCTAssertEqual(frame.color(ImmersiveMapColorID(index: 9)), SIMD4<Float>(repeating: 0))
    }

    /// Day and night are one map in two sets of colours: with the buildings'
    /// tones alike the night draws from the day's prepared tiles, and the
    /// switch applies to an open map. The tones alone set the tiles apart.
    func testTheNightIsTheDayRecoloured() {
        let day = AnyImmersiveMapMapStyle(ProtomapsBasemapMapStyle(theme: .day))
        let night = AnyImmersiveMapMapStyle(ProtomapsBasemapMapStyle(theme: Self.nightInTheDaysTones))
        XCTAssertEqual(Self.nightInTheDaysTones.cacheFingerprint, ProtomapsBasemapTheme.day.cacheFingerprint)
        XCTAssertTrue(day.preparesTilesAlike(night))
        XCTAssertNotEqual(day, night)
        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: ImmersiveMapSettings.day.mapStyle(ProtomapsBasemapMapStyle(theme: .day)),
                                                                   to: ImmersiveMapSettings.day.mapStyle(ProtomapsBasemapMapStyle(theme: Self.nightInTheDaysTones)))
        XCTAssertEqual(plan.actions, [.liveApply])
        var otherTones = ProtomapsBasemapTheme.day
        otherTones.features.buildingTones.toggle()
        XCTAssertNotEqual(otherTones.cacheFingerprint, ProtomapsBasemapTheme.day.cacheFingerprint)
    }

    /// The one file sets the palette and the scene, its air and the models'
    /// darkness, and nothing of the camera, the tiles or the controls.
    func testTheNightFileSetsThePaletteTheAirAndTheModelsDarkness() {
        let night = Self.nightSettings
        XCTAssertNotEqual(night.mapStyle, ImmersiveMapSettings.day.mapStyle)
        XCTAssertEqual(night.scene.fog.skyColor, [0.03, 0.05, 0.11])
        XCTAssertEqual(night.scene.fog.horizonColor, [0.09, 0.12, 0.22])
        XCTAssertNil(night.scene.groundFog.color, "The ground fog follows the night's horizon")
        XCTAssertEqual(night.mapStyle.frameLook.treePalettes[0].trunkColor, [0.14, 0.12, 0.11])
        var rest = night
        rest.mapStyle = ImmersiveMapSettings.day.mapStyle
        rest.scene = ImmersiveMapSettings.day.scene
        XCTAssertEqual(night.scene.modelLighting.darkness, 1)
        XCTAssertTrue(rest == ImmersiveMapSettings.day, "And nothing else")
    }

    /// The night is a change of style that the frame reads, the palette
    /// and the air alike, so with the buildings' tones alike it applies live with no tile
    /// prepared again.
    func testTheNightIsAStyleChangeForThePlanner() {
        let day = ImmersiveMapSettings.day
        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: day, to: Self.nightSettings.mapStyle(ProtomapsBasemapMapStyle(theme: Self.nightInTheDaysTones)))

        XCTAssertTrue(plan.changedDomains.contains(.style))
        XCTAssertFalse(plan.actions.contains(.rebuildPreparedData))
        XCTAssertFalse(plan.requiresRendererRecreation)
    }
}
