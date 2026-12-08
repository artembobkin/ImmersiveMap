// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import PMTiles
import os

/// The tile loader's warnings, each let through once per interval
/// (`NoticeThrottle`): a rate limit and a rejected credential each get their
/// own line.
enum TileNoticeThrottle {
    static let rateLimit = NoticeThrottle()
    static let authorization = NoticeThrottle()
    static let archiveDepth = NoticeThrottle()
    static let archiveUnreadable = NoticeThrottle()
    static let overviewUnreadable = NoticeThrottle()
    static let interval = NoticeThrottle.interval
}

/// The transport: the tile source, one PMTiles archive read by
/// `PMTilesArchiveClient` or tiles by address read by `TileURLClient`
/// (`ImmersiveMapTileSource`), and its answers translated into the loader's
/// download vocabulary.
///
/// `@unchecked Sendable`: every stored property is immutable after `init`,
/// and the clients synchronise their own state. The loader calls
/// `downloadResult` from many concurrent tasks.
class TileDownloader: @unchecked Sendable {
    private static let logger = Logger(subsystem: "ImmersiveMap", category: "Tiles")

    /// The sentence to show comes from the tile service, not from here. This
    /// engine is MIT and ships compiled inside someone else's app, so its
    /// wording is frozen the day they release; the service is a config reload
    /// away. The fallback covers an endpoint that sends nothing useful.
    static func rateLimitMessage(responseBody: Data) -> String {
        if let object = try? JSONSerialization.jsonObject(with: responseBody) as? [String: Any],
           let message = object["message"] as? String,
           message.isEmpty == false {
            return "ImmersiveMap: tile requests are being rate limited. \(message)"
        }
        return "ImmersiveMap: tile requests are being rate limited (HTTP 429), so tiles will be missing until the limit clears."
    }

    /// What to do about a rejected credential, spelled out. The hosted
    /// archive is public and asks for none, so a rejection there points at a
    /// header the request should not have carried. Any other host gets the
    /// generic pointer at the two places a credential can travel. A
    /// server-provided `message` is appended, same convention as the
    /// rate-limit body.
    static func authorizationFailureMessage(statusCode: Int, url: URL?, responseBody: Data) -> String {
        let reason = statusCode == 401 ? "unauthorized" : "forbidden"
        let host = url?.host
        var message = "ImmersiveMap: the tile archive server\(host.map { " at \($0)" } ?? "") returned HTTP \(statusCode) (\(reason))."
        if host?.hasSuffix("immersivemap.dev") == true {
            message += " The hosted archive is public and needs no credential, so check that tileArchive(_:headers:) sends no stale Authorization header."
        } else {
            message += " Check the credential the tile source sends: a key in the archive URL's query, or an Authorization header in tileArchive(_:headers:)."
        }
        message += " Tiles will be missing until the credential is fixed."
        if let object = try? JSONSerialization.jsonObject(with: responseBody) as? [String: Any],
           let serverMessage = object["message"] as? String,
           serverMessage.isEmpty == false {
            message += " The server says: \(serverMessage)"
        }
        return message
    }

    enum DownloadFailure: Equatable, Sendable {
        case missingAuthorizationToken
        case nonHTTPResponse
        case unauthorized
        case forbidden
        case notFound
        case gone
        case rateLimited(retryAfter: TimeInterval?)
        case server(statusCode: Int)
        case client(statusCode: Int)
        case emptyBody
        case network
        /// The archive itself cannot be read: it is not at its URL (404 or
        /// 410 on the archive, not on a tile), or its bytes are not a PMTiles
        /// archive the client understands. Distinct from `.notFound`, which
        /// is one tile the archive does not carry: a missing archive must
        /// back off and retry, never be remembered as a planet of empty tiles.
        case archiveUnavailable
    }

    enum DownloadResult: Equatable, Sendable {
        case success(Data, etag: String?)
        case failure(DownloadFailure)
    }

    private enum Source {
        case archive(PMTilesArchiveClient)
        case addresses(TileURLClient, maximumZoom: Int)
    }

    private let source: Source

