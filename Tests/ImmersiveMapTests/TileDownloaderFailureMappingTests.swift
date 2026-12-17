// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
@testable import ImmersiveMap
import PMTiles
import PMTilesTestSupport
import XCTest

/// The archive client's answers in the loader's download vocabulary.
///
/// Most of the table is the old status mapping, unchanged. The one new
/// distinction is that a 404 on the archive is not a 404 on a tile: the first
/// must back off and retry, the second is remembered as empty for a long
/// while. Confusing them would put a whole planet in the not-found cooldown
/// because the file was missing for a minute.
final class TileDownloaderFailureMappingTests: XCTestCase {
    private static func downloader(_ response: @escaping @Sendable (Range<UInt64>) -> PMTilesArchiveClient.RangeResponse) -> TileDownloader {
        TileDownloader(archive: PMTilesArchiveClient(archiveURL: URL(string: "https://tiles.example.com/planet.pmtiles")!,
                                                     requestHeaders: [:],
                                                     fetchRange: { range, _ in response(range) }))
    }

    private static func status(_ code: Int, headers: [String: String] = [:], body: Data = Data()) -> TileDownloader {
        downloader { _ in .init(statusCode: code, headers: headers, body: body) }
    }

    private static func archiveDownloader(tiles: [PMTilesArchiveWriter.Tile]) -> TileDownloader {
        var writer = PMTilesArchiveWriter()
        writer.tiles = tiles
        writer.maxZoom = 10
        let archive = writer.serializedData()
        return downloader { range in
            let end = min(Int(range.upperBound), archive.count)
            return .init(statusCode: 206,
                         headers: ["Content-Range": "bytes \(range.lowerBound)-\(end - 1)/\(archive.count)",
                                   "ETag": "\"planet\""],
                         body: archive.subdata(in: Int(range.lowerBound)..<end))
        }
    }

    override func setUp() {
        super.setUp()
        TileNoticeThrottle.rateLimit.reset()
        TileNoticeThrottle.authorization.reset()
        TileNoticeThrottle.archiveDepth.reset()
        TileNoticeThrottle.archiveUnreadable.reset()
    }

    func testATileIsASuccessWithTheArchiveETag() async {
        let bytes = Data([1, 2, 3])
        let downloader = Self.archiveDownloader(tiles: [.init(z: 3, x: 4, y: 5, data: bytes)])

        let result = await downloader.downloadResult(tile: Tile(x: 4, y: 5, z: 3))

        guard case let .success(data, etag) = result else {
            return XCTFail("expected success, got \(result)")
        }
        XCTAssertEqual(data, bytes)
        XCTAssertEqual(etag, "\"planet\"/\(PMTilesTileID.id(z: 3, x: 4, y: 5)!)")
    }

    func testATileTheArchiveDoesNotHoldIsNotFound() async {
        let downloader = Self.archiveDownloader(tiles: [.init(z: 3, x: 4, y: 5, data: Data([1]))])

        let result = await downloader.downloadResult(tile: Tile(x: 0, y: 0, z: 3))

        XCTAssertEqual(result, .failure(.notFound))
    }

    func testATileOutsideTheArchiveDepthIsNotFound() async {
        let downloader = Self.archiveDownloader(tiles: [.init(z: 3, x: 4, y: 5, data: Data([1]))])

        let result = await downloader.downloadResult(tile: Tile(x: 0, y: 0, z: 11))

        XCTAssertEqual(result, .failure(.notFound))
    }

    func testAnEmptyTileIsAnEmptyBody() async {
        let downloader = Self.archiveDownloader(tiles: [.init(z: 3, x: 4, y: 5, data: Data())])

        let result = await downloader.downloadResult(tile: Tile(x: 4, y: 5, z: 3))

        XCTAssertEqual(result, .failure(.emptyBody))
    }

    func testAMissingArchiveIsArchiveUnavailableNeverNotFound() async {
        for code in [404, 410] {
            let result = await Self.status(code).downloadResult(tile: Tile(x: 4, y: 5, z: 3))
            XCTAssertEqual(result, .failure(.archiveUnavailable), "HTTP \(code) on the archive")
        }
    }

    func testBytesThatAreNotAnArchiveAreArchiveUnavailable() async {
        let downloader = Self.status(206, body: Data(repeating: 0x41, count: 200))

        let result = await downloader.downloadResult(tile: Tile(x: 4, y: 5, z: 3))

        XCTAssertEqual(result, .failure(.archiveUnavailable))
    }

    func testTheStatusMappingIsUnchangedForEverythingElse() async {
        let cases: [(Int, TileDownloader.DownloadFailure)] = [
            (401, .unauthorized),
            (403, .forbidden),
            (429, .rateLimited(retryAfter: 7)),
            (500, .server(statusCode: 500)),
            (503, .server(statusCode: 503)),
            (418, .client(statusCode: 418)),
        ]
        for (code, expected) in cases {
            let result = await Self.status(code, headers: ["Retry-After": "7"]).downloadResult(tile: Tile(x: 4, y: 5, z: 3))
            XCTAssertEqual(result, .failure(expected), "HTTP \(code)")
        }
    }

