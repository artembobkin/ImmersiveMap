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
        let file = try ImmersiveMapStyleFile(data: Self.file(source: Self.assetSource("overview"),
                                                             assets: [("overview", Self.archiveBytes)]))
        let settings = ImmersiveMapSettings(styleFile: file)
        guard case .archive(let url) = settings.tiles.overview.source else {
            return XCTFail("The overview is read from the file's archive")
        }
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertTrue(url.isFileURL)
        XCTAssertEqual(try [UInt8](Data(contentsOf: url)), Self.archiveBytes)

        // Another archive is other prepared tiles, made behind the ones on
        // screen, and the engine's credit is for the engine's own archive.
        let plan = ImmersiveMapSettingsApplicationPlanner.makePlan(from: .default, to: settings)
        XCTAssertTrue(plan.actions.contains(.rebuildPreparedData))
        XCTAssertFalse(plan.requiresRendererRecreation)
        XCTAssertNotEqual(settings.tiles.overview.source.preparedTileRevision, 0)
        XCTAssertEqual(ImmersiveMapOverviewSource.builtIn.preparedTileRevision, 0)
        let credits = { (settings: ImmersiveMapSettings) in settings.resolvedAttribution.credits.map(\.text) }
        XCTAssertTrue(credits(.default).contains(OverviewTileSource.creditText))
        XCTAssertFalse(credits(settings).contains(OverviewTileSource.creditText))

        // The same bytes are the same file, whichever style file carries them.
        let again = try ImmersiveMapStyleFile(data: Self.file(source: Self.assetSource("biomes"),
                                                              assets: [("biomes", Self.archiveBytes)]))
        XCTAssertEqual(ImmersiveMapSettings(styleFile: again).tiles.overview.source, .archive(url))
    }

    func testAFileThatNamesAnAssetItDoesNotCarryIsRefused() {
        XCTAssertThrowsError(try ImmersiveMapStyleFile(data: Self.file(source: Self.assetSource("overview"), assets: []))) { error in
            let error = error as? ImmersiveMapStyleFileError
            XCTAssertEqual(error?.reason, .invalidValues)
            XCTAssertEqual(error?.problems.map(\.path), ["tiles.overview.source.name"])
        }
    }

    func testAnAssetNoSettingNamesIsNotKept() throws {
        let file = try ImmersiveMapStyleFile(data: Self.file(source: nil, assets: [("font", [1, 2, 3])]))
        XCTAssertEqual(file.assets, [:])
        XCTAssertEqual(ImmersiveMapSettings(styleFile: file).tiles.overview.source, .builtIn)
    }

    func testTheOverviewIsReadFromAURL() throws {
        let source = Self.message([(3, Self.message([(1, Array("https://example.com/overview.pmtiles".utf8))]))])
        let file = try ImmersiveMapStyleFile(data: Self.file(source: source, assets: []))
        XCTAssertEqual(ImmersiveMapSettings(styleFile: file).tiles.overview.source,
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
                                  labelLanguage: ImmersiveMapSettings.default.labels.language,
                                  labelFallbackPolicy: ImmersiveMapSettings.default.labels.fallbackPolicy,
                                  addTestBorders: false,
                                  labelsEnabled: true)
    }

    // MARK: - A style file's bytes

    /// `OverviewSource` of the kind `asset`.
    private static func assetSource(_ name: String) -> [UInt8] {
        message([(2, message([(1, Array(name.utf8))]))])
    }

    /// A style file whose settings hold the overview's source alone.
    private static func file(source: [UInt8]?, assets: [(name: String, data: [UInt8])]) -> Data {
        var bytes: [UInt8] = Array("IMST".utf8) + [0x08, 0x01]
        if let source {
            let settings = message([(5, message([(8, message([(3, source)]))]))])
            bytes += message([(3, settings)])
        }
        for asset in assets {
            bytes += message([(4, message([(1, Array(asset.name.utf8)),
                                           (2, Array("application/vnd.pmtiles".utf8)),
                                           (3, asset.data)]))])
        }
        return Data(bytes)
    }

    /// Length-delimited fields, each by its number, lengths under 128.
    private static func message(_ fields: [(number: UInt8, bytes: [UInt8])]) -> [UInt8] {
        fields.flatMap { field -> [UInt8] in
            precondition(field.bytes.count < 128)
            return [field.number << 3 | 2, UInt8(field.bytes.count)] + field.bytes
        }
    }
}
