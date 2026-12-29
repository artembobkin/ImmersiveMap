// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
@testable import ImmersiveMap
import PMTiles
import ModelTileFormat
import ModelTileFormatTestSupport
import PMTilesTestSupport
import XCTest

/// The model tile source: a tile comes from the archive once and from the
/// disk after that. The archive is a file on disk here, read by the same
/// client that reads a remote one, so nothing reaches a network.
final class ModelTileSourceTests: XCTestCase {
    private static let tile = Tile(x: 9904, y: 5121, z: 14)
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ModelTileSourceTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Writes an archive holding one model tile and returns its URL.
    private func writeArchive(tileType: PMTilesTileType = .unknown,
                              name: String = "models.pmtiles") throws -> (url: URL, tileData: Data) {
        let tileData = ModelTileFixture().serialized()
        var writer = PMTilesArchiveWriter()
        writer.tiles = [.init(z: Self.tile.z, x: Self.tile.x, y: Self.tile.y, data: tileData)]
        writer.tileType = tileType
        writer.minZoom = 14
        writer.maxZoom = 14
        let url = directory.appendingPathComponent(name)
        try writer.serializedData().write(to: url)
        return (url, tileData)
    }

    private func makeSource(archiveURL: URL,
                            diskCacheSizeInBytes: Int = 1 << 20,
                            clearsDiskCache: Bool = false) -> VersionedTileSource {
        VersionedTileSource(kind: .models,
                            archive: PMTilesArchiveClient(archiveURL: archiveURL,
                                                      requestHeaders: [:],
                                                      session: URLSession(configuration: .ephemeral),
                                                      tileType: .unknown),
                        cacheKey: archiveURL.absoluteString,
                        diskCacheSizeInBytes: diskCacheSizeInBytes,
                        clearsDiskCache: clearsDiskCache,
                        baseCachesDirectory: directory.appendingPathComponent("Caches"))
    }

    func testATileComesFromTheArchiveAndIsKeptOnDisk() async throws {
        let archive = try writeArchive()
        let source = makeSource(archiveURL: archive.url)

        let outcome = try await source.tileBytes(Self.tile)
        XCTAssertEqual(outcome, .tile(archive.tileData, fileURL: nil),
                       "a tile fresh from the archive is in memory, and goes to the GPU from there")
        XCTAssertEqual(try Data(contentsOf: source.cacheFileURL(for: Self.tile)), archive.tileData,
                       "the disk keeps the tile decompressed, as the GPU takes it")
    }

    func testATileTheArchiveDoesNotHoldIsMissing() async throws {
        let source = makeSource(archiveURL: try writeArchive().url)

        let neighbour = try await source.tileBytes(Tile(x: 9905, y: 5121, z: 14))
        XCTAssertEqual(neighbour, .missing)
        let otherZoom = try await source.tileBytes(Tile(x: 4952, y: 2560, z: 13))
        XCTAssertEqual(otherZoom, .zoomMissing, "the archive's header holds zoom 14 alone")
    }

    /// A tile seen before needs no archive: with the archive gone, a new
    /// source of the same URL still answers it from the disk.
    func testACachedTileIsAnsweredWithoutTheArchive() async throws {
        let archive = try writeArchive()
        _ = try await makeSource(archiveURL: archive.url).tileBytes(Self.tile)
        try FileManager.default.removeItem(at: archive.url)

        let source = makeSource(archiveURL: archive.url)
        let outcome = try await source.tileBytes(Self.tile)
        XCTAssertEqual(outcome, .tile(archive.tileData, fileURL: source.cacheFileURL(for: Self.tile)),
                       "a tile from the disk comes with its file, which the GPU's blocks are loaded from")
    }

    /// The cache belongs to an archive's URL: another archive does not
    /// read its tiles.
    func testAnotherArchiveDoesNotReadThisOnesCache() async throws {
        let first = try writeArchive(name: "models-1.pmtiles")
        _ = try await makeSource(archiveURL: first.url).tileBytes(Self.tile)

        let second = makeSource(archiveURL: directory.appendingPathComponent("models-2.pmtiles"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.cacheFileURL(for: Self.tile).path))
    }

