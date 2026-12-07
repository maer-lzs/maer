// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Combine
import Network
import OSLog
import os

/// Continuously observes the network status. Unlike `NetworkStatus` (which
/// only takes a one-shot snapshot for the Wi-Fi warning). Used to refresh the
/// library automatically once the connection returns after an offline phase,
/// even when the app stayed in the foreground the whole time (so the scenePhase
/// trigger never fired).
@MainActor
final class NetworkMonitor: ObservableObject {
    static let shared = NetworkMonitor()

    @Published private(set) var isConnected = true

    private let monitor = NWPathMonitor()

    /// The path: its status and the kinds of interface it offers. Nil until
    /// the first path arrived, which is the baseline, not a change.
    private(set) var current: MaerSyncPath?
    private var changeHandlers: [@MainActor (MaerSyncPath) -> Void] = []

    /// Whether a path message numbered `number` may still be taken after the
    /// one numbered `last`: the paths come on a queue, and their tasks to
    /// the main actor may arrive in another order. Pure.
    nonisolated static func takes(_ number: Int, after last: Int) -> Bool {
        number > last
    }

    /// The number of the last path message taken on the main actor.
    private var lastTaken = 0

    private init() {
        // The messages are numbered on the monitor's queue, in the order
        // they come; an older one that reaches the main actor after a newer
        // one is dropped, or it set an old state last.
        let numbering = OSAllocatedUnfairLock(initialState: 0)
        monitor.pathUpdateHandler = { [weak self] path in
            let connected = path.status == .satisfied
            let seen = MaerSyncPath(satisfied: connected,
                                    interfaces: Set(path.availableInterfaces.map { "\($0.type)" }))
            let number = numbering.withLock { count in
                count += 1
                return count
            }
            Task { @MainActor [weak self] in
                guard let self, Self.takes(number, after: self.lastTaken) else { return }
                self.lastTaken = number
                self.isConnected = connected
                self.took(seen)
            }
        }
        // queue because NWPathMonitor starts on a DispatchQueue; the handler hops into a Task at once.
        monitor.start(queue: DispatchQueue.global(qos: .utility))
    }

    private func took(_ path: MaerSyncPath) {
        defer { current = path }
        guard let previous = current, previous != path else { return }
        Logger.library.notice("NETWORK path changed \(previous.line, privacy: .public) -> \(path.line, privacy: .public)")
        for handler in changeHandlers { handler(path) }
    }
}

extension NetworkMonitor: MaerSyncPathSource {
    func onChange(_ handler: @escaping @MainActor (MaerSyncPath) -> Void) {
        changeHandlers.append(handler)
    }
}
