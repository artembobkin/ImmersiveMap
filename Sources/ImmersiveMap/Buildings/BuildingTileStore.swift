// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import Metal
import ModelTileFormat
import os
import PMTiles

/// The store of the map's building tiles: the ones a frame stands its
/// buildings from, loaded and released with the camera, apart from the
/// map's own tiles.
///
/// The disk keeps a tile as the source sent it, and each load parses it
/// again, off the main thread: a tile is tens of kilobytes, and what it is
/// parsed into depends on the style.
///
/// A tile carries the models of its place (`BuildingTileModels`), decoded
/// in the same load and kept with it, so the models have no store, no
/// request and no planner of their own. A tile by address is kept with its
/// ETag and asked for with it after a refresh, as HTTP 304 says it has not
/// changed.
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
    /// open map, whose buildings stand until the new ones are in. The
    /// source comes with the store for a refresh
    /// (`VersionedTileSource.refresh`).
    static func make(settings: ImmersiveMapSettings,
                     device: MTLDevice,
                     predecessor: BuildingTileStore? = nil,
                     localTiles: any LocalTilesSource = EmptyLocalTilesSource()) -> (store: BuildingTileStore, source: VersionedTileSource)? {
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
        let store = BuildingTileStore(device: device,
                                      parser: BuildingTileParser(mapStyle: MapStyleRuntime(settings: settings)),
                                      costLimitBytes: buildings.memoryBudgetInBytes,
                                      partLimits: buildings.partLimits,
                                      predecessor: predecessor,
                                      localTiles: localTiles,
                                      answer: { tile, held in try await source.tile(tile, held: held) },
                                      discardCachedTile: { tile in source.discardCachedTile(tile) })
        return (store, source)
    }

    /// Whether a store made with `lhs` serves a map of `rhs`: the same
    /// source and budgets, and a style that prepares the tiles alike.
    static func servesAlike(_ lhs: ImmersiveMapSettings, _ rhs: ImmersiveMapSettings) -> Bool {
        // The limits of a frame are read by the frame, not by a store.
        var headless = lhs.buildingTiles.withFrameLimits(of: rhs.buildingTiles)
        headless.requestHeaders = rhs.buildingTiles.requestHeaders
        return headless == rhs.buildingTiles && lhs.mapStyle.preparesTilesAlike(rhs.mapStyle)
    }

    /// The tile bytes from a closure: a test's.
    convenience init(device: MTLDevice,
                     parser: BuildingTileParser,
                     costLimitBytes: Int,
                     partLimits: ImmersiveMapSettings.ModelPartLimits,
                     predecessor: BuildingTileStore? = nil,
                     localTiles: any LocalTilesSource = EmptyLocalTilesSource(),
                     loadTile: @escaping @Sendable (Tile) async throws -> VersionedTileSource.Outcome,
                     discardCachedTile: @escaping @Sendable (Tile) -> Void = { _ in },
                     now: @escaping @Sendable () -> TimeInterval = { Date().timeIntervalSinceReferenceDate },
                     networkAvailability: NetworkAvailability = .shared) {
        self.init(device: device,
                  parser: parser,
                  costLimitBytes: costLimitBytes,
                  partLimits: partLimits,
                  predecessor: predecessor,
                  localTiles: localTiles,
                  answer: { tile, _ in
                      switch try await loadTile(tile) {
                      case .tile(let data, let fileURL):
                          return .tile(data, fileURL: fileURL, etag: nil, isConfirmed: true)
                      case .missing:
                          return .missing
                      case .zoomMissing:
                          return .zoomMissing
                      }
                  },
                  discardCachedTile: discardCachedTile,
                  now: now,
                  networkAvailability: networkAvailability)
    }

    /// The tiles from a closure: the source's, or a test's. `held` is what
    /// the store has of a tile it asks for again after a refresh.
    convenience init(device: MTLDevice,
                     parser: BuildingTileParser,
                     costLimitBytes: Int,
                     partLimits: ImmersiveMapSettings.ModelPartLimits,
                     predecessor: BuildingTileStore? = nil,
                     localTiles: any LocalTilesSource = EmptyLocalTilesSource(),
                     answer: @escaping @Sendable (Tile, VersionedTileSource.Held?) async throws -> VersionedTileSource.Answer,
                     discardCachedTile: @escaping @Sendable (Tile) -> Void = { _ in },
                     now: @escaping @Sendable () -> TimeInterval = { Date().timeIntervalSinceReferenceDate },
                     networkAvailability: NetworkAvailability = .shared) {
        self.init(costLimitBytes: costLimitBytes,
                  invalidationReason: VersionedTileSource.Kind.buildings.invalidationReason,
                  maximumConcurrentLoads: Self.concurrentBuildingLoads,
                  predecessor: predecessor,
                  now: now,
                  networkAvailability: networkAvailability) { tile, held in
            // A tile the app gave is parsed in place of the source's, and
            // never kept on disk.
            let local = localTiles.tile(tile)
            if let local, !local.addsBuildingModels {
                if let held, held.sourceETag == local.tag {
                    return .unchanged
                }
                guard local.data.isEmpty == false else {
                    return .empty
                }
                return try Self.contents(of: tile, data: local.data, sourceETag: local.tag, isConfirmed: true, parser: parser, partLimits: partLimits, device: device, discardCachedTile: { _ in })
            }
            // A recipe export adds only its own models. Keep the source
            // buildings, their roofs, and any landmarks at this address.
            let overlay: ModelTileMesh?
            if let local {
                overlay = try Self.modelMesh(in: local.data, tile: tile, sourceETag: local.tag, partLimits: partLimits, device: device)
            } else {
                overlay = nil
            }
            let outcome: VersionedTileSource.Answer
            do {
                // The source is not asked by the tag of a tile the app gave
                // before.
                let prior: VersionedTileSource.Held? = held.flatMap {
                    LocalTile.isLocalTag($0.sourceETag) ? nil : VersionedTileSource.Held(etag: $0.sourceETag)
                }
                outcome = try await answer(tile, overlay == nil ? prior : nil)
            } catch {
                if BuildingTileNotices.loadFailed.shouldLog() {
                    BuildingTileNotices.logger.warning("ImmersiveMap: the building tiles could not be read (\(String(describing: error), privacy: .public)). The map stands without them until they are. Check that buildingTiles(_:headers:) points at building tiles.")
                }
                guard overlay != nil, !Task.isCancelled else { throw error }
                outcome = .missing
            }
            switch outcome {
            case .tile(let data, _, let etag, let isConfirmed):
                return try Self.contents(of: tile, data: data, generated: overlay, sourceETag: local?.tag ?? etag, isConfirmed: isConfirmed, parser: parser, partLimits: partLimits, device: device, discardCachedTile: discardCachedTile)
            case .unchanged:
                return .unchanged
            case .missing, .zoomMissing:
                if let overlay {
                    return try Self.contents(of: tile, data: Data(), generated: overlay, sourceETag: local?.tag,
                                             isConfirmed: true, parser: parser, partLimits: partLimits, device: device, discardCachedTile: { _ in })
                }
                if case .zoomMissing = outcome { return .zoomMissing }
                return .empty
            }
        }
    }

    private static func modelMesh(in data: Data, tile: Tile, sourceETag: String?,
                                  partLimits: ImmersiveMapSettings.ModelPartLimits, device: MTLDevice) throws -> ModelTileMesh? {
        let fields = try BuildingTileModels.fields(of: data)
        if let bytes = fields.models {
            let decoded = try CompactModelTile(decoding: bytes)
            guard decoded.tile == tile else {
                throw ModelTileFormatError.malformed("the models say they are of \(decoded.tile.z)/\(decoded.tile.x)/\(decoded.tile.y)")
            }
            // An unknown or incomplete optional stream must never hide
            // an otherwise usable painted building.
            var instances: ModelTileInstanceMesh?
            var partLoad: ModelTilePartLoad?
            if let parts = fields.instances {
                do {
                    let data = try ModelTileInstances(decoding: parts, owners: decoded)
                    let load = ModelTilePartLoad(data, in: decoded)
                    partLoad = load
                    if load.canUpload(within: partLimits) && tile.z > BuildingTile.deepestLayeredZoom {
                        instances = try ModelTileInstanceMesh(data, indexCount: decoded.indices.count,
                                                              shadowIndexCount: decoded.shadowIndices.count, device: device)
                    }
                } catch {
                    BuildingTileNotices.logger.warning("ImmersiveMap: using compact buildings for \(tile.z)/\(tile.x)/\(tile.y) (\(String(describing: error), privacy: .public)).")
                }
            }
            if instances == nil { partLoad = partLoad?.painted(in: decoded) }
            return try ModelTileMesh.make(compact: decoded, instances: instances, partLoad: partLoad,
                                          sourceETag: sourceETag, device: device)
        }
        return nil
    }

    /// The tile's bytes parsed and put on the GPU, its buildings and the
    /// models it carries, or word that they cannot be.
    private static func contents(of tile: Tile,
                                 data: Data,
                                 generated: ModelTileMesh? = nil,
                                 sourceETag: String?,
                                 isConfirmed: Bool,
                                 parser: BuildingTileParser,
                                 partLimits: ImmersiveMapSettings.ModelPartLimits,
                                 device: MTLDevice,
                                 discardCachedTile: @Sendable (Tile) -> Void) throws -> Loaded {
        let parsed: ParsedBuildingTile?
        var models: ModelTileMesh?
        do {
            parsed = data.isEmpty ? nil : try parser.parse(tile: tile, mvtData: data)
            models = try Self.modelMesh(in: data, tile: tile, sourceETag: sourceETag, partLimits: partLimits, device: device)
        } catch ModelTileMeshError.allocationFailed {
            throw BuildingTileError.allocationFailed
        } catch {
            // The bytes may be a cached file cut short: without it the
            // next session asks the source again.
            discardCachedTile(tile)
            BuildingTileNotices.logger.warning("ImmersiveMap: building tile \(tile.z, privacy: .public)/\(tile.x, privacy: .public)/\(tile.y, privacy: .public) cannot be read (\(String(describing: error), privacy: .public)). Its buildings are not drawn.")
            return .unreadable
        }
        guard parsed != nil || models != nil || generated != nil else { return .empty }
        guard let contents = BuildingTile(tile: tile, parsed: parsed, models: models, generated: generated, sourceETag: sourceETag, device: device) else {
            throw BuildingTileError.allocationFailed
        }
        return .contents(contents, costInBytes: contents.costInBytes, isConfirmed: isConfirmed)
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
