// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import Metal
import ModelTileFormat
import os
import PMTiles

/// The store of the model tiles: the tiles a frame wants, of the zooms its
/// rings show (`PyramidCoverage`), loaded and released with the camera. The
/// tiles the frame has left stay loaded within the budget, and a frame that
/// draws one in place of a tile still on its way holds it. Ground in a zoom
/// the source lacks has no models.
///
/// The disk keeps a model tile as its source sent it, inflated. A tile of
/// version 6 is then in the form the GPU takes (`ModelTileContents`): one
/// seen before is uploaded with no network and no decoding, its blocks
/// loaded from the file straight into the GPU's buffers and texture
/// (`ModelTileMesh`). A tile of version 7 (`CompactModelTile`) is decoded
/// from the file each time it loads.
typealias ModelTileStore = VersionedTileStore<ModelTileMesh>

extension VersionedTileSource.Kind {
    static let models = VersionedTileSource.Kind(rootDirectoryName: "MapModelTiles",
                                                 diskCacheVersion: 1,
                                                 pathExtension: "immt",
                                                 zooms: Set(ModelTileContents.zooms),
                                                 archiveTileType: .unknown,
                                                 invalidationReason: .sceneModelAssetLoaded)
}

extension VersionedTileSource {
    /// The source of a map's models: the archive where the settings name
    /// one, else the tiles at the address they give, nil for neither. The
    /// cache is the source's own, under the URL or the template.
    /// `sessionConfiguration` and `baseCachesDirectory` are a test's.
    static func models(of settings: ImmersiveMapSettings,
                       sessionConfiguration: URLSessionConfiguration = .ephemeral,
                       baseCachesDirectory: URL? = nil) -> VersionedTileSource? {
        let models = settings.modelArchive
        let template = models.archiveURL == nil ? models.tileURLTemplate : nil
        guard let cacheKey = models.archiveURL?.absoluteString ?? template else {
            return nil
        }
        return VersionedTileSource(kind: .models,
                                   archiveURL: models.archiveURL,
                                   tileURLTemplate: template,
                                   requestHeaders: models.requestHeaders,
                                   cacheKey: cacheKey,
                                   diskCacheSizeInBytes: models.diskCacheSizeInBytes,
                                   clearsDiskCache: settings.tiles.cache.clearDiskCachesOnLaunch,
                                   sessionConfiguration: sessionConfiguration,
                                   baseCachesDirectory: baseCachesDirectory)
    }
}

extension VersionedTileStore where Contents == ModelTileMesh {
    /// The store of a map's settings: nil for a map without a source of
    /// models, and for a device whose GPU does not sample the textures a
    /// model tile carries, where the map keeps its own buildings.
    /// `localTiles` is the model tiles the app gave the map, drawn in place
    /// of the source's. The source comes with the store for a refresh
    /// (`VersionedTileSource.refresh`).
    static func make(settings: ImmersiveMapSettings,
                     device: MTLDevice,
                     localTiles: any LocalTilesSource = EmptyLocalTilesSource()) -> (store: ModelTileStore, source: VersionedTileSource)? {
        guard settings.modelArchive.hasSource else {
            return nil
        }
        guard ModelTileMesh.isSupported(device: device) else {
            if ModelTileNotices.unsupportedDevice.shouldLog() {
                ModelTileNotices.logger.warning("ImmersiveMap: this device's GPU has no ASTC textures, so the building models are not loaded and the map draws its own buildings.")
            }
            return nil
        }
        // After the device is known to take the tiles: a source made clears
        // and trims its cache.
        guard let source = VersionedTileSource.models(of: settings) else {
            return nil
        }
        let store = ModelTileStore(device: device,
                                   costLimitBytes: settings.modelArchive.memoryBudgetInBytes,
                                   localTiles: localTiles,
                                   answer: { tile, held in try await source.tile(tile, held: held) },
                                   discardCachedTile: { tile in source.discardCachedTile(tile) })
        return (store, source)
    }

