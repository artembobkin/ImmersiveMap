// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

/// The tiles that wait for a free load slot, in the order they were asked
/// for: each tile once, and no more of them than `capacity`.
///
/// The queue holds the backlog of one request. The loader
/// (`ImmersiveMapNeedsTile`) clears it at every new request and enqueues
/// that request's tiles over again, so a tile that is still wanted comes
/// back with the next request and one that is not is never loaded.
///
/// A request's tiles come most needed first, so a full queue takes no more:
/// what it refuses is needed less than everything that waits.
///
/// Not thread-safe: the loader reaches it on its state queue alone.
final class PendingTileQueue {
    /// A ring: `head` is the tile that has waited longest.
    private var ring: [Tile?]
    private var head = 0
    private var count = 0
    /// The tiles in the ring, to refuse a tile that already waits.
    private var waiting: Set<Tile> = []

    /// A capacity below one is taken as one.
    init(capacity: Int) {
        ring = [Tile?](repeating: nil, count: max(1, capacity))
    }

    var isEmpty: Bool {
        count == 0
    }

    /// Puts `tile` at the end of the queue and says whether it did: a tile
    /// that already waits keeps its place, and a full queue takes no more.
    @discardableResult
    func enqueue(_ tile: Tile) -> Bool {
        guard count < ring.count, waiting.insert(tile).inserted else {
            return false
        }
        ring[(head + count) % ring.count] = tile
        count += 1
        return true
    }

    /// The tile that has waited longest, taken out of the queue.
    func dequeue() -> Tile? {
        guard count > 0, let tile = ring[head] else {
            return nil
        }
        ring[head] = nil
        head = (head + 1) % ring.count
        count -= 1
        waiting.remove(tile)
        return tile
    }

    func clear() {
        ring = [Tile?](repeating: nil, count: ring.count)
        head = 0
        count = 0
        waiting.removeAll(keepingCapacity: true)
    }
}
