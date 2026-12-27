// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import Metal
import os
import PMTiles

/// The store of the road tiles: the tiles a frame wants, of the zooms its
/// rings show (`PyramidCoverage`), loaded and released with the camera, as
/// the model tiles are. The disk keeps a road tile as its source sent it,
/// inflated, and a tile is decoded and checked on the CPU each time it
/// loads (`PreparedRoadTile`).
typealias RoadTileStore = VersionedTileStore<RoadTileMesh>

extension VersionedTileSource.Kind {
    static let roads = VersionedTileSource.Kind(rootDirectoryName: "MapRoadTiles",
                                                diskCacheVersion: 1,
                                                pathExtension: "imrd",
                                                zooms: Set(RoadTile.zooms),
                                                archiveTileType: .unknown,
                                                invalidationReason: .sceneModelAssetLoaded)
}

extension VersionedTileSource {
    /// The source of a map's road tiles: the archive where the settings
    /// name one, else the tiles at the address they give, nil for neither.
    /// The cache is the source's own, under the URL or the template.
    static func roads(of settings: ImmersiveMapSettings) -> VersionedTileSource? {
        let roads = settings.roadArchive
        let template = roads.archiveURL == nil ? roads.tileURLTemplate : nil
        guard let cacheKey = roads.archiveURL?.absoluteString ?? template else {
            return nil
        }
        return VersionedTileSource(kind: .roads,
                                   archiveURL: roads.archiveURL,
                                   tileURLTemplate: template,
                                   requestHeaders: roads.requestHeaders,
                                   cacheKey: cacheKey,
                                   diskCacheSizeInBytes: roads.diskCacheSizeInBytes,
                                   clearsDiskCache: settings.tiles.cache.clearDiskCachesOnLaunch)
    }
}

extension VersionedTileStore where Contents == RoadTileMesh {
    /// The store of a map's settings: nil for a map without a source of
    /// road tiles, and for one with the roads turned off, which draws its
    /// own flat roads. The source comes with the store for a refresh
    /// (`VersionedTileSource.refresh`).
    static func make(settings: ImmersiveMapSettings,
                     device: MTLDevice) -> (store: RoadTileStore, source: VersionedTileSource)? {
        guard settings.roadArchive.isEnabled, let source = VersionedTileSource.roads(of: settings) else {
            return nil
        }
        let store = RoadTileStore(device: device,
                                  costLimitBytes: settings.roadArchive.memoryBudgetInBytes,
                                  answer: { tile, held in try await source.tile(tile, held: held) },
                                  discardCachedTile: { tile in source.discardCachedTile(tile) })
        return (store, source)
    }

    /// The tiles from a closure: the source's, or a test's. `held` is what
    /// the store has of a tile it asks for again after a refresh.
    convenience init(device: MTLDevice,
                     costLimitBytes: Int,
                     answer: @escaping @Sendable (Tile, VersionedTileSource.Held?) async throws -> VersionedTileSource.Answer,
                     discardCachedTile: @escaping @Sendable (Tile) -> Void = { _ in },
                     now: @escaping @Sendable () -> TimeInterval = { Date().timeIntervalSinceReferenceDate },
                     networkAvailability: NetworkAvailability = .shared) {
        self.init(costLimitBytes: costLimitBytes,
                  invalidationReason: VersionedTileSource.Kind.roads.invalidationReason,
                  now: now,
                  networkAvailability: networkAvailability) { tile, held in
            let outcome: VersionedTileSource.Answer
            do {
                outcome = try await answer(tile, held.map { VersionedTileSource.Held(etag: $0.sourceETag) })
            } catch PMTilesArchiveClient.Failure.archiveUnreadable(let reason) {
                // Not an archive of road tiles, not one at all, or a
                // template that makes no URL: nothing a retry changes soon,
                // but the URL may be fixed on the server, so it stays a
                // failure with a pause and not an empty tile.
                if RoadTileNotices.archiveUnreadable.shouldLog() {
                    RoadTileNotices.logger.warning("ImmersiveMap: the road tiles could not be read (\(reason, privacy: .public)). Check that roadArchive(_:headers:) points at a PMTiles v3 archive of road tiles, or roadTileURLTemplate(_:headers:) at their address.")
                }
                throw PMTilesArchiveClient.Failure.archiveUnreadable(reason)
            }
            switch outcome {
            case .tile(let data, _, let etag, let isConfirmed):
                do {
                    // A tile bare or in pieces: one piece that does not read refuses the answer.
                    let pieces = try RoadTilePieces.split(data, zoom: tile.z)
                    let contents = try pieces.map { try PreparedRoadTile(decoding: $0.tile, of: tile) }
                    let cells = RoadTilePieces.coveredCells(zoom: tile.z, pieces: pieces)
                    guard let mesh = try RoadTileMesh.make(contents, of: tile, cells: cells, sourceETag: etag, device: device) else {
                        return .empty
                    }
                    return .contents(mesh, costInBytes: mesh.costInBytes, isConfirmed: isConfirmed)
                } catch let error as RoadTileFormatError {
                    // The bytes may be a cached file cut short: without it
                    // the next session asks the source again.
                    discardCachedTile(tile)
                    RoadTileNotices.logger.warning("ImmersiveMap: road tile \(tile.z, privacy: .public)/\(tile.x, privacy: .public)/\(tile.y, privacy: .public) cannot be read (\(String(describing: error), privacy: .public)).")
                    return .unreadable
                }
            case .unchanged:
                return .unchanged
            case .missing:
                return .empty
            case .zoomMissing:
                return .zoomMissing
            }
        }
    }
}

/// The road tiles' warnings, each let through once per interval
/// (`NoticeThrottle`): every wanted tile carries the same news.
enum RoadTileNotices {
    static let logger = Logger(subsystem: "ImmersiveMap", category: "RoadTiles")
    static let archiveUnreadable = NoticeThrottle()
}
