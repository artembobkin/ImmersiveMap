// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import ModelTileFormat
import PMTiles

/// The source of model tiles given apart from the buildings
/// (`ModelArchiveSettings.archiveURL`, `tileURLTemplate`). No store reads
/// it: the models a map draws come in its building tiles
/// (`BuildingTileStore`), and of these settings the map takes only whether
/// the models draw (`ModelArchiveSettings.hasSource`). It stays until the
/// settings themselves go from the style file's schema, which is the
/// core's to change for every engine.
extension VersionedTileSource.Kind {
    static let models = VersionedTileSource.Kind(rootDirectoryName: "MapModelTiles",
                                                 diskCacheVersion: 1,
                                                 pathExtension: "immt",
                                                 zooms: Set(ModelTileContents.zooms),
                                                 archiveTileType: .unknown,
                                                 invalidationReason: .sceneModelAssetLoaded)
}

extension VersionedTileSource {
    /// The source the settings name: the archive where they name one, else
    /// the tiles at the address they give, nil for neither. The cache is
    /// the source's own, under the URL or the template.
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