    /// The tile bytes from a closure: a test's.
    convenience init(device: MTLDevice,
                     costLimitBytes: Int,
                     loadTile: @escaping @Sendable (Tile) async throws -> VersionedTileSource.Outcome,
                     discardCachedTile: @escaping @Sendable (Tile) -> Void = { _ in },
                     now: @escaping @Sendable () -> TimeInterval = { Date().timeIntervalSinceReferenceDate },
                     networkAvailability: NetworkAvailability = .shared) {
        self.init(device: device,
                  costLimitBytes: costLimitBytes,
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
                     costLimitBytes: Int,
                     localTiles: any LocalTilesSource = EmptyLocalTilesSource(),
                     answer: @escaping @Sendable (Tile, VersionedTileSource.Held?) async throws -> VersionedTileSource.Answer,
                     discardCachedTile: @escaping @Sendable (Tile) -> Void = { _ in },
                     now: @escaping @Sendable () -> TimeInterval = { Date().timeIntervalSinceReferenceDate },
                     networkAvailability: NetworkAvailability = .shared) {
        self.init(costLimitBytes: costLimitBytes,
                  invalidationReason: VersionedTileSource.Kind.models.invalidationReason,
                  now: now,
                  networkAvailability: networkAvailability) { tile, held in
            if let local = localTiles.tile(tile) {
                if let held, held.sourceETag == local.tag {
                    return .unchanged
                }
                guard local.data.isEmpty == false else {
                    return .empty
                }
                // Not kept on disk, nor a copy there dropped for it: it is
                // not the source's.
                return try await Self.decode(local.data, of: tile, fileURL: nil, sourceETag: local.tag, isConfirmed: true, device: device, discardCachedTile: { _ in })
            }
            // The source is not asked by the tag of a tile the app gave
            // before.
            let heldTile = held.map { VersionedTileSource.Held(etag: LocalTile.isLocalTag($0.sourceETag) ? nil : $0.sourceETag) }
            return try await Self.load(tile, held: heldTile, device: device, answer: answer, discardCachedTile: discardCachedTile)
        }
    }

    private static func load(_ tile: Tile,
                             held: VersionedTileSource.Held?,
                             device: MTLDevice,
                             answer: @Sendable (Tile, VersionedTileSource.Held?) async throws -> VersionedTileSource.Answer,
                             discardCachedTile: @Sendable (Tile) -> Void) async throws -> Loaded {
        let outcome: VersionedTileSource.Answer
        do {
            outcome = try await answer(tile, held)
        } catch PMTilesArchiveClient.Failure.archiveUnreadable(let reason) {
            // Not an archive of model tiles, not one at all, or a template
            // that makes no URL: nothing a
            // retry changes soon, but the URL may be fixed on the server,
            // so it stays a failure with a pause and not an empty tile.
            if ModelTileNotices.archiveUnreadable.shouldLog() {
                ModelTileNotices.logger.warning("ImmersiveMap: the model tiles could not be read (\(reason, privacy: .public)). Check that modelArchive(_:headers:) points at a PMTiles v3 archive of model tiles, or modelTileURLTemplate(_:headers:) at a URL with {z}, {x} and {y} in it.")
            }
            throw PMTilesArchiveClient.Failure.archiveUnreadable(reason)
        }
        switch outcome {
        case .tile(let data, let fileURL, let etag, let isConfirmed):
            return try await decode(data, of: tile, fileURL: fileURL, sourceETag: etag, isConfirmed: isConfirmed, device: device, discardCachedTile: discardCachedTile)
        case .unchanged:
            return .unchanged
        case .missing:
            return .empty
        case .zoomMissing:
            return .zoomMissing
        }
    }

    /// The tile's bytes decoded and put on the GPU, or word that they
    /// cannot be.
    private static func decode(_ data: Data,
                               of tile: Tile,
                               fileURL: URL?,
                               sourceETag: String?,
                               isConfirmed: Bool,
                               device: MTLDevice,
                               discardCachedTile: @Sendable (Tile) -> Void) async throws -> Loaded {
        func checkPlace(_ decoded: Tile) throws {
            guard decoded == tile else {
                throw ModelTileFormatError.malformed("the tile says it is \(decoded.z)/\(decoded.x)/\(decoded.y)")
            }
        }
        do {
            let mesh: ModelTileMesh
            if ModelTileContents.formatVersion(of: data) == CompactModelTile.version {
                let contents = try CompactModelTile(decoding: data)
                try checkPlace(contents.tile)
                mesh = try ModelTileMesh.make(compact: contents, sourceETag: sourceETag, device: device)
            } else {
                let contents = try ModelTileContents(decoding: data)
                try checkPlace(contents.tile)
                mesh = try await ModelTileMesh.make(contents: contents, data: data, fileURL: fileURL, sourceETag: sourceETag, device: device)
            }
            return .contents(mesh, costInBytes: mesh.costInBytes, isConfirmed: isConfirmed)
        } catch let error as ModelTileFormatError {
            // The bytes may be a cached file cut short: without it the next
            // session asks the source again.
            discardCachedTile(tile)
            ModelTileNotices.logger.warning("ImmersiveMap: model tile \(tile.z, privacy: .public)/\(tile.x, privacy: .public)/\(tile.y, privacy: .public) cannot be read (\(String(describing: error), privacy: .public)). Its models are not drawn. Check that the model tiles were baked for this version of the engine.")
            return .unreadable
        }
    }
}

/// The model tiles' warnings, each let through once per interval
/// (`NoticeThrottle`): every wanted tile carries the same news.
enum ModelTileNotices {
    static let logger = Logger(subsystem: "ImmersiveMap", category: "ModelTiles")
    static let archiveUnreadable = NoticeThrottle()
    static let unsupportedDevice = NoticeThrottle()
}