    init(config: ImmersiveMapSettings) {
        let configuration = Self.makeSessionConfiguration(maxConcurrentFetches: config.tiles.network.maxConcurrentFetches)
        let network = config.tiles.network
        let session = URLSession(configuration: configuration)
        // Nothing is fetched here: an archive's header is read on the first
        // tile, so building a downloader touches no network.
        switch network.tileSource {
        case .archive(let archiveURL):
            source = .archive(PMTilesArchiveClient(archiveURL: archiveURL,
                                                   requestHeaders: network.tileRequestHeaders,
                                                   session: session))
        case let .tileURLTemplate(template, maximumZoom):
            source = .addresses(TileURLClient(template: template,
                                              requestHeaders: network.tileRequestHeaders,
                                              session: session),
                                maximumZoom: maximumZoom)
        }
    }

    /// The test seams: a client over whatever fetcher the test wants.
    init(archive: PMTilesArchiveClient) {
        source = .archive(archive)
    }

    init(addresses: TileURLClient, maximumZoom: Int) {
        source = .addresses(addresses, maximumZoom: maximumZoom)
    }

    static func makeSessionConfiguration(maxConcurrentFetches: Int = 5) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.default
        // The loader dispatches up to maxConcurrentFetches tile requests at
        // once; matching the per-host connection cap keeps none of them queued
        // behind Foundation's smaller default when HTTP/1.1 is negotiated.
        // HTTP/2 and HTTP/3 multiplex on fewer connections regardless.
        configuration.httpMaximumConnectionsPerHost = max(1, maxConcurrentFetches)
        // A tile that stops delivering data for 30 s (sliding idle timeout)
        // or takes over 60 s in total has failed for map purposes; the
        // Foundation defaults (60 s idle, 7 days total) would hold one of
        // those slots hostage. The retry controller backs off failed tiles,
        // and the disk stage keeps serving previous content meanwhile.
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        // No URLCache: the parsed result is what is cached, by
        // PreparedTileDiskCaching, and the archive client bypasses the cache
        // in any case (a 206 is not cached by URLCache, and the header fetch
        // must see the live ETag).
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return configuration
    }

    /// The ETag the host gives the archive, nil for a host that sends none
    /// for an archive read from disk and for tiles by address. Throws when
    /// the archive cannot be reached. One request for the first caller of a
    /// session, an answer from memory after that.
    func archiveETag() async throws -> String? {
        switch source {
        case .archive(let archive):
            return try await archive.archiveETag()
        case .addresses:
            return nil
        }
    }

    /// The deepest zoom the source has: an archive's from its header, read
    /// with its ETag, or the one the addresses were given with. Throws when
    /// the archive cannot be reached.
    func archiveMaximumZoom() async throws -> Int {
        switch source {
        case .archive(let archive):
            return try await archive.maximumZoom()
        case .addresses(_, let maximumZoom):
            return maximumZoom
        }
    }

    func download(tile: Tile) async -> Data? {
        let result = await downloadResult(tile: tile)
        if case let .success(data, _) = result {
            return data
        }
        return nil
    }

    func downloadResult(tile: Tile) async -> DownloadResult {
        let sourceURL: URL?
        switch source {
        case .archive(let archive):
            sourceURL = archive.archiveURL
        case .addresses(let client, _):
            sourceURL = client.url(for: tile)
        }
        do {
            switch try await tileBytes(tile) {
            case let .tile(data, etag):
                guard data.isEmpty == false else {
                    #if DEBUG
                    print("Tile archive holds an empty tile \(tile)")
                    #endif
                    return .failure(.emptyBody)
                }
                return .success(data, etag: etag)
            case .missing:
                // Absent from the directory, or a 404 at the tile's own
                // address: known empty, with a long cooldown.
                return .failure(.notFound)
            case .outsideZoomRange:
                // The coverage setting asks deeper (or shallower) than the
                // source goes. Known empty for the loader, and worth one
                // line for the developer, because the fix is a setting.
                if TileNoticeThrottle.archiveDepth.shouldLog() {
                    Self.logger.warning("ImmersiveMap: tile \(tile.z, privacy: .public)/\(tile.x, privacy: .public)/\(tile.y, privacy: .public) is outside the zoom range of the tile archive, so it renders empty. Set tileMaximumZoomLevel(_:) to the archive's depth.")
                }
                return .failure(.notFound)
            }
        } catch let failure as PMTilesArchiveClient.Failure {
            return .failure(Self.downloadFailure(for: failure, tile: tile, archiveURL: sourceURL))
        } catch {
            #if DEBUG
            print("Downloading tile failed \(tile): \(error)")
            #endif
            return .failure(.network)
        }
    }

    /// A tile's bytes from the source, in the archive client's vocabulary.
    /// A tile at an address has no ETag of its own to keep: what it was
    /// parsed from is told by the address.
    private func tileBytes(_ tile: Tile) async throws -> PMTilesArchiveClient.Outcome {
        switch source {
        case .archive(let archive):
            return try await archive.tileBytes(z: tile.z, x: tile.x, y: tile.y)
        case let .addresses(client, maximumZoom):
            guard tile.z <= maximumZoom else {
                return .outsideZoomRange
            }
            switch try await client.tileBytes(tile) {
            case .tile(let data):
                return .tile(data, etag: nil)
            case .missing:
                return .missing
            }
        }
    }

    /// The source's failures in the loader's vocabulary. A status on
    /// the archive URL is mapped like the same status on a tile URL was,
    /// except 404 and 410, which are the archive going missing rather than a
    /// tile the archive does not have.
    private static func downloadFailure(for failure: PMTilesArchiveClient.Failure,
                                        tile: Tile,
                                        archiveURL: URL?) -> DownloadFailure {
        let address = archiveURL?.absoluteString ?? "its URL"
        switch failure {
        case let .http(statusCode, body, retryAfter):
            #if DEBUG
            print("Tile archive request failed with status \(statusCode) \(tile)")
            #endif
            switch statusCode {
            case 401, 403:
                // Warned about outside DEBUG on purpose, like the rate
                // limit below: a revoked or mistyped key is found in the
                // field, and a silent map full of holes gives no clue.
                if TileNoticeThrottle.authorization.shouldLog() {
                    let message = authorizationFailureMessage(statusCode: statusCode,
                                                              url: archiveURL,
                                                              responseBody: body)
                    logger.warning("\(message, privacy: .public)")
                }
                return statusCode == 401 ? .unauthorized : .forbidden
            case 404, 410:
                if TileNoticeThrottle.archiveUnreadable.shouldLog() {
                    logger.warning("ImmersiveMap: the tile archive at \(address, privacy: .public) answered HTTP \(statusCode, privacy: .public). Tiles will be missing until the archive is reachable at that URL.")
                }
                return .archiveUnavailable
            case 429:
                // Warned about outside DEBUG on purpose: running out of tile
                // quota is not a bug to catch at the desk, it is a thing that
                // starts happening once real users arrive. os.Logger keeps it
                // out of stdout, so it costs a release build nothing.
                if TileNoticeThrottle.rateLimit.shouldLog() {
                    let message = rateLimitMessage(responseBody: body)
                    logger.warning("\(message, privacy: .public)")
                }
                return .rateLimited(retryAfter: retryAfter)
            case 500...599:
                return .server(statusCode: statusCode)
            default:
                return .client(statusCode: statusCode)
            }
        case let .archiveUnreadable(reason):
            #if DEBUG
            print("Tile archive unreadable \(tile): \(reason)")
            #endif
            if TileNoticeThrottle.archiveUnreadable.shouldLog() {
                logger.warning("ImmersiveMap: the tiles at \(address, privacy: .public) could not be read (\(reason, privacy: .public)). Check that the URL points at a PMTiles v3 archive of gzip or uncompressed MVT tiles, or is a template of such tiles' addresses.")
            }
            return .archiveUnavailable
        case .nonHTTPResponse:
            #if DEBUG
            print("Tile archive request returned non-HTTP response \(tile)")
            #endif
            return .nonHTTPResponse
        case let .network(description):
            #if DEBUG
            print("Downloading tile failed \(tile): \(description)")
            #endif
            return .network
        }
    }
}
