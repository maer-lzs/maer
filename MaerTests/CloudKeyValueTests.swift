// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The one door to the shared cloud store, and the two fences around it:
/// on a DEBUG build on the simulator the door leads to memory, every
/// family takes its store from the door, and every start of the UI harness
/// says so with an argument.
struct CloudKeyValueTests {
    /// Whether this run is one whose store must lie in memory.
    nonisolated static var asksTheMemoryDoor: Bool {
        #if targetEnvironment(simulator)
        return ProcessInfo.processInfo.environment["MAER_LIVE_KVS"] != "1"
        #else
        return false
        #endif
    }

    @Test("On the simulator the door leads to memory, not to the account",
          .enabled(if: CloudKeyValueTests.asksTheMemoryDoor, "only a simulator run without MAER_LIVE_KVS=1 has the store in memory"))
    @MainActor
    func theDoorLeadsToMemoryOnTheSimulator() {
        #expect(!CloudKeyValue.isLive, "a simulator build must never reach a real account")
        #expect(CloudKeyValue.notificationObject == nil)
        #expect(CloudKeyValue.store is InMemoryCloudStore)
    }

    @Test("The store behind the door speaks the protocol like the real one")
    @MainActor
    func theMemoryStoreSpeaksTheProtocol() {
        let store = InMemoryCloudStore()
        store.set(["a": 1], forKey: "pot")
        store.set([1, 2], forKey: "list")
        #expect(store.dictionary(forKey: "pot")?["a"] as? Int == 1)
        #expect(store.array(forKey: "list")?.count == 2)
        #expect(store.dictionaryRepresentation.keys.sorted() == ["list", "pot"])
        #expect(store.synchronize())
        store.removeObject(forKey: "list")
        store.set(nil, forKey: "pot")
        #expect(store.dictionaryRepresentation.isEmpty)
    }

    // MARK: - Fences
}
#endif
