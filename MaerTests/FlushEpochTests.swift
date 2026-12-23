// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// After a sync round's waits, the player notes what it pushed and clears
/// the crash backup. Without the epoch `record` carries, an account change
/// during the round let the account before write its push into the new
/// account's stock and delete the new account's backup of the same title.
struct FlushEpochTests {
    private func suite() -> (UserDefaults, String) {
        let name = "flush-epoch-\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    @Test("a flush and a cleared backup with the epoch from before an account change touch nothing of the new account")
    func theAccountBeforeWritesNothing() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let before = ListeningStore.ownerEpoch(in: defaults)
        ListeningStore.replaceForNewOwner(with: nil, where: { $0.hasPrefix("rss:") }, in: defaults)
        let now = ListeningStore.ownerEpoch(in: defaults)
        #expect(now != before, "the precondition: the switch moved the epoch")
        ListeningStore.store("rss:x", entry: [100, 1_700_000_000_000, 3_600], epoch: now, in: defaults)
        ListeningStore.noteFlushed("rss:x", position: 500, atMs: 1_700_000_100_000, epoch: before, in: defaults)
        ListeningStore.clearBackup("rss:x", epoch: before, in: defaults)
        #expect(ListeningStore.flushed("rss:x", in: defaults) == nil, "the account before noted its push in the new stock")
        #expect(ListeningStore.backup("rss:x", in: defaults) == [100, 1_700_000_000_000, 3_600],
                "the account before deleted the new account's backup")
    }

    @Test("with the epoch of now both write as before")
    func theAccountNowWrites() {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let now = ListeningStore.ownerEpoch(in: defaults)
        ListeningStore.store("rss:y", entry: [100, 1_700_000_000_000, 3_600], epoch: now, in: defaults)
        ListeningStore.noteFlushed("rss:y", position: 500, atMs: 1_700_000_100_000, epoch: now, in: defaults)
        ListeningStore.clearBackup("rss:y", epoch: now, in: defaults)
        #expect(ListeningStore.flushed("rss:y", in: defaults) == [500, 1_700_000_100_000])
        #expect(ListeningStore.backup("rss:y", in: defaults) == nil)
    }

    @Test("a round whose write was on its way while the account changed leaves the new account's stands alone", .heldTrack,
          .needsAudio, .ownStores, .ownWidgetFiles) @MainActor
    func theRoundNamesTheEpoch() async throws {
        let id = "flush-round-\(UUID().uuidString)"
        // Held: a tick of a real file writes its own place over the one set here.
        let server = CutOffServer(file: try HeldTrack.address(), position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { model.stop() }
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        await model.reconcileWithServer()
        model.isPlaying = true
        model.currentTime = 20
        server.holdsNextWrite = true
        let round = Task { await model.syncProgress(.pause) }
        await server.untilHolding()
        // The account changes while the write is on its way; the new one
        // holds a stand of its own of the same title.
        ListeningStore.replaceForNewOwner(with: nil, where: { _ in true })
        ListeningStore.store(id, entry: [44, 1_700_000_000_000, 60], epoch: ListeningStore.ownerEpoch())
        server.release()
        await round.value
        #expect(server.position == 20, "the precondition: the round wrote")
        #expect(ListeningStore.flushed(id) == nil, "the round noted its push in the new account's stock")
        #expect(ListeningStore.backup(id) == [44, 1_700_000_000_000, 60], "the round deleted the new account's stand")
    }
}
#endif
