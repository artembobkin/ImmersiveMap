// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import PMTiles

/// Where the tiles of a layer that changes under its addresses come from,
/// the models' (`ModelTileMesh`) and the buildings' (`BuildingTile`): the
/// disk cache, and behind it tiles by address or one PMTiles archive. Such
/// tiles are requested apart from the map's own, with a session, a client
/// and a cache of their own (`Kind`).
///
/// A tile at an address is kept on disk with the ETag it came with. Asked
/// again in a later session, it is asked with that ETag (`If-None-Match`),
/// and an answer of HTTP 304 serves the copy on disk. An answer of HTTP 204
/// is a tile with nothing in it. A tile asked once in a session is not
/// asked again in it, and with no network the copy on disk serves.
///
/// A tile the layer holds already is asked for with the ETag it came with
/// (`Held`), and neither the disk nor an earlier answer of the session
/// speaks for the source then: it is `unchanged`, or it comes anew. When
/// the source may have changed (`refresh`), what is known of it is
/// forgotten, the archive's directory and the tiles asked for, and the disk
/// cache stays.
///
/// An archive is read by the client the map's is: the header and the
/// directory once, then one range request per tile. A tile the directory
/// does not list costs no request. The disk cache of an archive is keyed by
/// its URL and by the ETag the host gives it. An archive may be published
/// under one fixed name and overwritten: the ETag changes with the upload,
/// the tiles kept under the old one are left behind and removed, and the
/// map shows the new tiles with no cache to clear. The ETag comes with the
/// archive's header, which a session reads once in any case. With no
/// network the last ETag seen stands, so the tiles on disk still serve. A
/// host that sends no ETag, and an archive read from disk, are keyed by the
/// URL alone. A map that clears its disk caches on launch clears this one
/// too.
///
/// What comes back is the tile decompressed, and that is what the disk
/// keeps.
///
/// `@unchecked Sendable`: the archive client synchronises its own state,
/// the files are written atomically, and the mutable properties, the
/// archive version in use, the clients and the tiles confirmed, go through
/// `lock`.
final class VersionedTileSource: @unchecked Sendable {
    enum Outcome: Equatable {
        /// The tile's bytes, decompressed, and the file they are in when
        /// they came from the disk cache: the GPU's blocks are loaded
        /// straight from it, and the bytes are a mapping of it, read only
        /// as far as the tile's tables.
        case tile(Data, fileURL: URL?)
        /// The source has nothing in this tile.
        case missing
        /// The source holds no tiles of this tile's zoom at all.
        case zoomMissing
    }

    /// A tile the layer holds, by the ETag it came with, nil when the
    /// source sent none.
    struct Held: Equatable, Sendable {
        let etag: String?
    }

    /// The answer for a tile, with what the layer asks for it again by.
    enum Answer: Equatable {
        /// As `Outcome.tile`, with the ETag the tile came with (the
        /// archive's for a tile of an archive). `isConfirmed` is false for
        /// a copy on disk the source could not be asked about.
        case tile(Data, fileURL: URL?, etag: String?, isConfirmed: Bool)
        /// The tile held is still the source's.
        case unchanged
        case missing
        case zoomMissing
    }

    /// A layer's tiles: where its cache is and which zooms it has.
    struct Kind: Sendable {
        /// The cache's directory, one for every source of the layer.
        let rootDirectoryName: String
        /// The version of the cache's layout on disk, part of its path.
        let diskCacheVersion: Int
        /// The extension of a tile's file.
        let pathExtension: String
        /// The zooms the layer has tiles at, the only ones an address is
        /// asked for. An archive says its own.
        let zooms: Set<Int>
        /// What the tiles of an archive are, as its header says.
        let archiveTileType: PMTilesTileType
        /// What a load that ended asks for a frame with.
        let invalidationReason: RenderInvalidationReason
    }

    /// The name of the file, in the archive's directory, that remembers
    /// the version last seen.
    static let currentVersionFileName = "current"
    /// The version of a host that sends no ETag.
    static let unversionedName = "unversioned"
    /// The directory name of the tiles read by address, each kept with
    /// its own ETag.
    static let addressedName = "addressed"
    /// The extension of the file that keeps a tile's ETag, beside the tile.
    static let etagPathExtension = "etag"

