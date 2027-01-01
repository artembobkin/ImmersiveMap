// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

//
//  BaseLabelSourceEntry.swift
//  ImmersiveMap
//

import Foundation

struct BaseLabelSourceEntry {
    let ownerKey: VisibleTile
    let metalTile: MetalTile
    /// The source is drawn in its own slot somewhere on screen.
    let inOwnSlot: Bool
    /// How many of the tile's labels the working set takes, from the first
    /// (`LabelZoomHead`).
    var labelCount: Int

    /// `labelCount` nil takes every label of the tile.
    init(ownerKey: VisibleTile, metalTile: MetalTile, inOwnSlot: Bool, labelCount: Int? = nil) {
        self.ownerKey = ownerKey
        self.metalTile = metalTile
        self.inOwnSlot = inOwnSlot
        self.labelCount = labelCount ?? metalTile.tileBuffers.textLabels.labelsCount
    }

    var metalTileIdentity: ObjectIdentifier {
        ObjectIdentifier(metalTile)
    }

    static func build(from placeTiles: [PlaceTile]) -> [BaseLabelSourceEntry] {
        var bestEntryByOwnerKey: [VisibleTile: BaseLabelSourceEntry] = [:]
        bestEntryByOwnerKey.reserveCapacity(placeTiles.count)

        for placeTile in placeTiles {
            let entry = BaseLabelSourceEntry(ownerKey: VisibleTile(tile: placeTile.metalTile.tile,
                                                                   worldWrap: placeTile.placeIn.worldWrap),
                                             metalTile: placeTile.metalTile,
                                             inOwnSlot: placeTile.inOwnSlot)
            if let existingEntry = bestEntryByOwnerKey[entry.ownerKey] {
                if preferredWinner(lhs: entry, rhs: existingEntry) {
                    bestEntryByOwnerKey[entry.ownerKey] = entry
                }
            } else {
                bestEntryByOwnerKey[entry.ownerKey] = entry
            }
        }

        return bestEntryByOwnerKey.values.sorted(by: sortForWinnerPriority(lhs:rhs:))
    }

    static func makeHash(_ sourceEntries: [BaseLabelSourceEntry]) -> Int {
        var hasher = Hasher()
        hasher.combine(sourceEntries.count)
        for entry in sourceEntries {
            let ownerKey = entry.ownerKey
            hasher.combine(priorityRank(for: entry))
            hasher.combine(ownerKey.x)
            hasher.combine(ownerKey.y)
            hasher.combine(ownerKey.z)
            hasher.combine(ownerKey.worldWrap)
            hasher.combine(entry.inOwnSlot)
            hasher.combine(entry.metalTile.tile.x)
            hasher.combine(entry.metalTile.tile.y)
            hasher.combine(entry.metalTile.tile.z)
            hasher.combine(entry.metalTileIdentity)
            hasher.combine(entry.labelCount)
        }
        return hasher.finalize()
    }

    static func sortForWinnerPriority(lhs: BaseLabelSourceEntry, rhs: BaseLabelSourceEntry) -> Bool {
        let lhsPriority = priorityRank(for: lhs)
        let rhsPriority = priorityRank(for: rhs)
        if lhsPriority != rhsPriority {
            return lhsPriority < rhsPriority
        }

        if lhs.ownerKey.z != rhs.ownerKey.z {
            return lhs.ownerKey.z > rhs.ownerKey.z
        }
        if lhs.ownerKey.x != rhs.ownerKey.x {
            return lhs.ownerKey.x < rhs.ownerKey.x
        }
        if lhs.ownerKey.y != rhs.ownerKey.y {
            return lhs.ownerKey.y < rhs.ownerKey.y
        }
        return lhs.ownerKey.worldWrap < rhs.ownerKey.worldWrap
    }

    private static func preferredWinner(lhs: BaseLabelSourceEntry, rhs: BaseLabelSourceEntry) -> Bool {
        if sortForWinnerPriority(lhs: lhs, rhs: rhs) {
            return true
        }
        if sortForWinnerPriority(lhs: rhs, rhs: lhs) {
            return false
        }
        return false
    }

    /// A source drawn in its own slot outranks one standing in for
    /// another target.
    static func priorityRank(for entry: BaseLabelSourceEntry) -> Int {
        entry.inOwnSlot ? 0 : 1
    }
}
