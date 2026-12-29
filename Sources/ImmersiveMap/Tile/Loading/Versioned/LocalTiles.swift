// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// A tile the app gives the map itself
/// (`ImmersiveMapModelTilesController.setLocalTiles(models:buildings:)`):
/// its address, and its bytes decompressed, empty for a tile with nothing
/// in it.
public struct ImmersiveMapLocalTile: Equatable, Sendable {
    public var z: Int
    public var x: Int
    public var y: Int
    public var data: Data
    /// A generated street accompanies the source buildings at this address.
    var addsBuildingModels = false

    public init(z: Int, x: Int, y: Int, data: Data) {
        self.z = z
        self.x = x
        self.y = y
        self.data = data
    }
}

/// A layer's tile as the app gave it.
struct LocalTile: Equatable, Sendable {
    /// The tile's bytes, decompressed, empty for a tile with nothing in it.
    let data: Data
    /// What the tile is told apart by from every other given one. No
    /// server's ETag: those are in quotes.
    let tag: String
    var addsBuildingModels = false

    /// Whether a tile held on the GPU was the app's own: a source is not
    /// asked for it by this tag.
    static func isLocalTag(_ tag: String?) -> Bool {
        tag?.hasPrefix("local:") == true
    }
}

/// One layer's tiles as a store's load reads them.
protocol LocalTilesSource: Sendable {
    func tile(_ tile: Tile) -> LocalTile?
}

struct EmptyLocalTilesSource: LocalTilesSource {
    func tile(_ tile: Tile) -> LocalTile? { nil }
}

/// The tiles the app gave the map, one source a layer.
struct LocalTileSources: Sendable {
    var models: any LocalTilesSource = EmptyLocalTilesSource()
    var buildings: any LocalTilesSource = EmptyLocalTilesSource()
}

/// A layer's tiles of whichever controller is attached to the map now: the
/// stores are made with the relay, and the controller comes and goes.
final class LocalTilesRelay: LocalTilesSource, @unchecked Sendable {
    private let lock = NSLock()
    private var target: LocalTiles?

    func tile(_ tile: Tile) -> LocalTile? {
        lock.withLock { target }?.tile(tile)
    }

    /// Reads from `tiles` from here on. Answers the addresses either the
    /// last tiles or these hold a tile at.
    func setTarget(_ tiles: LocalTiles?) -> [Tile] {
        let last = lock.withLock {
            let last = target
            target = tiles
            return last
        }
        guard last !== tiles else { return [] }
        return Array(Set((last?.addresses ?? []) + (tiles?.addresses ?? [])))
    }
}

/// The tiles the app gives the map itself, in place of the ones its
/// sources have at the same addresses: an app that has put a tile together
/// before its server has. One layer's tiles, the map's side of them.
///
/// A tile given is read, checked and drawn as one that came from the
/// source, and is never kept on disk. The tiles belong to the app's
/// controller and outlive the map's renderers and a change of the settings.
///
/// Thread-safe (`@unchecked Sendable`): the loads read it off the main
/// thread, and all mutable state is serialized by `lock`.
final class LocalTiles: LocalTilesSource, @unchecked Sendable {
    private static let lastTag = LocalTileTagCounter()

    private let lock = NSLock()
    private var tiles: [Tile: LocalTile] = [:]

    func tile(_ tile: Tile) -> LocalTile? {
        lock.withLock { tiles[tile] }
    }

    /// The addresses of the tiles given.
    var addresses: [Tile] {
        lock.withLock { Array(tiles.keys) }
    }

    /// Other tiles in place of the last ones. Answers the addresses whose
    /// tile is another now. A tile given again with the same bytes is the
    /// same tile.
    func set(_ given: some Sequence<ImmersiveMapLocalTile>) -> [Tile] {
        lock.lock()
        defer { lock.unlock() }
        var next: [Tile: LocalTile] = [:]
        var changed: [Tile] = []
        for local in given {
            let address = Tile(x: local.x, y: local.y, z: local.z)
            if let last = tiles[address], last.addsBuildingModels == local.addsBuildingModels, last.data == local.data {
                next[address] = last
            } else {
                next[address] = LocalTile(data: local.data, tag: "local:\(Self.lastTag.next())", addsBuildingModels: local.addsBuildingModels)
            }
        }
        for (address, tile) in next where tiles[address] != tile {
            changed.append(address)
        }
        for address in tiles.keys where next[address] == nil {
            changed.append(address)
        }
        tiles = next
        return changed
    }
}

/// A counter of the process, for tags no two given tiles share.
final class LocalTileTagCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func next() -> Int {
        lock.withLock {
            value += 1
            return value
        }
    }
}
