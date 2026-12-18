// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import Metal
import ModelTileFormat
import os
import PMTiles

/// The store of the model tiles: the tiles of the zoom of the level of
/// detail a frame shows (`ModelTileDetail`), loaded and released with the
/// camera. The tiles of another level stay loaded like any tile the frame
/// has left, and a frame that draws one in place of a tile still on its way
/// holds it. A zoom the archive lacks is a level of detail that was not
/// baked, and the frame shows another in its place.
///
/// What the disk keeps of a model tile is the tile in the form the GPU
/// takes (`ModelTileContents`): a tile seen before is uploaded with no
/// network and no decoding, its blocks loaded from the file straight into
/// the GPU's buffers and texture (`ModelTileMesh`).
typealias ModelTileStore = VersionedTileStore<ModelTileMesh>

extension VersionedTileSource.Kind {
    static let models = VersionedTileSource.Kind(rootDirectoryName: "MapModelTiles",
                                                 diskCacheVersion: 1,
                                                 pathExtension: "immt",
                                                 zooms: Set(ModelTileDetail.allCases.map(\.tileZoom)),
                                                 archiveTileType: .unknown,
                                                 invalidationReason: .sceneModelAssetLoaded)
}

extension VersionedTileStore where Contents == ModelTileMesh {
    /// The store of a map's settings: nil for a map without a model
    /// archive, and for a device whose GPU does not sample the textures a
    /// model tile carries, where the map keeps its own buildings.
    static func make(settings: ImmersiveMapSettings, device: MTLDevice) -> ModelTileStore? {
        let archive = settings.modelArchive
        guard let archiveURL = archive.archiveURL else {
            return nil
        }
        guard ModelTileMesh.isSupported(device: device) else {
            if ModelTileNotices.unsupportedDevice.shouldLog() {
                ModelTileNotices.logger.warning("ImmersiveMap: this device's GPU has no ASTC textures, so the model archive is not loaded and the map draws its own buildings.")
            }
            return nil
        }
        // The hosted archive's tiles are at addresses of their own, which
        // a CDN keeps close to whoever asks.
        let source = VersionedTileSource(kind: .models,
                                         archiveURL: archiveURL,
                                         tileURLTemplate: archive.tileURLTemplate,
                                         requestHeaders: archive.requestHeaders,
                                         cacheKey: archiveURL.absoluteString,
                                         diskCacheSizeInBytes: archive.diskCacheSizeInBytes,
                                         clearsDiskCache: settings.tiles.cache.clearDiskCachesOnLaunch)
        return ModelTileStore(device: device,
                              costLimitBytes: archive.memoryBudgetInBytes,
                              loadTile: { tile in try await source.tileBytes(tile) },
                              discardCachedTile: { tile in source.discardCachedTile(tile) })
    }

    /// The tile bytes from a closure: the source's, or a test's.
    convenience init(device: MTLDevice,
                     costLimitBytes: Int,
                     loadTile: @escaping @Sendable (Tile) async throws -> VersionedTileSource.Outcome,
                     discardCachedTile: @escaping @Sendable (Tile) -> Void = { _ in },
                     now: @escaping @Sendable () -> TimeInterval = { Date().timeIntervalSinceReferenceDate },
                     networkAvailability: NetworkAvailability = .shared) {
        self.init(costLimitBytes: costLimitBytes,
                  invalidationReason: VersionedTileSource.Kind.models.invalidationReason,
                  now: now,
                  networkAvailability: networkAvailability) { tile in
            try await Self.load(tile, device: device, loadTile: loadTile, discardCachedTile: discardCachedTile)
        }
    }

    private static func load(_ tile: Tile,
                             device: MTLDevice,
                             loadTile: @Sendable (Tile) async throws -> VersionedTileSource.Outcome,
                             discardCachedTile: @Sendable (Tile) -> Void) async throws -> Loaded {
        let outcome: VersionedTileSource.Outcome
        do {
            outcome = try await loadTile(tile)
        } catch PMTilesArchiveClient.Failure.archiveUnreadable(let reason) {
            // Not an archive of model tiles, or not one at all: nothing a
            // retry changes soon, but the URL may be fixed on the server,
            // so it stays a failure with a pause and not an empty tile.
            if ModelTileNotices.archiveUnreadable.shouldLog() {
                ModelTileNotices.logger.warning("ImmersiveMap: the model archive could not be read (\(reason, privacy: .public)). Check that modelArchive(_:headers:) points at a PMTiles v3 archive of model tiles.")
            }
            throw PMTilesArchiveClient.Failure.archiveUnreadable(reason)
        }
        let data: Data
        let fileURL: URL?
        switch outcome {
        case .tile(let tileData, let tileFileURL):
            data = tileData
            fileURL = tileFileURL
        case .missing:
            return .empty
        case .zoomMissing:
            return .zoomMissing
        }
        do {
            let contents = try ModelTileContents(decoding: data)
            guard contents.tile == tile else {
                throw ModelTileFormatError.malformed("the tile says it is \(contents.tile.z)/\(contents.tile.x)/\(contents.tile.y)")
            }
            let mesh = try await ModelTileMesh.make(contents: contents, data: data, fileURL: fileURL, device: device)
            return .contents(mesh, costInBytes: mesh.costInBytes)
        } catch let error as ModelTileFormatError {
            // The bytes may be a cached file cut short: without it the next
            // session reads the archive again.
            discardCachedTile(tile)
            ModelTileNotices.logger.warning("ImmersiveMap: model tile \(tile.z, privacy: .public)/\(tile.x, privacy: .public)/\(tile.y, privacy: .public) cannot be read (\(String(describing: error), privacy: .public)). Its models are not drawn. Check that the model archive was baked for this version of the engine.")
            return .empty
        }
    }
}

/// The model archive's warnings, each let through once per interval
/// (`NoticeThrottle`): every wanted tile carries the same news.
enum ModelTileNotices {
    static let logger = Logger(subsystem: "ImmersiveMap", category: "ModelTiles")
    static let archiveUnreadable = NoticeThrottle()
    static let unsupportedDevice = NoticeThrottle()
}
