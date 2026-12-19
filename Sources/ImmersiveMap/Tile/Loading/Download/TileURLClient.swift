// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import PMTiles

/// Reads tiles by address, one request each, at a URL with `{z}`, `{x}` and
/// `{y}` in it (`ImmersiveMapTileSource.tileURLTemplate`, the buildings' and
/// the models' tiles). It knows nothing of what the bytes are, and its failures are the
/// archive client's, so a caller tells the two sources' apart no more than
/// the retry rules do.
final class TileURLClient: Sendable {
    enum Outcome: Equatable, Sendable {
        /// The tile's bytes, decompressed.
        case tile(Data)
        /// The host has no such tile: HTTP 204, 404 or 410.
        case missing
    }

    /// The answer to a request that names the copy the caller holds.
    enum ConditionalOutcome: Equatable, Sendable {
        /// The tile's bytes, decompressed, and the ETag the host gave them.
        case tile(Data, etag: String?)
        /// HTTP 304: the copy the caller holds is the host's.
        case notModified
        /// The host has no such tile: HTTP 204, 404 or 410.
        case missing
    }

    /// Fetches a URL with the header fields given added to the client's own.
    typealias Fetcher = @Sendable (URL, [String: String]) async throws -> PMTilesArchiveClient.RangeResponse

    private let template: String
    private let fetch: Fetcher

    init(template: String, requestHeaders: [String: String], session: URLSession) {
        self.template = template
        self.fetch = { url, extraHeaders in
            var request = URLRequest(url: url)
            request.assumesHTTP3Capable = true
            for (field, value) in requestHeaders.merging(extraHeaders, uniquingKeysWith: { $1 }) {
                request.setValue(value, forHTTPHeaderField: field)
            }
            return try await PMTilesArchiveClient.response(to: request, session: session)
        }
    }

    /// The test seam: a fetcher in place of the session.
    init(template: String, fetch: @escaping Fetcher) {
        self.template = template
        self.fetch = fetch
    }

    /// The address of a tile, nil for a template that makes no URL.
    func url(for tile: Tile) -> URL? {
        tile.url(template: template)
    }

    /// The tile's bytes. Throws `PMTilesArchiveClient.Failure` when the host
    /// did not answer, or answered with anything but a tile or the lack of one.
    func tileBytes(_ tile: Tile) async throws -> Outcome {
        switch try await tileBytes(tile, ifNoneMatch: nil) {
        case .tile(let data, _):
            return .tile(data)
        case .missing:
            return .missing
        case .notModified:
            // Not asked for: a host that answers so has no tile to give.
            throw PMTilesArchiveClient.Failure.http(statusCode: 304, body: Data(), retryAfter: nil)
        }
    }

    /// The tile's bytes, or word that the copy of ETag `etag` the caller
    /// holds is still the host's (`If-None-Match`). Throws as `tileBytes(_:)`.
    func tileBytes(_ tile: Tile, ifNoneMatch etag: String?) async throws -> ConditionalOutcome {
        guard let url = url(for: tile) else {
            throw PMTilesArchiveClient.Failure.archiveUnreadable("the tile URL template makes no URL")
        }
        let response = try await fetch(url, etag.map { ["If-None-Match": $0] } ?? [:])
        switch response.statusCode {
        case 200:
            let etag = response.header("ETag")
            // A host that sends a gzipped tile without saying so: the
            // session has inflated the ones it was told about.
            guard response.body.starts(with: [0x1f, 0x8b]) else {
                return .tile(response.body, etag: etag)
            }
            do {
                return .tile(try PMTilesGzip.inflate(response.body), etag: etag)
            } catch {
                throw PMTilesArchiveClient.Failure.archiveUnreadable("tile \(tile.z)/\(tile.x)/\(tile.y): \(error)")
            }
        case 304 where etag != nil:
            return .notModified
        case 204, 404, 410:
            return .missing
        default:
            throw PMTilesArchiveClient.Failure.http(statusCode: response.statusCode,
                                                    body: response.body,
                                                    retryAfter: response.header("Retry-After").flatMap(TimeInterval.init))
        }
    }
}
