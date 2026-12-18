// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// The hosted ImmersiveMap tiles: vector tiles built from OpenStreetMap
/// data, under ODbL, the tiles of the buildings from zoom 14 on, and the
/// tiles of building models, each at an address of its own. The style files
/// the engine ships name all three, so a bare `ImmersiveMapView()` renders
/// with them, `.modelArchive(nil)` leaves the models out and
/// `.buildingTiles(nil)` the buildings. These are the service's addresses for an app to name
/// and for the engine to know the hosted tiles by (their credit, their
/// cache revision): a map reads only the addresses its style file holds.
/// Pointing the map elsewhere is one
/// `.tileURLTemplate(_:maximumZoom:headers:)`, `.tileArchive(_:headers:)`,
/// `.buildingTiles(_:headers:)` or `.modelArchive(_:headers:)` call.
public enum ImmersiveMapTilesService {
    /// The hosted vector tiles by address, which the style files the engine
    /// ships name. The planet's date is in it, so a
    /// tile never changes under its address, and the CDN keeps it for good:
    /// a new planet is a new template, which starts new cache namespaces.
    public static let tileURLTemplate = "https://tiles.immersivemap.dev/20260922/{z}/{x}/{y}.mvt"

    /// The same planet as one PMTiles archive, for a map that reads it by
    /// byte ranges (`.tileArchive(ImmersiveMapTilesService.tileArchiveURL)`)
    /// and for an app that takes a copy of it. The file name carries the planet's date:
    /// a new planet is a new URL, which starts new cache namespaces. An
    /// archive may also be overwritten under one fixed name: the engine
    /// tells the uploads apart by the ETag the host gives the file, and
    /// parses again the tiles it kept from the older one.
    public static let tileArchiveURL = URL(string: "https://tiles.immersivemap.dev/20260922.pmtiles")!

    /// The deepest zoom the hosted tiles ship: the depth a map plans by
    /// before it has read any archive's header
    /// (`TileSettings.CoverageSettings.provisionalMaximumZoomLevel`).
    static let maximumTileZoomLevel = 15

    /// The hosted building models (`ModelArchiveSettings`). The URL names
    /// them in settings and style files: the engine reads their tiles by
    /// address (`modelTileURLTemplate`), not out of this archive.
    public static let modelArchiveURL = URL(string: "https://tiles.immersivemap.dev/models.pmtiles")!

    /// The tiles of the hosted models by address, at zooms 14, 15 and 16.
    /// HTTP 204 is a tile with no models, and each tile carries an ETag of
    /// its own that a later request sends back (`ModelTileSource`).
    static let modelTileURLTemplate = "https://tiles.immersivemap.dev/models/{z}/{x}/{y}.tile"

    /// The hosted buildings by address, zooms 14 and 15, with the models
    /// that stand in for some of them named
    /// (`ImmersiveMapBuildingTileSource`). The `1` is the format's version.
    /// HTTP 204 is a tile with no buildings, and each tile carries an ETag
    /// of its own.
    public static let buildingTileURLTemplate = "https://tiles.immersivemap.dev/buildings/1/{z}/{x}/{y}.mvt"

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