    func testClearingTheDiskCacheRemovesTheKeptTiles() async throws {
        let archive = try writeArchive()
        let source = makeSource(archiveURL: archive.url)
        _ = try await source.tileBytes(Self.tile)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.cacheFileURL(for: Self.tile).path))

        let cleared = makeSource(archiveURL: archive.url, clearsDiskCache: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cleared.cacheFileURL(for: Self.tile).path))
    }

    func testADiscardedTileIsReadFromTheArchiveAgain() async throws {
        let archive = try writeArchive()
        let source = makeSource(archiveURL: archive.url)
        _ = try await source.tileBytes(Self.tile)
        try Data("not a tile".utf8).write(to: source.cacheFileURL(for: Self.tile))

        source.discardCachedTile(Self.tile)
        let outcome = try await source.tileBytes(Self.tile)
        XCTAssertEqual(outcome, .tile(archive.tileData, fileURL: nil))
    }

    // MARK: - One name, uploaded again

    /// A host that answers range requests from whatever archive it holds
    /// now, under the ETag it gives that upload, or not at all.
    private final class ScriptedHost: @unchecked Sendable {
        let upload = Locked<(archive: Data, etag: String)>((Data(), ""))
        let isReachable = Locked(true)

        func client() -> PMTilesArchiveClient {
            let upload = self.upload
            let isReachable = self.isReachable
            return PMTilesArchiveClient(archiveURL: URL(string: "https://tiles.example.com/models.pmtiles")!,
                                        requestHeaders: [:],
                                        tileType: .unknown) { range, _ in
                guard isReachable.withLock({ $0 }) else {
                    throw PMTilesArchiveClient.Failure.network("unreachable")
                }
                let (archive, etag) = upload.withLock { $0 }
                let end = min(Int(range.upperBound), archive.count)
                let body = Int(range.lowerBound) < end ? archive.subdata(in: Int(range.lowerBound)..<end) : Data()
                return PMTilesArchiveClient.RangeResponse(statusCode: 206, headers: ["ETag": etag], body: body)
            }
        }
    }

    private func archive(holding model: String) -> (archive: Data, tileData: Data) {
        var fixture = ModelTileFixture()
        fixture.models = [ModelTileFixture.Model(id: model)]
        let tileData = fixture.serialized()
        var writer = PMTilesArchiveWriter()
        writer.tiles = [.init(z: Self.tile.z, x: Self.tile.x, y: Self.tile.y, data: tileData)]
        writer.tileType = .unknown
        writer.minZoom = 14
        writer.maxZoom = 14
        return (writer.serializedData(), tileData)
    }

    private func makeSource(host: ScriptedHost) -> VersionedTileSource {
        VersionedTileSource(kind: .models,
                            archive: host.client(),
                        cacheKey: "https://tiles.example.com/models.pmtiles",
                        diskCacheSizeInBytes: 1 << 20,
                        clearsDiskCache: false,
                        baseCachesDirectory: directory.appendingPathComponent("Caches"))
    }

    /// Waits for the source's housekeeping, which runs off the caller's
    /// thread, to reach a state.
    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while condition() == false {
            guard Date() < deadline else {
                return XCTFail("The source's housekeeping did not finish")
            }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    /// An archive published under one fixed name is overwritten by the next
    /// bake. The tiles kept on disk are the old upload's: the new ETag
    /// leaves them behind, and the map shows the new models.
    func testAnArchiveUploadedAgainUnderTheSameNameIsReadAgain() async throws {
        let host = ScriptedHost()
        let first = archive(holding: "first-bake")
        host.upload.withLock { $0 = (first.archive, "\"etag-1\"") }
        let firstSource = makeSource(host: host)
        let firstOutcome = try await firstSource.tileBytes(Self.tile)
        XCTAssertEqual(firstOutcome, .tile(first.tileData, fileURL: nil))
        let firstFile = firstSource.cacheFileURL(for: Self.tile)
        XCTAssertTrue(FileManager.default.fileExists(atPath: firstFile.path))

        let second = archive(holding: "second-bake")
        host.upload.withLock { $0 = (second.archive, "\"etag-2\"") }
        let secondSource = makeSource(host: host)
        let secondOutcome = try await secondSource.tileBytes(Self.tile)
        XCTAssertEqual(secondOutcome, .tile(second.tileData, fileURL: nil), "the old upload's tile on disk must not answer")
        XCTAssertNotEqual(secondSource.cacheFileURL(for: Self.tile), firstFile)

        try await waitUntil { FileManager.default.fileExists(atPath: firstFile.path) == false }
    }

    /// With no network the ETag cannot be asked for: the upload seen last
    /// stands, and its tiles on disk still serve.
    func testWithoutANetworkTheLastUploadSeenStillServes() async throws {
        let host = ScriptedHost()
        let bake = archive(holding: "bake")
        host.upload.withLock { $0 = (bake.archive, "\"etag-1\"") }
        let online = makeSource(host: host)
        _ = try await online.tileBytes(Self.tile)
        let remembered = online.cacheFileURL(for: Self.tile)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(VersionedTileSource.currentVersionFileName)
        try await waitUntil { FileManager.default.fileExists(atPath: remembered.path) }

        host.isReachable.withLock { $0 = false }
        let offline = makeSource(host: host)
        let outcome = try await offline.tileBytes(Self.tile)
        XCTAssertEqual(outcome, .tile(bake.tileData, fileURL: offline.cacheFileURL(for: Self.tile)))

        do {
            _ = try await offline.tileBytes(Tile(x: 9905, y: 5121, z: 14))
            XCTFail("a tile that is not on disk needs the archive")
        } catch {}
    }

    // MARK: - Tiles by address

    /// A host of tiles by address: the tile at its address, with an ETag,
    /// and every request it was asked, with the ETag it was asked with.
    private final class AddressedHost: @unchecked Sendable {
        /// The tile's bytes and ETag, nil for a tile with no models.
        let tile = Locked<(data: Data, etag: String)?>(nil)
        let isReachable = Locked(true)
        let asked = Locked<[(url: String, ifNoneMatch: String?)]>([])

        var fetcher: TileURLClient.Fetcher {
            { [self] url, headers in
                asked.withLock { $0.append((url.absoluteString, headers["If-None-Match"])) }
                guard isReachable.withLock({ $0 }) else {
                    throw PMTilesArchiveClient.Failure.network("unreachable")
                }
                guard let tile = tile.withLock({ $0 }) else {
                    return .init(statusCode: 204)
                }
                if headers["If-None-Match"] == tile.etag {
                    return .init(statusCode: 304, headers: ["ETag": tile.etag])
                }
                return .init(statusCode: 200, headers: ["ETag": tile.etag], body: tile.data)
            }
        }
    }

    /// A source of tiles by address, whose archive no test may read.
    private func makeSource(addressed host: AddressedHost) -> VersionedTileSource {
        VersionedTileSource(kind: .models,
                            archive: PMTilesArchiveClient(archiveURL: URL(string: "https://tiles.example.com/models.pmtiles")!,
                                                      requestHeaders: [:],
                                                      tileType: .unknown) { _, _ in
                            XCTFail("the archive of tiles by address is not read")
                            throw PMTilesArchiveClient.Failure.network("not read")
                        },
                        addresses: TileURLClient(template: "https://tiles.example.com/models/{z}/{x}/{y}.tile",
                                                 fetch: host.fetcher),
                        cacheKey: "https://tiles.example.com/models/{z}/{x}/{y}.tile",
                        diskCacheSizeInBytes: 1 << 20,
                        clearsDiskCache: false,
                        baseCachesDirectory: directory.appendingPathComponent("Caches"))
    }

    /// A tile is asked of its address with nothing read before it, kept on
    /// disk, and not asked again in the session.
    func testATileComesFromItsAddressAlone() async throws {
        let host = AddressedHost()
        let bake = archive(holding: "bake")
        host.tile.withLock { $0 = (bake.tileData, "\"t1\"") }
        let source = makeSource(addressed: host)

        let first = try await source.tileBytes(Self.tile)
        XCTAssertEqual(first, .tile(bake.tileData, fileURL: nil))
        let again = try await source.tileBytes(Self.tile)
        XCTAssertEqual(again, .tile(bake.tileData, fileURL: source.cacheFileURL(for: Self.tile)))
        XCTAssertEqual(host.asked.withLock { $0.map(\.url) }, ["https://tiles.example.com/models/14/9904/5121.tile"])
        XCTAssertNil(host.asked.withLock { $0[0].ifNoneMatch }, "nothing on disk yet")
    }

    /// Model tiles cover the zooms of `ModelTileContents.zooms`: another
    /// zoom is asked of no one.
    func testOnlyTheZoomsOfTheModelsAreAsked() async throws {
        let host = AddressedHost()
        let source = makeSource(addressed: host)

        let zooms = ModelTileContents.zooms
        let coarser = try await source.tileBytes(Tile(x: 0, y: 0, z: zooms.lowerBound - 1))
        XCTAssertEqual(coarser, .zoomMissing)
        let finer = try await source.tileBytes(Tile(x: 0, y: 0, z: zooms.upperBound + 1))
        XCTAssertEqual(finer, .zoomMissing)
        XCTAssertTrue(host.asked.withLock { $0.isEmpty })
    }

    /// HTTP 204 is a tile with no models.
    func testATileWithNoContentHasNoModels() async throws {
        let host = AddressedHost()
        let source = makeSource(addressed: host)

        let outcome = try await source.tileBytes(Tile(x: 19808, y: 10242, z: 15))
        XCTAssertEqual(outcome, .missing)
    }

    /// In a later session the tile is asked with its ETag, and HTTP 304
    /// serves the copy on disk.
    func testATileUnchangedSinceItWasKeptComesFromTheDisk() async throws {
        let host = AddressedHost()
        let bake = archive(holding: "bake")
        host.tile.withLock { $0 = (bake.tileData, "\"t1\"") }
        _ = try await makeSource(addressed: host).tileBytes(Self.tile)

        let later = makeSource(addressed: host)
        let outcome = try await later.tileBytes(Self.tile)
        XCTAssertEqual(outcome, .tile(bake.tileData, fileURL: later.cacheFileURL(for: Self.tile)))
        XCTAssertEqual(host.asked.withLock { $0.last?.ifNoneMatch }, "\"t1\"")
    }

    /// A tile baked again since it was kept comes anew, with its new ETag.
    func testATileChangedSinceItWasKeptComesAnew() async throws {
        let host = AddressedHost()
        let first = archive(holding: "first-bake")
        host.tile.withLock { $0 = (first.tileData, "\"t1\"") }
        _ = try await makeSource(addressed: host).tileBytes(Self.tile)

        let second = archive(holding: "second-bake")
        host.tile.withLock { $0 = (second.tileData, "\"t2\"") }
        let outcome = try await makeSource(addressed: host).tileBytes(Self.tile)
        XCTAssertEqual(outcome, .tile(second.tileData, fileURL: nil))

        let third = makeSource(addressed: host)
        _ = try await third.tileBytes(Self.tile)
        XCTAssertEqual(host.asked.withLock { $0.last?.ifNoneMatch }, "\"t2\"", "the new ETag is kept")
    }

    /// A tile the layer holds is asked for by the ETag it came with, and
    /// the host's 304 says it is unchanged, whatever the disk has.
    func testATileHeldThatHasNotChangedIsUnchanged() async throws {
        let host = AddressedHost()
        let bake = archive(holding: "bake")
        host.tile.withLock { $0 = (bake.tileData, "\"t1\"") }
        let source = makeSource(addressed: host)
        let first = try await source.tile(Self.tile, held: nil)
        XCTAssertEqual(first, .tile(bake.tileData, fileURL: nil, etag: "\"t1\"", isConfirmed: true))

        let asked = host.asked.withLock { $0.count }
        let again = try await source.tile(Self.tile, held: .init(etag: "\"t1\""))
        XCTAssertEqual(again, .unchanged)
        XCTAssertEqual(host.asked.withLock { $0.count }, asked + 1, "a tile held is asked of the host, answered for in the session or not")
        XCTAssertEqual(host.asked.withLock { $0.last?.ifNoneMatch }, "\"t1\"")
    }

    /// A tile held that the host has baked again comes anew.
    func testATileHeldThatHasChangedComesAnew() async throws {
        let host = AddressedHost()
        let first = archive(holding: "first-bake")
        host.tile.withLock { $0 = (first.tileData, "\"t1\"") }
        let source = makeSource(addressed: host)
        _ = try await source.tile(Self.tile, held: nil)

        let second = archive(holding: "second-bake")
        host.tile.withLock { $0 = (second.tileData, "\"t2\"") }
        let again = try await source.tile(Self.tile, held: .init(etag: "\"t1\""))
        XCTAssertEqual(again, .tile(second.tileData, fileURL: nil, etag: "\"t2\"", isConfirmed: true))
    }

    /// With no network a tile held has no answer: the copy on disk does
    /// not speak for the host.
    func testATileHeldIsNotAnsweredForWithoutTheHost() async throws {
        let host = AddressedHost()
        let bake = archive(holding: "bake")
        host.tile.withLock { $0 = (bake.tileData, "\"t1\"") }
        let source = makeSource(addressed: host)
        _ = try await source.tile(Self.tile, held: nil)

        host.isReachable.withLock { $0 = false }
        do {
            _ = try await source.tile(Self.tile, held: .init(etag: "\"t1\""))
            XCTFail("a tile held needs the host")
        } catch {}
    }

    /// After a refresh the copy on disk is asked about again, and is said
    /// not to be confirmed when the host cannot be reached.
    func testAfterARefreshTheHostIsAskedAgain() async throws {
        let host = AddressedHost()
        let bake = archive(holding: "bake")
        host.tile.withLock { $0 = (bake.tileData, "\"t1\"") }
        let source = makeSource(addressed: host)
        _ = try await source.tile(Self.tile, held: nil)
        let asked = host.asked.withLock { $0.count }
        _ = try await source.tile(Self.tile, held: nil)
        XCTAssertEqual(host.asked.withLock { $0.count }, asked, "answered for in the session")

        source.refresh()
        let again = try await source.tile(Self.tile, held: nil)
        XCTAssertEqual(again, .tile(bake.tileData, fileURL: source.cacheFileURL(for: Self.tile), etag: "\"t1\"", isConfirmed: true))
        XCTAssertEqual(host.asked.withLock { $0.count }, asked + 1)

        source.refresh()
        host.isReachable.withLock { $0 = false }
        let offline = try await source.tile(Self.tile, held: nil)
        XCTAssertEqual(offline, .tile(bake.tileData, fileURL: source.cacheFileURL(for: Self.tile), etag: "\"t1\"", isConfirmed: false))
    }

    /// A tile of an archive is held by the archive's ETag, and a refresh
    /// reads the archive's header again.
    func testATileOfAnArchiveIsHeldByTheArchivesETag() async throws {
        let host = ScriptedHost()
        let first = archive(holding: "first-bake")
        host.upload.withLock { $0 = (first.archive, "\"etag-1\"") }
        let source = makeSource(host: host)
        let outcome = try await source.tile(Self.tile, held: nil)
        XCTAssertEqual(outcome, .tile(first.tileData, fileURL: nil, etag: "\"etag-1\"", isConfirmed: true))
        let unchanged = try await source.tile(Self.tile, held: .init(etag: "\"etag-1\""))
        XCTAssertEqual(unchanged, .unchanged)

        let second = archive(holding: "second-bake")
        host.upload.withLock { $0 = (second.archive, "\"etag-2\"") }
        source.refresh()
        let again = try await source.tile(Self.tile, held: .init(etag: "\"etag-1\""))
        XCTAssertEqual(again, .tile(second.tileData, fileURL: nil, etag: "\"etag-2\"", isConfirmed: true))
    }

    /// A tile whose models are gone since it was kept is no longer drawn.
    func testATileEmptiedSinceItWasKeptIsDropped() async throws {
        let host = AddressedHost()
        host.tile.withLock { $0 = (self.archive(holding: "bake").tileData, "\"t1\"") }
        let first = makeSource(addressed: host)
        _ = try await first.tileBytes(Self.tile)

        host.tile.withLock { $0 = nil }
        let outcome = try await makeSource(addressed: host).tileBytes(Self.tile)
        XCTAssertEqual(outcome, .missing)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.cacheFileURL(for: Self.tile).path))
    }

    /// With no network the copy on disk serves, and a tile not on disk is
    /// a failure to try again later.
    func testWithoutANetworkTheTilesOnDiskServe() async throws {
        let host = AddressedHost()
        let bake = archive(holding: "bake")
        host.tile.withLock { $0 = (bake.tileData, "\"t1\"") }
        _ = try await makeSource(addressed: host).tileBytes(Self.tile)

        host.isReachable.withLock { $0 = false }
        let offline = makeSource(addressed: host)
        let outcome = try await offline.tileBytes(Self.tile)
        XCTAssertEqual(outcome, .tile(bake.tileData, fileURL: offline.cacheFileURL(for: Self.tile)))
        do {
            _ = try await offline.tileBytes(Tile(x: 9905, y: 5121, z: 14))
            XCTFail("a tile that is not on disk needs the network")
        } catch {}
    }

    /// The tiles kept by the archive's uploads before are left behind.
    func testTheUploadsOfTheArchiveReadBeforeAreRemoved() async throws {
        let host = AddressedHost()
        let source = makeSource(addressed: host)
        let archiveDirectory = source.cacheFileURL(for: Self.tile).deletingLastPathComponent().deletingLastPathComponent()
        let old = archiveDirectory.appendingPathComponent(VersionedTileSource.versionName(of: "\"etag-1\""))
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)

        _ = makeSource(addressed: host)
        try await waitUntil { FileManager.default.fileExists(atPath: old.path) == false }
    }

    // MARK: - The source the settings name

    /// The source a map of `settings` makes, its requests over HTTP(S)
    /// answered by `RecordingURLProtocol`.
    private func source(of settings: ImmersiveMapSettings) -> VersionedTileSource? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecordingURLProtocol.self]
        return VersionedTileSource.models(of: settings,
                                          sessionConfiguration: configuration,
                                          baseCachesDirectory: directory.appendingPathComponent("Caches"))
    }

    /// The tiles are asked of the template the settings hold, whatever it
    /// is, with the headers they hold.
    func testTheTemplateOfTheSettingsIsTheOneRead() async throws {
        RecordingURLProtocol.asked.withLock { $0 = [] }
        let settings = ImmersiveMapSettings.day
            .modelTileURLTemplate("https://models.example.com/own/{z}/{x}/{y}.bin?key=1", headers: ["X-Key": "secret"])
        let source = try XCTUnwrap(source(of: settings))

        let outcome = try await source.tileBytes(Self.tile)
        XCTAssertEqual(outcome, .missing, "HTTP 204 is a tile with no models")
        let asked = RecordingURLProtocol.asked.withLock { $0 }
        XCTAssertEqual(asked.map { $0.url?.absoluteString }, ["https://models.example.com/own/14/9904/5121.bin?key=1"])
        XCTAssertEqual(asked.first?.value(forHTTPHeaderField: "X-Key"), "secret")
    }

    /// Settings that hold both read the archive, and ask no address.
    func testAnArchiveTakesThePlaceOfTheTemplate() async throws {
        RecordingURLProtocol.asked.withLock { $0 = [] }
        let archive = try writeArchive()
        var settings = ImmersiveMapSettings.day
        settings.modelArchive.archiveURL = archive.url
        XCTAssertNotNil(settings.modelArchive.tileURLTemplate)
        let source = try XCTUnwrap(source(of: settings))

        let outcome = try await source.tileBytes(Self.tile)
        XCTAssertEqual(outcome, .tile(archive.tileData, fileURL: nil))
        XCTAssertTrue(RecordingURLProtocol.asked.withLock { $0.isEmpty })
    }

    func testSettingsWithNoModelsMakeNoSource() {
        XCTAssertNil(source(of: ImmersiveMapSettings.day.modelArchive(nil)))
    }

    /// The cache belongs to the template: tiles of another do not answer.
    func testAnotherTemplateDoesNotReadThisOnesCache() throws {
        let first = try XCTUnwrap(source(of: .day.modelTileURLTemplate("https://a.example.com/{z}/{x}/{y}.tile")))
        let second = try XCTUnwrap(source(of: .day.modelTileURLTemplate("https://b.example.com/{z}/{x}/{y}.tile")))
        XCTAssertNotEqual(first.cacheFileURL(for: Self.tile), second.cacheFileURL(for: Self.tile))
    }

    func testEachUploadHasADirectoryOfItsOwn() {
        XCTAssertNotEqual(VersionedTileSource.versionName(of: "\"etag-1\""), VersionedTileSource.versionName(of: "\"etag-2\""))
        XCTAssertEqual(VersionedTileSource.versionName(of: "\"etag-1\""), VersionedTileSource.versionName(of: "\"etag-1\""))
        XCTAssertEqual(VersionedTileSource.versionName(of: nil), VersionedTileSource.unversionedName)
        XCTAssertEqual(VersionedTileSource.versionName(of: ""), VersionedTileSource.unversionedName)
    }

    /// The map's own archive is not an archive of models: pointing the
    /// model archive at it is an error to report, not tiles to draw.
    func testAnArchiveOfMapTilesIsNotRead() async throws {
        let source = makeSource(archiveURL: try writeArchive(tileType: .mvt).url)

        do {
            _ = try await source.tileBytes(Self.tile)
            XCTFail("an archive of map tiles was read as models")
        } catch let failure as PMTilesArchiveClient.Failure {
            guard case .archiveUnreadable = failure else {
                return XCTFail("expected an unreadable archive, got \(failure)")
            }
        }
    }

    /// The quota trims the least recently read tiles first.
    func testTrimmingRemovesTheLeastRecentlyReadFirst() throws {
        let cache = directory.appendingPathComponent("trim")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        for (index, name) in ["old", "middle", "new"].enumerated() {
            let url = cache.appendingPathComponent("\(name).immt")
            try Data(repeating: 1, count: 1000).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000 + Double(index) * 1000)],
                                                  ofItemAtPath: url.path)
        }

        VersionedTileSource.trim(directory: cache, toByteCount: 2500, pathExtension: "immt")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: cache.path).sorted(),
                       ["middle.immt", "new.immt"])

        VersionedTileSource.trim(directory: cache, toByteCount: 2500, pathExtension: "immt")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: cache.path).count, 2,
                       "inside the quota nothing goes")
    }
}

/// Answers every request over HTTP(S) with 204 and keeps it. A file URL is
/// left to the session.
private final class RecordingURLProtocol: URLProtocol {
    static let asked = Locked<[URLRequest]>([])

    override class func canInit(with request: URLRequest) -> Bool { request.url?.isFileURL == false }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.asked.withLock { $0.append(request) }
        let response = HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