    func testATransportFailureIsNetwork() async {
        let downloader = TileDownloader(archive: PMTilesArchiveClient(archiveURL: URL(string: "https://tiles.example.com/planet.pmtiles")!,
                                                                      requestHeaders: [:],
                                                                      fetchRange: { _, _ in
                                                                          throw PMTilesArchiveClient.Failure.network("timed out")
                                                                      }))

        let result = await downloader.downloadResult(tile: Tile(x: 4, y: 5, z: 3))

        XCTAssertEqual(result, .failure(.network))
    }

    // MARK: - Tiles by address

    private static func addressDownloader(_ code: Int,
                                          headers: [String: String] = [:],
                                          body: Data = Data(),
                                          asked: Locked<[URL]> = Locked([])) -> TileDownloader {
        TileDownloader(addresses: TileURLClient(template: "https://tiles.example.com/20260922/{z}/{x}/{y}.mvt") { url, _ in
            asked.withLock { $0.append(url) }
            return .init(statusCode: code, headers: headers, body: body)
        }, maximumZoom: 10)
    }

    /// One request, at the tile's own address, with nothing read before it.
    func testATileByAddressIsOneRequest() async throws {
        let asked = Locked<[URL]>([])
        let downloader = Self.addressDownloader(200, body: Data([1, 2, 3]), asked: asked)

        let result = await downloader.downloadResult(tile: Tile(x: 4, y: 5, z: 3))

        XCTAssertEqual(result, .success(Data([1, 2, 3]), etag: nil))
        XCTAssertEqual(asked.withLock { $0 }, [URL(string: "https://tiles.example.com/20260922/3/4/5.mvt")!])
        let etag = try await downloader.archiveETag()
        let depth = try await downloader.archiveMaximumZoom()
        XCTAssertNil(etag)
        XCTAssertEqual(depth, 10)
        XCTAssertEqual(asked.withLock { $0.count }, 1, "Neither is asked of the host")
    }

    func testAGzippedTileByAddressIsInflated() async throws {
        let bytes = Data([1, 2, 3, 4])
        let downloader = Self.addressDownloader(200, body: try PMTilesGzip.deflate(bytes))

        let result = await downloader.downloadResult(tile: Tile(x: 4, y: 5, z: 3))

        XCTAssertEqual(result, .success(bytes, etag: nil))
    }

    /// Here a 404 is the tile's, not an archive's gone missing.
    func testATileTheHostDoesNotHaveIsNotFound() async {
        for code in [204, 404, 410] {
            let result = await Self.addressDownloader(code).downloadResult(tile: Tile(x: 4, y: 5, z: 3))
            XCTAssertEqual(result, .failure(.notFound), "HTTP \(code)")
        }
    }

    func testATilePastTheAddressesDepthIsNotAskedFor() async {
        let asked = Locked<[URL]>([])
        let result = await Self.addressDownloader(200, body: Data([1]), asked: asked).downloadResult(tile: Tile(x: 0, y: 0, z: 11))
        XCTAssertEqual(result, .failure(.notFound))
        XCTAssertEqual(asked.withLock { $0 }, [])
    }

    func testTheHostsRefusalsByAddressAreTheArchives() async {
        let cases: [(Int, TileDownloader.DownloadFailure)] = [
            (401, .unauthorized),
            (429, .rateLimited(retryAfter: 7)),
            (503, .server(statusCode: 503)),
            (418, .client(statusCode: 418)),
        ]
        for (code, expected) in cases {
            let result = await Self.addressDownloader(code, headers: ["Retry-After": "7"]).downloadResult(tile: Tile(x: 4, y: 5, z: 3))
            XCTAssertEqual(result, .failure(expected), "HTTP \(code)")
        }
    }

    /// The retry controller treats the new case like a server error: per-tile
    /// backoff, no global cooldown.
    func testArchiveUnavailableBacksOffLikeAServerError() {
        let now = Date()
        let controller = TileRetryController(policy: .default, now: { now })
        let tile = Tile(x: 4, y: 5, z: 3)

        controller.registerFailure(for: tile, reason: .download(.archiveUnavailable))

        XCTAssertTrue(controller.shouldBlock(tile: tile))
        XCTAssertFalse(controller.shouldBlock(tile: Tile(x: 0, y: 0, z: 0)),
                       "another tile is not blocked globally")
        XCTAssertEqual(controller.earliestNextRetryDate(),
                       now.addingTimeInterval(TileRetryController.Policy.default.baseBackoff),
                       "the first retry is the base backoff, not the not-found cooldown")
    }
}
