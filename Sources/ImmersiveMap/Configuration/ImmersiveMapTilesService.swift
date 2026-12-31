// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// The hosted ImmersiveMap tiles: vector tiles built from OpenStreetMap
/// data, under ODbL, each with the ground, the names, the buildings and the
/// models of its place. The style files the engine ships name them, so a
/// bare `ImmersiveMapView()` renders with them, `.modelArchive(nil)` leaves
/// the models out and `.buildingTiles(nil)` the buildings. These are the service's addresses for an app to name
/// and for the engine to know the hosted tiles by (their credit, their
/// cache revision): a map reads only the addresses its style file holds.
/// Pointing the map elsewhere is one
/// `.tileURLTemplate(_:maximumZoom:headers:)`, `.tileArchive(_:headers:)`,
/// `.buildingTiles(_:headers:)`, `.modelTileURLTemplate(_:headers:)` or
/// `.modelArchive(_:headers:)` call.
public enum ImmersiveMapTilesService {
    /// The hosted vector tiles by address, which the style files the engine
    /// ships name: zooms 0 to 15 are the map, and zoom 16 holds buildings
    /// and models alone (``buildingTileURLTemplate``). The planet's date is in it, so a
    /// tile never changes under its address, and the CDN keeps it for good:
    /// a new planet is a new template, which starts new cache namespaces.
    public static let tileURLTemplate = "https://tiles.immersivemap.dev/20261231/{z}/{x}/{y}.mvt"

    /// The same planet as one PMTiles archive, for a map that reads it by
    /// byte ranges (`.tileArchive(ImmersiveMapTilesService.tileArchiveURL)`)
    /// and for an app that takes a copy of it. The file name carries the planet's date:
    /// a new planet is a new URL, which starts new cache namespaces. An
    /// archive may also be overwritten under one fixed name: the engine
    /// tells the uploads apart by the ETag the host gives the file, and
    /// parses again the tiles it kept from the older one.
    ///
    /// Its deepest zoom, 16, has no ground. The engine knows that of this
    /// address, and of an archive given as the map's and as the buildings'
    /// both. A copy given as the map's alone needs `tileMaximumZoomLevel(15)`.
    public static let tileArchiveURL = URL(string: "https://tiles.immersivemap.dev/20261231.pmtiles")!

    /// The deepest zoom the hosted tiles ship: the depth a map plans by
    /// before it has read any archive's header
    /// (`TileSettings.CoverageSettings.provisionalMaximumZoomLevel`).
    static let maximumTileZoomLevel = 15

    /// The hosted building models in tiles of their own, zooms 12 to 17,
    /// which the style files the engine ships name
    /// (`ModelArchiveSettings.tileURLTemplate`). The engine draws the models
    /// the map's tiles carry and asks for none of these. HTTP 204 is a tile with no
    /// models, and each tile carries an ETag of its own that a later
    /// request sends back.
    public static let modelTileURLTemplate = "https://tiles.immersivemap.dev/models/{z}/{x}/{y}.tile"

    /// The hosted closer buildings by address, zoom 16, with their models
    /// (`ImmersiveMapBuildingTileSource`): the same tiles as
    /// ``tileURLTemplate``, one zoom past the map's. HTTP 204 is a tile with
    /// no buildings.
    public static let buildingTileURLTemplate = tileURLTemplate

    /// Manual "invalidate every cached tile" lever: bump to force all clients
    /// to re-fetch and re-parse. A new planet at a new URL does not need a
    /// bump, the URL is in the cache identity already
    /// (`PreparedTileCacheIdentity.tileSourceRevision`).
    static let contentRevision = 4

    /// The credit the data requires: OpenStreetMap, per ODbL, for the
    /// hosted archive, with the link carrying the full story. The overview
    /// the engine ships and the relief's terrain add their own credits to
    /// the line (`ImmersiveMapSettings.resolvedAttribution`,
    /// `OverviewTileSource`, `GroundReliefSettings.credit`).
    public static let attribution = ImmersiveMapAttribution(
        "© OpenStreetMap",
        linkURL: URL(string: "https://www.openstreetmap.org/copyright")
    )
}
