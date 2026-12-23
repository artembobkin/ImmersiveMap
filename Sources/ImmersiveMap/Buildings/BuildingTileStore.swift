// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import Metal
import os
import PMTiles

/// The store of the map's building tiles: the ones a frame stands its
/// buildings from, loaded and released with the camera, apart from the
/// map's own tiles.
///
/// The disk keeps a tile as the source sent it, and each load parses it
/// again, off the main thread: a tile is tens of kilobytes, and what it is
/// parsed into depends on the style.
typealias BuildingTileStore = VersionedTileStore<BuildingTile>

extension VersionedTileSource.Kind {
    static let buildings = VersionedTileSource.Kind(rootDirectoryName: "MapBuildingTiles",
                                                    diskCacheVersion: 1,
                                                    pathExtension: "mvt",
                                                    zooms: Set(BuildingTile.zooms),
                                                    archiveTileType: .mvt,
                                                    invalidationReason: .buildingTileLoaded)
}

extension VersionedTileStore where Contents == BuildingTile {
    /// More than a store's default: a building tile is small, and a street
    /// view stands a few dozen of them.
    static var concurrentBuildingLoads: Int { 8 }

    /// The store of a map's settings, nil for a map without a source of
    /// buildings. `predecessor` is the store this one takes over from on an
    /// open map, whose buildings stand until the new ones are in.
    static func make(settings: ImmersiveMapSettings,
                     device: MTLDevice,
                     predecessor: BuildingTileStore? = nil,
                     localTiles: any LocalTilesSource = EmptyLocalTilesSource()) -> BuildingTileStore? {
        let buildings = settings.buildingTiles
        let archiveURL: URL?
        let template: String?
        let cacheKey: String
        switch buildings.source {
        case .archive(let url):
            (archiveURL, template, cacheKey) = (url, nil, url.absoluteString)
        case .tileURLTemplate(let address):
            (archiveURL, template, cacheKey) = (nil, address, address)
        case nil:
            return nil
        }
        let source = VersionedTileSource(kind: .buildings,
                                         archiveURL: archiveURL,
                                         tileURLTemplate: template,
                                         requestHeaders: buildings.requestHeaders,
                                         cacheKey: cacheKey,
                                         diskCacheSizeInBytes: buildings.diskCacheSizeInBytes,
                                         clearsDiskCache: settings.tiles.cache.clearDiskCachesOnLaunch)
        return BuildingTileStore(device: device,
                                 parser: BuildingTileParser(mapStyle: MapStyleRuntime(settings: settings)),
                                 costLimitBytes: buildings.memoryBudgetInBytes,
                                 predecessor: predecessor,
                                 localTiles: localTiles,
                                 loadTile: { tile in try await source.tileBytes(tile) },
                                 discardCachedTile: { tile in source.discardCachedTile(tile) })
    }

    /// Whether a store made with `lhs` serves a map of `rhs`: the same
    /// source and budgets, and a style that prepares the tiles alike.
    static func servesAlike(_ lhs: ImmersiveMapSettings, _ rhs: ImmersiveMapSettings) -> Bool {
        lhs.buildingTiles == rhs.buildingTiles && lhs.mapStyle.preparesTilesAlike(rhs.mapStyle)
    }

    /// The tile bytes from a closure: the source's, or a test's.
    convenience init(device: MTLDevice,
                     parser: BuildingTileParser,
                     costLimitBytes: Int,
                     predecessor: BuildingTileStore? = nil,
                     localTiles: any LocalTilesSource = EmptyLocalTilesSource(),
                     loadTile: @escaping @Sendable (Tile) async throws -> VersionedTileSource.Outcome,
                     discardCachedTile: @escaping @Sendable (Tile) -> Void = { _ in },
                     now: @escaping @Sendable () -> TimeInterval = { Date().timeIntervalSinceReferenceDate },
                     networkAvailability: NetworkAvailability = .shared) {
        self.init(costLimitBytes: costLimitBytes,
                  invalidationReason: VersionedTileSource.Kind.buildings.invalidationReason,
                  maximumConcurrentLoads: Self.concurrentBuildingLoads,
                  predecessor: predecessor,
                  now: now,
                  networkAvailability: networkAvailability) { tile, _ in
            // A tile the app gave is parsed in place of the source's, and
            // never kept on disk.
            let local = localTiles.tile(tile)
            let outcome: VersionedTileSource.Outcome
            do {
                if let local {
                    outcome = local.data.isEmpty ? .missing : .tile(local.data, fileURL: nil)
                } else {
                    outcome = try await loadTile(tile)
                }
            } catch {
                if BuildingTileNotices.loadFailed.shouldLog() {
                    BuildingTileNotices.logger.warning("ImmersiveMap: the building tiles could not be read (\(String(describing: error), privacy: .public)). The map stands without them until they are. Check that buildingTiles(_:headers:) points at building tiles.")
                }
                throw error
            }
            guard case .tile(let data, _) = outcome else {
                if case .zoomMissing = outcome { return .zoomMissing }
                return .empty
            }
            let parsed: ParsedBuildingTile?
            do {
                parsed = try parser.parse(tile: tile, mvtData: data)
            } catch {
                // The bytes may be a cached file cut short: without it the
                // next session asks the source again.
                if local == nil {
                    discardCachedTile(tile)
                }
                BuildingTileNotices.logger.warning("ImmersiveMap: building tile \(tile.z, privacy: .public)/\(tile.x, privacy: .public)/\(tile.y, privacy: .public) cannot be read (\(String(describing: error), privacy: .public)). Its buildings are not drawn.")
                return .unreadable
            }
            guard let parsed else { return .empty }
            guard let contents = BuildingTile(parsed: parsed, device: device) else {
                throw BuildingTileError.allocationFailed
            }
            return .contents(contents, costInBytes: contents.costInBytes)
        }
    }
}

enum BuildingTileError: Error {
    case allocationFailed
}

/// The building tiles' warnings, the failure to load let through once per
/// interval (`NoticeThrottle`): every wanted tile carries the same news.
enum BuildingTileNotices {
    static let logger = Logger(subsystem: "ImmersiveMap", category: "BuildingTiles")
    static let loadFailed = NoticeThrottle()
}
