// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import Network

/// Tells the loaders when the network comes back. A load that failed
/// waits out a pause that grows with each failure, which is right while a
/// server is failing and wrong once the device was merely offline: the
/// pause is up to a minute long by then, and the map would stand with its
/// holes for that minute after the network is there again. A loader that
/// observes the return asks for its failed loads at once.
///
/// It only ever hastens a retry and never holds a request back: the system
/// calls a path unsatisfied while a tile server on the same machine or a
/// file still answers, so whether a request is worth making is decided by
/// making it.
///
/// One per process (`shared`), since the network is the device's and not a
/// map's. `@unchecked Sendable` because the lock is the synchronisation the
/// compiler cannot see: the state is private and every path to it goes
/// through `lock`.
final class NetworkAvailability: @unchecked Sendable {
    static let shared = NetworkAvailability(monitorsSystemPath: true)

    /// Keeps an observer registered for as long as it is held.
    final class Observation: Sendable {
        private let cancel: @Sendable () -> Void

        fileprivate init(cancel: @escaping @Sendable () -> Void) {
            self.cancel = cancel
        }

        deinit {
            cancel()
        }
    }

    private let lock = NSLock()
    private var change = NetworkReturn()
    private var handlers: [UInt64: @Sendable () -> Void] = [:]
    private var nextHandlerID: UInt64 = 0
    private let monitor: NWPathMonitor?
    private let monitorQueue = DispatchQueue(label: "ImmersiveMap.NetworkAvailability", qos: .utility)

    /// `monitorsSystemPath` false is the test seam: nothing watches the
    /// system, and the test reports the changes itself (`pathChanged`).
    init(monitorsSystemPath: Bool) {
        guard monitorsSystemPath else {
            monitor = nil
            return
        }
        let monitor = NWPathMonitor()
        self.monitor = monitor
        monitor.pathUpdateHandler = { [weak self] path in
            self?.pathChanged(isSatisfied: path.status == .satisfied)
        }
        monitor.start(queue: monitorQueue)
    }

    deinit {
        monitor?.cancel()
    }

    /// Calls `handler` each time the network comes back after being away,
    /// for as long as the returned observation is held. The call comes on a
    /// queue of this object's own, so the handler does its own hop or
    /// locking.
    func observeReturn(_ handler: @escaping @Sendable () -> Void) -> Observation {
        lock.lock()
        let id = nextHandlerID
        nextHandlerID += 1
        handlers[id] = handler
        lock.unlock()
        return Observation { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.handlers.removeValue(forKey: id)
            self.lock.unlock()
        }
    }

    /// The system's path changed. Internal for the tests, which report the
    /// changes in the monitor's place.
    func pathChanged(isSatisfied: Bool) {
        lock.lock()
        let returned = change.update(isSatisfied: isSatisfied)
        let toCall = returned ? Array(handlers.values) : []
        lock.unlock()
        for handler in toCall {
            handler()
        }
    }
}

/// Whether a change of the network's path is the network coming back: a
/// satisfied path after one that was not. The first path a monitor reports
/// is where things stand and not a return, and a satisfied path after a
/// satisfied one (Wi-Fi handing over to cellular) is none either.
struct NetworkReturn {
    private var wasSatisfied: Bool?

    mutating func update(isSatisfied: Bool) -> Bool {
        defer { wasSatisfied = isSatisfied }
        return wasSatisfied == false && isSatisfied
    }
}