    private let kind: Kind
    /// The archive the tiles are read out of, nil for tiles by address.
    private var archiveClient: PMTilesArchiveClient?
    /// Where the tiles are read by address, before an archive.
    private var addressClient: TileURLClient?
    /// The clients for other headers, nil for a source whose clients were
    /// given to it.
    private let makeClients: (@Sendable ([String: String]) -> (PMTilesArchiveClient?, TileURLClient?))?
    /// The directory of this source. The tiles of each upload of
    /// the archive are in a directory of their own under it.
    private let archiveDirectory: URL
    private let diskCacheSizeInBytes: Int
    private let lock = NSLock()
    /// The directory name of the upload in use: from the archive's ETag
    /// once a request has seen it, until then the one remembered on disk.
    private var versionName: String
    /// The tiles read by address that the host has answered for in this
    /// session: their copies on disk are the host's.
    private var confirmedTiles: Set<Tile> = []
    private let fileManager = FileManager.default
    private static let maintenanceQueue = DispatchQueue(label: "ImmersiveMap.VersionedTileSource.maintenance",
                                                        qos: .utility)

    /// `archiveURL` and `tileURLTemplate` name the source, the address
    /// read before the archive. `cacheKey` tells its cache from another
    /// source's.
    convenience init(kind: Kind,
                     archiveURL: URL?,
                     tileURLTemplate: String?,
                     requestHeaders: [String: String],
                     cacheKey: String,
                     diskCacheSizeInBytes: Int,
                     clearsDiskCache: Bool,
                     sessionConfiguration configuration: URLSessionConfiguration = .ephemeral,
                     baseCachesDirectory: URL? = nil) {
        // A tile that stops arriving for 30 s has failed for the frame's
        // purposes: the frame draws without it, and the store asks again
        // later.
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 120
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration)
        let makeClients: @Sendable ([String: String]) -> (PMTilesArchiveClient?, TileURLClient?) = { headers in
            (archiveURL.map {
                PMTilesArchiveClient(archiveURL: $0,
                                     requestHeaders: headers,
                                     session: session,
                                     tileType: kind.archiveTileType)
            },
            tileURLTemplate.map {
                TileURLClient(template: $0, requestHeaders: headers, session: session)
            })
        }
        let clients = makeClients(requestHeaders)
        self.init(kind: kind,
                  archive: clients.0,
                  addresses: clients.1,
                  makeClients: makeClients,
                  cacheKey: cacheKey,
                  diskCacheSizeInBytes: diskCacheSizeInBytes,
                  clearsDiskCache: clearsDiskCache,
                  baseCachesDirectory: baseCachesDirectory)
    }

    /// The test seam: a client over whatever fetcher the test wants, and a
    /// cache root of the test's own.
    init(kind: Kind,
         archive: PMTilesArchiveClient? = nil,
         addresses: TileURLClient? = nil,
         makeClients: (@Sendable ([String: String]) -> (PMTilesArchiveClient?, TileURLClient?))? = nil,
         cacheKey: String,
         diskCacheSizeInBytes: Int,
         clearsDiskCache: Bool,
         baseCachesDirectory: URL? = nil) {
        self.kind = kind
        self.archiveClient = archive
        self.addressClient = addresses
        self.makeClients = makeClients
        self.diskCacheSizeInBytes = max(0, diskCacheSizeInBytes)
        let cachesDirectory = baseCachesDirectory
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let rootDirectory = cachesDirectory.appendingPathComponent(kind.rootDirectoryName)
        var hasher = StableFNV1aHasher()
        hasher.combine(cacheKey)
        self.archiveDirectory = rootDirectory
            .appendingPathComponent("v\(kind.diskCacheVersion)")
            .appendingPathComponent(String(hasher.finalize(), radix: 16))
        if clearsDiskCache {
            try? FileManager.default.removeItem(at: rootDirectory)
        }
        let archiveDirectory = self.archiveDirectory
        if addresses != nil {
            // Each tile has its own ETag, so one directory: the uploads'
            // directories of the archive read before are left behind.
            self.versionName = Self.addressedName
            Self.maintenanceQueue.async {
                let fileManager = FileManager.default
                for entry in (try? fileManager.contentsOfDirectory(atPath: archiveDirectory.path)) ?? []
                where entry != Self.addressedName {
                    try? fileManager.removeItem(at: archiveDirectory.appendingPathComponent(entry))
                }
            }
        } else {
            let remembered = try? String(contentsOf: archiveDirectory.appendingPathComponent(Self.currentVersionFileName),
                                         encoding: .utf8)
            self.versionName = remembered.flatMap { $0.isEmpty ? nil : $0 } ?? Self.unversionedName
        }
        let directory = archiveDirectory.appendingPathComponent(versionName)
        let quota = self.diskCacheSizeInBytes
        Self.maintenanceQueue.async {
            Self.trim(directory: directory, toByteCount: quota, pathExtension: kind.pathExtension)
        }
    }

    /// The source may have changed: the tiles asked for after this are
    /// asked of it again, by `requestHeaders` when given. The disk cache
    /// stays, each tile on it asked for by its ETag.
    func refresh(requestHeaders: [String: String]? = nil) {
        let clients = requestHeaders.flatMap { headers in makeClients?(headers) }
        lock.lock()
        if let clients {
            (archiveClient, addressClient) = clients
        }
        let archive = archiveClient
        confirmedTiles.removeAll()
        lock.unlock()
        archive?.forgetIndex()
    }

    /// The tile's bytes from the disk, or from the archive and then kept on
    /// the disk. Throws what the archive client throws
    /// (`PMTilesArchiveClient.Failure`) when the archive cannot answer.
    func tileBytes(_ tile: Tile) async throws -> Outcome {
        switch try await self.tile(tile, held: nil) {
        case .tile(let data, let fileURL, _, _):
            return .tile(data, fileURL: fileURL)
        case .missing, .unchanged:
            return .missing
        case .zoomMissing:
            return .zoomMissing
        }
    }

    /// The tile, from the disk or the network, the network alone for a tile
    /// `held`.
    func tile(_ tile: Tile, held: Held?) async throws -> Answer {
        let (archive, addresses) = lock.withLock { (archiveClient, addressClient) }
        if let addresses {
            return try await addressedTile(tile, addresses: addresses, held: held)
        }
        guard let archive else {
            return .zoomMissing
        }
        // The archive's ETag first: it says which upload the tiles on disk
        // must be of. The client reads the header once and answers from
        // memory after that. Without an answer (no network) the version
        // remembered stands, and the disk serves what it has. A tile held
        // is not answered for without it.
        var etag: String?
        do {
            etag = try await archive.archiveETag()
        } catch {
            if held != nil { throw error }
        }
        if let etag {
            useVersion(of: etag)
            if let held, held.etag == etag {
                return .unchanged
            }
        }
        let fileURL = cacheFileURL(for: tile)
        // With no ETag to tell the uploads apart, a tile held is read out
        // of the archive again.
        if held == nil || etag != nil, let cached = cachedTile(at: fileURL) {
            return .tile(cached, fileURL: fileURL, etag: etag, isConfirmed: etag != nil)
        }
        switch try await archive.tileBytes(z: tile.z, x: tile.x, y: tile.y) {
        case .tile(let data, _):
            guard data.isEmpty == false else {
                return .missing
            }
            store(data, at: fileURL)
            // The bytes are in memory already: they go to the GPU from
            // here, and the next session loads the file.
            return .tile(data, fileURL: nil, etag: etag, isConfirmed: true)
        case .missing:
            return .missing
        case .outsideZoomRange:
            return .zoomMissing
        }
    }

    /// The tile from its address, or from the disk when the host says the
    /// copy there is its own, or cannot be asked.
    private func addressedTile(_ tile: Tile, addresses: TileURLClient, held: Held?) async throws -> Answer {
        guard kind.zooms.contains(tile.z) else {
            return .zoomMissing
        }
        let fileURL = cacheFileURL(for: tile)
        let etagURL = fileURL.deletingPathExtension().appendingPathExtension(Self.etagPathExtension)
        let confirmed = lock.withLock { confirmedTiles.contains(tile) }
        let cached = held == nil ? cachedTile(at: fileURL) : nil
        let cachedETag = cached == nil ? nil : (try? String(contentsOf: etagURL, encoding: .utf8)).flatMap { $0.isEmpty ? nil : $0 }
        if confirmed, let cached {
            return .tile(cached, fileURL: fileURL, etag: cachedETag, isConfirmed: true)
        }
        let etag = held.map(\.etag) ?? cachedETag
        let answer: TileURLClient.ConditionalOutcome
        do {
            answer = try await addresses.tileBytes(tile, ifNoneMatch: etag)
        } catch {
            // No network, or a host in trouble: the copy on disk serves
            // until the host answers.
            guard let cached else { throw error }
            return .tile(cached, fileURL: fileURL, etag: cachedETag, isConfirmed: false)
        }
        lock.withLock { _ = confirmedTiles.insert(tile) }
        switch answer {
        case .notModified:
            // Asked with an ETag only for a tile held or on disk.
            guard let cached else {
                if held != nil { return .unchanged }
                throw PMTilesArchiveClient.Failure.http(statusCode: 304, body: Data(), retryAfter: nil)
            }
            return .tile(cached, fileURL: fileURL, etag: cachedETag, isConfirmed: true)
        case .tile(let data, let etag):
            guard data.isEmpty == false else {
                discardCachedTile(tile)
                return .missing
            }
            store(data, at: fileURL)
            if diskCacheSizeInBytes > 0 {
                if let etag, etag.isEmpty == false {
                    try? Data(etag.utf8).write(to: etagURL, options: .atomic)
                } else {
                    try? fileManager.removeItem(at: etagURL)
                }
            }
            return .tile(data, fileURL: nil, etag: etag.flatMap { $0.isEmpty ? nil : $0 }, isConfirmed: true)
        case .missing:
            discardCachedTile(tile)
            return .missing
        }
    }

    /// The bytes of the tile kept at `fileURL`, nil when none is.
    private func cachedTile(at fileURL: URL) -> Data? {
        guard let cached = try? Data(contentsOf: fileURL, options: .mappedIfSafe), cached.isEmpty == false else {
            return nil
        }
        // The date is what the quota trims by: the least recently read go
        // first.
        try? fileManager.setAttributes([.modificationDate: Date()], ofItemAtPath: fileURL.path)
        return cached
    }

    /// Drops a cached tile whose bytes turned out not to be a tile, so the
    /// next request reads the archive again.
    func discardCachedTile(_ tile: Tile) {
        let fileURL = cacheFileURL(for: tile)
        try? fileManager.removeItem(at: fileURL)
        try? fileManager.removeItem(at: fileURL.deletingPathExtension().appendingPathExtension(Self.etagPathExtension))
        lock.withLock { _ = confirmedTiles.remove(tile) }
    }

    /// Where the tile is kept on disk, under the upload of the archive in
    /// use.
    func cacheFileURL(for tile: Tile) -> URL {
        cacheDirectory.appendingPathComponent("\(tile.z)-\(tile.x)-\(tile.y).\(kind.pathExtension)")
    }

    private var cacheDirectory: URL {
        lock.lock()
        defer { lock.unlock() }
        return archiveDirectory.appendingPathComponent(versionName)
    }

    /// The directory name of an upload: its ETag hashed, since an ETag is
    /// not a file name. `nil` is a host that sends none.
    static func versionName(of etag: String?) -> String {
        guard let etag, etag.isEmpty == false else {
            return unversionedName
        }
        var hasher = StableFNV1aHasher()
        hasher.combine(etag)
        return String(hasher.finalize(), radix: 16)
    }

    /// Moves to the tiles of the upload `etag` names. On a change the
    /// version is remembered on disk for a session without a network, and
    /// the tiles of every other upload are removed: their archive is gone.
    private func useVersion(of etag: String?) {
        let name = Self.versionName(of: etag)
        lock.lock()
        let changed = name != versionName
        versionName = name
        lock.unlock()
        guard changed else { return }
        let directory = archiveDirectory
        Self.maintenanceQueue.async {
            let fileManager = FileManager.default
            try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try? Data(name.utf8).write(to: directory.appendingPathComponent(Self.currentVersionFileName),
                                       options: .atomic)
            for entry in (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []
            where entry != name && entry != Self.currentVersionFileName {
                try? fileManager.removeItem(at: directory.appendingPathComponent(entry))
            }
        }
    }

    private func store(_ data: Data, at fileURL: URL) {
        guard diskCacheSizeInBytes > 0 else { return }
        do {
            try fileManager.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // The cache is an optimisation: a tile that could not be kept
            // is asked from the archive again.
        }
    }

    /// Removes the least recently read tiles until the directory fits the
    /// quota. Run once per source, off the caller's thread: a session adds
    /// to the cache far slower than the quota is sized for.
    /// A tile's ETag goes with it.
    static func trim(directory: URL, toByteCount quota: Int, pathExtension: String) {
        DiskCacheTrim.trim(directory: directory, toByteCount: quota, pathExtension: pathExtension)
        let fileManager = FileManager.default
        for entry in (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? [] {
            let url = directory.appendingPathComponent(entry)
            guard url.pathExtension == etagPathExtension else { continue }
            let tileURL = url.deletingPathExtension().appendingPathExtension(pathExtension)
            if fileManager.fileExists(atPath: tileURL.path) == false {
                try? fileManager.removeItem(at: url)
            }
        }
    }

    /// How long the host asked to be left alone for, nil when `error` is no
    /// such answer.
    static func retryAfter(of error: any Error) -> TimeInterval? {
        guard case PMTilesArchiveClient.Failure.http(_, _, let retryAfter) = error else {
            return nil
        }
        return retryAfter
    }
}
