// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// Where the tiles of the map's buildings come from: each at an address of
/// its own, or all of them in one PMTiles archive, a file on the device
/// among them (`ImmersiveMapView.buildingTiles(_:headers:)`).
///
/// A tile is MVT with one layer, `buildings`, of polygons at zooms 11
/// to 17. Zooms 11 and 12 stack volumes of whole blocks by height. Zooms
/// 13 and 14 merge neighbours of similar height. At 15 through 17 every
/// building stands apart, as does any building with a model at its zoom.
/// An individual shape's id is its OSM element. Its tags:
///
/// - `kind`: `building`, or `building_part` for a part of one.
/// - `height`, `min_height`: where it ends and starts, metres over the
///   ground. Either may be absent.
/// - `model`: the id of the model that stands in for it, letter for letter
///   as the model tiles have it. Absent for a building with none.
public enum ImmersiveMapBuildingTileSource: Equatable, Sendable {
    /// One PMTiles v3 archive, read over HTTP(S) range requests, or from
    /// disk for a file URL. A query string is sent as written, so a key
    /// can live there.
    case archive(URL)
    /// A tile by its address: a URL over HTTP(S) with `{z}`, `{x}` and
    /// `{y}` in it, in the XYZ scheme. HTTP 204 is a tile with no
    /// buildings. A query string is sent as written, so a key can live
    /// there.
    case tileURLTemplate(String)
}
