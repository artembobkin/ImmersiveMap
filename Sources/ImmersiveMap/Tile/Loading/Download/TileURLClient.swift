// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import PMTiles

/// Reads tiles by address, one request each, at a URL with `{z}`, `{x}` and
/// `{y}` in it (`ImmersiveMapTileSource.tileURLTemplate`, the hosted models'
/// tiles). It knows nothing of what the bytes are, and its failures are the
/// archive client's, so a caller tells the two sources' apart no more than
/// the retry rules do.
final class TileURLClient: Sendable {
    enum Outcome: Equatable, Sendable {
        /// The tile's bytes, decompressed.
        case tile(Data)
        /// The host has no such tile: HTTP 204, 404 or 410.
        case missing
    }

    typealias Fetcher = @Sendable (URL) async throws -> PMTilesArchiveClient.RangeResponse

    private let template: String
    private let fetch: Fetcher

    init(template: String, requestHeaders: [String: String], session: URLSession) {
        self.template = template
        self.fetch = { url in
            var request = URLRequest(url: url)
            request.assumesHTTP3Capable = true
            for (field, value) in requestHeaders {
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
    /// `version` fills `{version}` in, for the template of a source whose
    /// tiles are asked of one version.
    func url(for tile: Tile, version: String = "") -> URL? {
        let version = version.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        return tile.url(template: template.replacingOccurrences(of: "{version}", with: version))
    }

    /// The tile's bytes. Throws `PMTilesArchiveClient.Failure` when the host
    /// did not answer, or answered with anything but a tile or the lack of one.
    func tileBytes(_ tile: Tile, version: String = "") async throws -> Outcome {
        guard let url = url(for: tile, version: version) else {
            throw PMTilesArchiveClient.Failure.archiveUnreadable("the tile URL template makes no URL")
        }
        let response = try await fetch(url)
        switch response.statusCode {
        case 200:
            // A host that sends a gzipped tile without saying so: the
            // session has inflated the ones it was told about.
            guard response.body.starts(with: [0x1f, 0x8b]) else {
                return .tile(response.body)
            }
            do {
                return .tile(try PMTilesGzip.inflate(response.body))
            } catch {
                throw PMTilesArchiveClient.Failure.archiveUnreadable("tile \(tile.z)/\(tile.x)/\(tile.y): \(error)")
            }
        case 204, 404, 410:
            return .missing
        default:
            throw PMTilesArchiveClient.Failure.http(statusCode: response.statusCode,
                                                    body: response.body,
                                                    retryAfter: response.header("Retry-After").flatMap(TimeInterval.init))
        }
    }
}
