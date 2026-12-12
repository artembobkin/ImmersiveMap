// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// A look and the data it draws are one file: a style file carries the
/// overview's archive as an asset its settings name, or names one by its
/// URL, and the map reads the overview from there.
final class StyleFileAssetTests: XCTestCase {
    private static let archiveBytes: [UInt8] = Array("not a real archive, only its bytes".utf8)

    func testTheOverviewIsReadFromTheArchiveTheFileCarries() throws {
        // The engine keeps a carried archive in a file of its own, the same
        // bytes the same file, whichever style file carries them.
        let url = try StyleFileAssetStore.store(Self.archiveBytes)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertTrue(url.isFileURL)
        XCTAssertEqual(try [UInt8](Data(contentsOf: url)), Self.archiveBytes)
        XCTAssertEqual(try StyleFileAssetStore.store(Self.archiveBytes), url)

        var values = try StyleFileTests.day()
        StyleFileTests.set("tiles.overview.source", .object(["kind": .string("asset"), "name": .string("overview")]), in: &values)
        let built = StyleFileSettingsBuilder(schema: try StyleFileSchema.shared(), glyphs: [], assets: ["overview": url]).build(values)
        XCTAssertEqual(built.problems, [])
        let settings = try XCTUnwrap(built.settings)
        XCTAssertEqual(settings.tiles.overview.source, .archive(url))

        // Another archive is other prepared tiles, made behind the ones on
        // screen, and the engine's credit is for the engine's own archive.
        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: .day, to: settings)
        XCTAssertTrue(plan.actions.contains(.rebuildPreparedData))
        XCTAssertFalse(plan.requiresRendererRecreation)
        XCTAssertNotEqual(settings.tiles.overview.source.preparedTileRevision, 0)
        XCTAssertEqual(ImmersiveMapOverviewSource.builtIn.preparedTileRevision, 0)
        let credits = { (settings: ImmersiveMapSettings) in settings.resolvedAttribution.credits.map(\.text) }
        XCTAssertTrue(credits(.day).contains(OverviewTileSource.creditText))
        XCTAssertFalse(credits(settings).contains(OverviewTileSource.creditText))
    }

    func testSettingsThatNameAnAssetTheFileDoesNotCarryAreRefused() throws {
        var values = try StyleFileTests.day()
        StyleFileTests.set("tiles.overview.source", .object(["kind": .string("asset"), "name": .string("overview")]), in: &values)
        let built = try StyleFileTests.build(values)
        XCTAssertNil(built.settings)
        XCTAssertEqual(built.problems.map(\.path), ["tiles.overview.source.name"])
    }

    /// The day's file with an asset after it that none of its settings
    /// names: the asset is not kept, and the file reads as the day.
    func testAnAssetNoSettingNamesIsNotKept() throws {
        let url = try XCTUnwrap(ImmersiveMapResourceBundle.bundle().url(forResource: "day", withExtension: "imstyle"))
        let bytes = try [UInt8](Data(contentsOf: url)) + Self.message([(4, Self.message([(1, Array("font".utf8)),
                                                                                         (2, Array("font/ttf".utf8)),
                                                                                         (3, [1, 2, 3])]))])
        let contents = try StyleFileDecoder(schema: StyleFileSchema.shared()).decode(bytes)
        XCTAssertTrue(contents.assets.isEmpty)
        XCTAssertEqual(try ImmersiveMapStyleFile(data: Data(bytes)).settings().tiles.overview.source, .builtIn)
    }

    func testTheOverviewIsReadFromAURL() throws {
        var values = try StyleFileTests.day()
        StyleFileTests.set("tiles.overview.source",
                           .object(["kind": .string("url"), "url": .string("https://example.com/overview.pmtiles")]),
                           in: &values)
        XCTAssertEqual(try StyleFileTests.build(values).settings!.tiles.overview.source,
                       .archive(URL(string: "https://example.com/overview.pmtiles")!))
    }

    /// The prepared tiles of one overview never answer a map of another.
    func testTheOverviewsArchiveIsPartOfThePreparedTilesIdentity() {
        var own = Self.identity()
        let builtIn = own.namespaceComponent
        own.overviewSourceRevision = ImmersiveMapOverviewSource.archive(URL(string: "https://example.com/a.pmtiles")!).preparedTileRevision
        XCTAssertNotEqual(own.namespaceComponent, builtIn)
        own.overviewTilesEnabled = false
        var off = Self.identity()
        off.overviewTilesEnabled = false
        XCTAssertEqual(own.namespaceComponent, off.namespaceComponent, "An overview that is off has no archive")
    }

    private static func identity() -> PreparedTileCacheIdentity {
        PreparedTileCacheIdentity(preparedFormatVersion: 1,
                                  styleRevision: 1,
                                  tileSourceRevision: 1,
                                  textRevision: 1,
                                  labelLanguage: ImmersiveMapSettings.day.labels.language,
                                  labelFallbackPolicy: ImmersiveMapSettings.day.labels.fallbackPolicy,
                                  addTestBorders: false,
                                  labelsEnabled: true)
    }

    // MARK: - A style file's bytes

    /// Length-delimited fields, each by its number, lengths under 128.
    private static func message(_ fields: [(number: UInt8, bytes: [UInt8])]) -> [UInt8] {
        fields.flatMap { field -> [UInt8] in
            precondition(field.bytes.count < 128)
            return [field.number << 3 | 2, UInt8(field.bytes.count)] + field.bytes
        }
    }
}
