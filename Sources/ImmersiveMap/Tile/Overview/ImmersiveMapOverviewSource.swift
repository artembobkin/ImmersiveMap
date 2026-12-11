// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// Where the overview's tiles come from
/// (`ImmersiveMapSettings.TileSettings.OverviewSettings.source`): the
/// archive the engine ships, or one of the map's own.
///
/// An archive of the map's own is a PMTiles file of vector tiles whose
/// layers are laid into the map's tiles of the zooms it covers, as the
/// engine's are. The style paints the layers by name (`biome`, `lake` and
/// `road` of the built-in one), so such an archive keeps those names, or
/// comes with a style that reads its own. The engine's credit for its own
/// archive (`OverviewTileSource.credit`) is shown for `.builtIn` alone:
/// the credit of another archive's data is the map's to state
/// (`ImmersiveMapView.attributionSettings`).
public enum ImmersiveMapOverviewSource: Equatable, Sendable {
    /// The archive the engine ships: the biomes, the lakes of the globe
    /// and the overview road network (`OverviewTileSource`).
    case builtIn
    /// A PMTiles archive at a URL: a file of the app's, or one read over
    /// HTTP by range requests. An archive carried in a style file
    /// (`ImmersiveMapStyleFile`) is this case too, at the file the engine
    /// keeps it in.
    case archive(URL)

    /// What tells the prepared tiles of one source from another's
    /// (`PreparedTileCacheIdentity.overviewSourceRevision`): 0 for the
    /// engine's own archive, whose changes are a format version, and for
    /// an archive its URL, with a file's size and date, so a file replaced
    /// at its path is another source.
    var preparedTileRevision: UInt64 {
        guard case .archive(let url) = self else { return 0 }
        var hasher = StableFNV1aHasher()
        hasher.combine(url.absoluteString)
        if url.isFileURL,
           let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) {
            hasher.combine(String((attributes[.size] as? NSNumber)?.int64Value ?? 0))
            hasher.combine(String((attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0))
        }
        // Never 0, which is the engine's own.
        return max(hasher.finalize(), 1)
    }
}
