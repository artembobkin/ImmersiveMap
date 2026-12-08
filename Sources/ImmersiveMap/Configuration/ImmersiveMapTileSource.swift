// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// Where the map's vector tiles come from: each at an address of its own, or
/// all of them in one PMTiles archive. The tiles are the same MVT either way,
/// and how they are parsed and drawn is the map style's.
///
/// The hosted tiles come by address (`hosted`): a tile is one small file the
/// CDN keeps close to whoever asks for it, with nothing to read before the
/// first one. An archive is one file any static host serves, or an app ships
/// in its bundle.
public enum ImmersiveMapTileSource: Equatable, Sendable {
    /// One PMTiles v3 archive of MVT tiles, gzip-compressed or not, read
    /// over HTTP(S) range requests, or from disk for a file URL. A query
    /// string is sent as written, so a key can live there. See
    /// `ImmersiveMapView.tileArchive(_:headers:)`.
    case archive(URL)
    /// A tile by its address: a URL over HTTP(S) with `{z}`, `{x}` and
    /// `{y}` in it, and the deepest zoom there are tiles at. A query string
    /// is sent as written, so a key can live there. See
    /// `ImmersiveMapView.tileURLTemplate(_:maximumZoom:headers:)`.
    case tileURLTemplate(String, maximumZoom: Int)

    /// The hosted tiles, the default (`ImmersiveMapTilesService.tileURLTemplate`).
    public static let hosted = ImmersiveMapTileSource.tileURLTemplate(ImmersiveMapTilesService.tileURLTemplate,
                                                                      maximumZoom: ImmersiveMapTilesService.maximumTileZoomLevel)
}
