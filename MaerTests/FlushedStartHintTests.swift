// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A start from the flushed witness (what this device pushed last, newer
/// than the server's entry) said „adopted server position“, because the
/// server had an entry at all.
@MainActor
@Suite(.serialized)
struct FlushedStartHintTests {
    @Test("a start from the flushed witness does not say the server's position was adopted")
    func aFlushedStartSaysNoServerAdoption() async throws {
        let id = "flushed-hint-\(UUID().uuidString)"
        defer { ListeningStore.clearBackup(id) }
        let server = HaltStandTests.Server(file: "/dev/null", position: 5)
        ListeningStore.noteFlushed(id, position: 40, atMs: Date().timeIntervalSince1970 * 1000)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { model.stop() }
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        #expect(model.currentTime == 40, "the precondition: the start came from the flushed witness")
        #expect(model.sourceHint != .serverAdopted, "the flushed start said the server's position was adopted")
    }
}
#endif
