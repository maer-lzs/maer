// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization
@testable import Maer

/// The one keychain of the tests, in memory. It can do what the real one
/// does to the app: be locked, so nothing is known about an item, and refuse
/// a write. Two devices of one account share an instance.
nonisolated final class MemoryKeychain: Sendable {
    private struct State {
        var items: [String: String]
        var isLocked = false
        var refusesWrites = false
        var undecodable: Set<String> = []
    }

    private let state: Mutex<State>

    init(_ items: [String: String] = [:]) { state = Mutex(State(items: items)) }

    var items: [String: String] { state.withLock { $0.items } }

    /// Locked as before the first unlock: a read answers unreadable, never
    /// missing, and a write fails.
    func lock(_ isLocked: Bool = true) { state.withLock { $0.isLocked = isLocked } }
    func refuseWrites(_ refuses: Bool = true) { state.withLock { $0.refusesWrites = refuses } }
    /// An item that is there and whose bytes are no text.
    func spoil(_ key: String) { state.withLock { _ = $0.undecodable.insert(key) } }

    func read(_ key: String) -> KeychainRead {
        state.withLock { state in
            if state.isLocked { return .unreadable }
            if state.undecodable.contains(key) { return .undecodable }
            return state.items[key].map { .value(Secret($0)) } ?? .missing
        }
    }

    func save(_ value: String, _ key: String) -> Bool {
        state.withLock { state in
            guard !state.isLocked, !state.refusesWrites else { return false }
            state.items[key] = value
            state.undecodable.remove(key)
            return true
        }
    }

    func delete(_ key: String) {
        state.withLock { state in
            if !state.isLocked {
                state.items[key] = nil
                state.undecodable.remove(key)
            }
        }
    }

    /// Every item whose key has this beginning; nil while locked.
    func list(_ prefix: String = "") -> [String: String]? {
        state.withLock { $0.isLocked ? nil : $0.items.filter { $0.key.hasPrefix(prefix) } }
    }
}
#endif
