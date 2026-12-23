// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization
@testable import Maer

/// A keychain and a register of a witness's own; `keys(items:)` lets
/// two devices read the same items, as the iCloud keychain does.
nonisolated final class MemoryHeaderKeys: Sendable {
    struct State {
        var items: [String: String] = [:]
        var bases: [String] = []
        var readable = true
        /// False: the keychain takes no write.
        var takes = true
    }
    let state: Mutex<State>
    init(_ state: State = State()) { self.state = Mutex(state) }

    func keys(items from: MemoryHeaderKeys? = nil) -> ServerHeaders.Keys {
        let source = from ?? self
        return ServerHeaders.Keys(
            list: { source.state.withLock { $0.readable ? $0.items : nil } },
            write: { account, value in
                source.state.withLock { state in
                    guard state.takes else { return false }
                    state.items[account] = value
                    return true
                }
            },
            bases: { [self] in state.withLock { $0.bases } },
            setBases: { [self] bases in state.withLock { $0.bases = bases } }
        )
    }
}

/// One header of a server and how often a recorded head carries it.
@MainActor
enum GateHeader {
    nonisolated static let name = "X-Maer-Gate"
    nonisolated static let value = "gate-\(UUID().uuidString.prefix(8))"
    nonisolated static let needle = "\(name.lowercased()): \(value.lowercased())"

    static func carried(_ head: String) -> Int { head.components(separatedBy: "\r\n\(needle)").count - 1 }

    /// Waits until the condition holds, at most `seconds`; the witness
    /// checks the condition itself afterwards.
    static func until(_ condition: () -> Bool, seconds: Double = 10) async {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition(), Date() < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    /// The headers of a server at a port of 127.0.0.1, in the witness's keys.
    static func headers(port: Int) -> MemoryHeaderKeys {
        let keys = MemoryHeaderKeys()
        ServerHeaders.$witness.withValue(keys.keys()) {
            _ = ServerHeaders.set([.init(name: Self.name, value: Self.value)],
                                  for: URL(string: "http://127.0.0.1:\(port)")!)
        }
        return keys
    }
}
#endif
