// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
@testable import ImmersiveMapBakedText
import Mvt
import XCTest

/// The choice of where the glyphs come from (`ImmersiveMapTextGlyphs`):
/// what a map shows of a name in a script the baked atlases do not hold,
/// and what the choice changes behind the map.
final class TextGlyphSourceChoiceTests: XCTestCase {
    private func beijing() -> ImmersiveMapLabelFacts {
        ProtomapsBasemapSchema().facts(layerName: "places",
                                       properties: ["name": .string("北京市"), "name:en": .string("Beijing")],
                                       tile: Tile(x: 0, y: 0, z: 10)).label ?? ImmersiveMapLabelFacts()
    }

    /// Issue 68: a map that asks for the local names showed "Beijing" for
    /// 北京市, since the atlas had no glyph for its characters.
    func testTheSystemsGlyphsShowAChineseCityByItsOwnName() {
        let chinese = VectorTileLabelLanguagePreferences.from(settingsLanguage: .init("zh"),
                                                              fallbackPolicy: .localFirst)
        let english = VectorTileLabelLanguagePreferences.from(settingsLanguage: .english)
        let system = VectorTileLabelTextResolver(glyphCoverage: ImmersiveMapTextGlyphs.system.makeSource().glyphCoverage)
        let baked = VectorTileLabelTextResolver(glyphCoverage: ImmersiveMapTextGlyphs.baked.makeSource().glyphCoverage)

        XCTAssertEqual(system.resolveText(label: beijing(), preferences: chinese), "北京市")
        XCTAssertEqual(baked.resolveText(label: beijing(), preferences: chinese), "Beijing",
                       "The baked atlases hold no Chinese, and fall back to the name they can draw")
        XCTAssertEqual(system.resolveText(label: beijing(), preferences: english), "Beijing",
                       "A map in English still reads in English")
    }

    /// A language with two ways of writing is asked for by its whole code
    /// first: the basemap has `name:zh-Hans` and `name:zh-Hant`.
    func testTraditionalAndSimplifiedChineseAreToldApart() {
        let taipei = ProtomapsBasemapSchema().facts(layerName: "places",
                                                    properties: ["name": .string("臺北市"),
                                                                 "name:en": .string("Taipei"),
                                                                 "name:zh-Hans": .string("台北市"),
                                                                 "name:zh-Hant": .string("臺北市")],
                                                    tile: Tile(x: 0, y: 0, z: 10)).label ?? ImmersiveMapLabelFacts()
        let resolver = VectorTileLabelTextResolver(glyphCoverage: .everything)

        XCTAssertEqual(resolver.resolveText(label: taipei, preferences: .from(settingsLanguage: .chineseSimplified)),
                       "台北市")
        XCTAssertEqual(resolver.resolveText(label: taipei, preferences: .from(settingsLanguage: .chineseTraditional)),
                       "臺北市")
        XCTAssertEqual(resolver.resolveText(label: taipei, preferences: .from(settingsLanguage: .init("zh"))),
                       "台北市", "The language alone takes the first of its spellings")
        XCTAssertEqual(resolver.resolveText(label: beijing(), preferences: .from(settingsLanguage: .chineseTraditional)),
                       "Beijing", "No Chinese name at all: the chain goes on")
    }

    func testThePresetsAreDistinctLanguagesWithNames() {
        let presets = ImmersiveMapSettings.LabelLanguage.presets

        XCTAssertEqual(Set(presets).count, presets.count)
        XCTAssertEqual(presets.count, 41)
        XCTAssertTrue(presets.contains(.japanese))
        XCTAssertEqual(ImmersiveMapSettings.LabelLanguage.chineseTraditional.code, "zh-hant")
        XCTAssertEqual(ImmersiveMapSettings.LabelLanguage.chineseTraditional.nameFieldSuffix, "zh")
        for language in presets {
            XCTAssertFalse(language.localizedName.isEmpty, language.code)
            XCTAssertNotEqual(language.localizedName, language.code, "The system names \(language.code)")
        }
        XCTAssertEqual(ImmersiveMapSettings.LabelLanguage.german.localizedName, "Deutsch")
    }

    func testTheSystemsGlyphsAreTheDefaultAndTheBakedOnesAChoice() {
        XCTAssertEqual(ImmersiveMapSettings.default.labels.glyphs, .system)
        XCTAssertEqual(ImmersiveMapSettings.default.labels(glyphs: .baked).labels.glyphs, .baked)
        XCTAssertEqual(ImmersiveMapSettings.default.labels(isEnabled: false).labels.glyphs, .system,
                       "A value left out is left as it was")
        XCTAssertNotEqual(ImmersiveMapTextGlyphs.system, .baked)
        XCTAssertTrue(ImmersiveMapTextGlyphs.baked.makeSource() is BakedGlyphSource, "The tests carry the atlases")
    }

    /// A tile prepared with one source names glyphs the other does not
    /// have, so the two never share a prepared tile.
    func testEachSourcePreparesTilesOfItsOwn() {
        let system = TextLayout(source: ImmersiveMapTextGlyphs.system.makeSource())
        let baked = TextLayout(source: ImmersiveMapTextGlyphs.baked.makeSource())

        XCTAssertNotEqual(system.preparedTileTextRevision, baked.preparedTileTextRevision)
        XCTAssertEqual(system.preparedTileTextRevision,
                       TextLayout(source: CoreTextGlyphSource()).preparedTileTextRevision)
    }

    func testChangingTheSourceRebuildsThePreparedTiles() {
        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: .default,
                                                               to: ImmersiveMapSettings.default.labels(glyphs: .baked))

        XCTAssertTrue(plan.actions.contains(.rebuildPreparedData))
        XCTAssertTrue(plan.actions.contains(.recreateRenderer))
    }
}
