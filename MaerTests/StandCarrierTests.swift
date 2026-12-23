// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The pot's transport is a carrier; the merge rule is not. A carrier
/// that only records what it is told proves the runner talks to nothing
/// else: stands come in through `stands`, what moved goes out through
/// `write` (upserts and the entries that left the travel set), a delivery
/// wakes the runner through `onChange`. That the runner's file names no
/// store is held by a fence of `tools/fences`.
@Suite(.ownStores)
struct StandCarrierTests {
    @MainActor
    final class RecordingCarrier: StandCarrier {
        let name = "fake"
        /// A roomy carrier by default; the pruning witness names it.
        var hasRoomLimit = false
        var held: [String: [Double]] = [:]
        var writes: [(upserts: [String: [Double]], removing: Set<String>, by: String)] = []
        var deliver: (@MainActor () -> Void)?

        func stands() -> [String: [Double]] { held }
        func write(upserts: [String: [Double]], removing: Set<String>, by caller: String) {
            writes.append((upserts, removing, caller))
            for id in removing { held[id] = nil }
            for (id, entry) in upserts { held[id] = entry }
        }
        func start(onChange: @escaping @MainActor () -> Void) { deliver = onChange }
        func stop() {}
        func refresh(by caller: String) async {}
    }

    @Test("pruning belongs to the cap, not the pot: the key carrier has one, a roomy carrier does not") @MainActor
    func pruningBelongsToTheCeiling() {
        // The blob holds a megabyte for everything, so a finished episode
        // of an unsubscribed show leaves it. CloudKit has room, and there
        // "unsubscribed here" is not "unsubscribed anywhere": the other
        // device, which still follows the show, wrote the same stands back
        // every round (measured on 33, six of them ping-ponging).
        let keyValue = KeyValueStandCarrier(cloud: InMemoryCloudStore(), spacingSeconds: 0)
        #expect(keyValue.hasRoomLimit, "one key, one megabyte")
        #expect(!RecordingCarrier().hasRoomLimit)
        // The rule itself is unchanged: it still says what may leave a
        // capped pot.
        let finished = [100.0, 1_000, 100]
        #expect(!PodcastCloudSync.travels(id: "rss:gone:ep", entry: finished, isSubscribedShow: { _ in false }))
        #expect(PodcastCloudSync.travels(id: "rss:kept:ep", entry: finished, isSubscribedShow: { _ in true }))
    }

    @Test("the runner reads and writes only through the carrier: a newer foreign stand arrives, a newer own stand goes out, a tombstone is a write") @MainActor
    func runnerTalksOnlyToTheCarrier() {
        #expect(AppStorageKeys.syncAcrossDevicesEnabled, "the precondition: the runner is silent without the switch")
        let carrier = RecordingCarrier()
        let sync = PodcastCloudSync(carrier: carrier, defaults: AppStorageKeys.store)
        let id = "rss:standcarrier:\(UUID().uuidString)"
        defer { ListeningStore.clearBackup(id) }

        // The carrier holds a stand this device has none for. The play
        // start asks receive-only: it writes nothing, above all no zero
        // (the single-id rule reads "no local stand" as a deliberate
        // unplayed mark, which only a pushing caller may send).
        let future = Date().timeIntervalSince1970 * 1000 + 60_000
        carrier.held[id] = [600, future, 3_600]
        sync.reconcile(changedId: id, pushing: false)
        #expect(carrier.writes.isEmpty, "a receive-only pass never writes a tombstone")
        // The full scan adopts the foreign stand, still without a write.
        sync.reconcile(pushing: false, caller: "witness")
        #expect(ListeningStore.backup(id)?[0] == 600)
        #expect(carrier.writes.isEmpty)

        // The device moves on: the newer local stand goes out through the carrier.
        ListeningStore.store(id, entry: [700, future + 1_000, 3_600])
        sync.reconcile(changedId: id, pushing: true)
        #expect(carrier.writes.count == 1)
        #expect(carrier.writes.last?.upserts[id]?[0] == 700)
        #expect(carrier.writes.last?.removing.isEmpty == true)
        #expect(carrier.held[id]?[0] == 700)

        // Marked unplayed here (no local stand any more): a zero travels
        // as a write, never as a removal.
        ListeningStore.clearBackup(id)
        carrier.held[id] = [700, future + 1_000, 3_600]
        sync.reconcile(changedId: id, pushing: true)
        #expect(carrier.writes.last?.upserts[id]?[0] == 0)
    }

    @Test("a send of a stand taken under the account before writes nothing: no zero over the new account's stand") @MainActor
    func aSendOfTheAccountBeforeWritesNothing() {
        let carrier = RecordingCarrier()
        let sync = PodcastCloudSync(carrier: carrier, defaults: AppStorageKeys.store)
        let id = "rss:standcarrier:\(UUID().uuidString)"
        defer { ListeningStore.clearBackup(id) }
        // The new account's pot holds the episode, this stock not (yet).
        carrier.held[id] = [900, Date().timeIntervalSince1970 * 1000, 3_600]
        let now = ListeningStore.ownerEpoch()
        sync.sendState(changedId: id, deliberate: true, epoch: now &+ 1)
        #expect(carrier.writes.isEmpty, "the send of the account before wrote over the new account's stand")
        sync.sendState(changedId: id, deliberate: true, epoch: now)
        #expect(carrier.writes.count == 1, "the precondition: a send of this epoch writes, here the explicit zero")
    }

    /// The player sends through the app's runner, whose stock is the app's
    /// own; the player loads in the settings of the case. So the two epochs
    /// are set against each other: the same number sends, another one, a
    /// playback of the account before, does not. The runner says a send in
    /// `lastSendAtMs`. Neither stock nor pot holds the episode, so the send
    /// that goes writes nothing.
    @Test("the player hands its epoch to the send of the pot: a playback of another account sends nothing") @MainActor
    func thePlayerHandsItsEpoch() async throws {
        func raiseTheEpoch() { ListeningStore.replaceForNewOwner(with: nil, where: { _ in false }) }
        func player() async -> PlayerViewModel {
            let id = "rss:playerepoch:\(UUID().uuidString)"
            let track = ABSAudioTrack(index: 0, startOffset: 0, duration: 600, contentUrl: "t.mp3", metadata: nil)
            let detail = LibraryItemDetail(id: id, media: LibraryItemMedia(metadata: nil, duration: 600, chapters: nil, tracks: [track]),
                                           userMediaProgress: nil)
            let player = PlayerViewModel(provider: FailedLoadTests.DeadAddressProvider(), stats: OwnStats.make())
            await player.load(item: detail)
            return player
        }
        let appsEpoch = ListeningStore.ownerEpoch(in: .standard)
        while ListeningStore.ownerEpoch() < appsEpoch { raiseTheEpoch() }
        let ofThisAccount = await player()
        raiseTheEpoch()
        let ofAnother = await player()
        // From here no wait: another case's player cannot send in between.
        let runner = PodcastCloudSync.shared
        try #require(ofThisAccount.item != nil && ofAnother.item != nil, "the precondition: both players hold an episode")
        try #require(ofThisAccount.standEpoch == ListeningStore.ownerEpoch(in: .standard)
                     && ofAnother.standEpoch != ofThisAccount.standEpoch, "the precondition: one epoch is the runner's, one is not")
        let before = runner.lastSendAtMs
        ofAnother.sendStateToPot(deliberate: true)
        #expect(runner.lastSendAtMs == before, "a playback of another account sent")
        ofThisAccount.sendStateToPot(deliberate: true)
        #expect(runner.lastSendAtMs > before, "the player of this account did not send")
    }

    @Test("the send gate sits in the runner: within the carrier's cadence the tick does not send, an occasion always does") @MainActor
    func theSendGateIsTheRunners() {
        let carrier = RecordingCarrier()
        let sync = PodcastCloudSync(carrier: carrier, defaults: AppStorageKeys.store)
        let id = "rss:sendgate:\(UUID().uuidString)"
        defer { ListeningStore.clearBackup(id) }
        let future = Date().timeIntervalSince1970 * 1000 + 60_000
        ListeningStore.store(id, entry: [100, future, 3_600])
        // The first tick sends (nothing was ever sent), the next within the
        // carrier's minute does not, a deliberate occasion always does.
        sync.sendState(changedId: id, deliberate: false, nowMs: 1_000_000)
        #expect(carrier.writes.count == 1)
        ListeningStore.store(id, entry: [200, future + 1_000, 3_600])
        sync.sendState(changedId: id, deliberate: false, nowMs: 1_030_000)
        #expect(carrier.writes.count == 1, "within the cadence the tick does not send")
        sync.sendState(changedId: id, deliberate: true, nowMs: 1_031_000)
        #expect(carrier.writes.count == 2, "an occasion always sends")
        #expect(sync.lastSendAtMs == 1_031_000)
        ListeningStore.store(id, entry: [300, future + 2_000, 3_600])
        sync.sendState(changedId: id, deliberate: false, nowMs: 1_091_000)
        #expect(carrier.writes.count == 3, "the cadence is due again")
    }

    @Test("the key carrier: one blob, insert and remove, only entries with a moment") @MainActor
    func keyValueCarrierHoldsOneBlob() {
        #expect(KeyValueStandCarrier.blobKey == "podcastProgress", "every build before reads this key")
        let store = InMemoryCloudStore()
        let carrier = KeyValueStandCarrier(cloud: store, spacingSeconds: 0)
        #expect(carrier.name == "kvs")
        #expect(carrier.stands().isEmpty)
        carrier.write(upserts: ["a": [1, 2], "b": [3, 4, 5]], removing: [], by: "test")
        #expect(carrier.stands()["a"] == [1, 2])
        #expect(carrier.stands()["b"] == [3, 4, 5])
        // A half entry in the blob is not a stand.
        store.set(["a": [1, 2], "b": [3, 4, 5], "c": [9]], forKey: KeyValueStandCarrier.blobKey)
        #expect(carrier.stands().keys.sorted() == ["a", "b"])
        // Removing and inserting in one write: the blob is written once.
        carrier.write(upserts: ["d": [7, 8]], removing: ["a"], by: "test")
        let blob = store.dictionary(forKey: KeyValueStandCarrier.blobKey)
        #expect(blob?["a"] == nil)
        #expect((blob?["d"] as? [Double]) == [7, 8])
        // Nothing to write is no write; the half entry stays no stand.
        carrier.write(upserts: [:], removing: [], by: "test")
        #expect(carrier.stands().keys.sorted() == ["b", "d"])
    }

    @Test("the trailing write: within the span the second waits and carries the stand of the first along") @MainActor
    func trailingWriteKeepsTheQueuedState() async {
        let store = InMemoryCloudStore()
        let spacing = 0.5
        let carrier = KeyValueStandCarrier(cloud: store, spacingSeconds: spacing)
        carrier.write(upserts: ["a": [1, 2]], removing: [], by: "first")
        let first = Date()
        #expect(carrier.stands()["a"] == [1, 2], "the first write goes at once")
        carrier.write(upserts: ["b": [3, 4]], removing: [], by: "second")
        carrier.write(upserts: ["c": [5, 6]], removing: ["a"], by: "third")
        // Said by the moment of the landing, not by a look in between, so a
        // slow machine changes nothing.
        await eventually("the trailing write landed") { carrier.stands()["c"] != nil }
        #expect(Date().timeIntervalSince(first) >= spacing * 0.9, "the trailing write did not wait for the spacing")
        #expect(carrier.stands().keys.sorted() == ["b", "c"], "one trailing write carries both, and the removal")
    }

    @Test("the trailing write: a stopped carrier writes nothing more") @MainActor
    func aStoppedCarrierDropsTheTrailingWrite() async throws {
        let store = InMemoryCloudStore()
        let carrier = KeyValueStandCarrier(cloud: store, spacingSeconds: 0.1)
        carrier.write(upserts: ["a": [1, 2]], removing: [], by: "first")
        carrier.write(upserts: ["b": [3, 4]], removing: [], by: "second")
        try #require(carrier.stands().keys.sorted() == ["a"], "the precondition: the second write waits")
        carrier.stop()
        // The same wait of a second carrier that runs on says when it is over.
        let running = KeyValueStandCarrier(cloud: InMemoryCloudStore(), spacingSeconds: 0.1)
        running.write(upserts: ["a": [1, 2]], removing: [], by: "first")
        running.write(upserts: ["b": [3, 4]], removing: [], by: "second")
        await eventually("the wait of the same length is over") { running.stands()["b"] != nil }
        #expect(carrier.stands().keys.sorted() == ["a"], "a stopped carrier wrote")
    }

    @Test("a direct write after the spacing takes the place of the trailing one that has not run yet") @MainActor
    func aDirectWriteReplacesTheTrailingOne() async throws {
        let store = InMemoryCloudStore()
        let spacing = 0.05
        let carrier = KeyValueStandCarrier(cloud: store, spacingSeconds: spacing)
        carrier.write(upserts: ["a": [1, 2]], removing: [], by: "first")
        carrier.write(upserts: ["b": [3, 4]], removing: [], by: "second")
        try #require(carrier.stands().keys.sorted() == ["a"], "the precondition: the second write waits")
        // The main thread is busy past the spacing, so the trailing write
        // is due and cannot run.
        let due = Date().addingTimeInterval(spacing * 1.5)
        while Date() < due {}
        carrier.write(upserts: ["c": [5, 6]], removing: [], by: "third")
        #expect(carrier.stands().keys.sorted() == ["a", "b", "c"], "the direct write carries what waited")
        // The wait of a second carrier begins later, so the first one is over with it.
        let running = KeyValueStandCarrier(cloud: InMemoryCloudStore(), spacingSeconds: spacing)
        running.write(upserts: ["a": [1, 2]], removing: [], by: "first")
        running.write(upserts: ["b": [3, 4]], removing: [], by: "second")
        await eventually("a wait begun later is over") { running.stands()["b"] != nil }
        #expect(carrier.stands().keys.sorted() == ["a", "b", "c"], "the trailing write set the older pot over the newer one")
    }

    @Test("a newer stand that leaves the pot is taken in, and the older one here does not take its place")
    func aLeavingStandIsComparedFirst() {
        let finished = [ProgressMark.playedSentinel, 9_000.0]
        let cloud = ["rss:gone:ep": finished, "rss:gone:unheard": finished, "rss:kept:ep": [5, 500]]
        let local = ["rss:gone:ep": [120.0, 1_000.0]]
        let round = PodcastCloudSync.exchange(local: local, cloud: cloud, isSubscribedShow: { $0 == "kept" })
        #expect(round.toCloud.isEmpty, "the older stand went up in place of the finished one")
        #expect(round.toLocal["rss:gone:ep"] == finished, "the finished stand never arrived here")
        #expect(round.toLocal["rss:gone:unheard"] == nil, "a title nobody heard here came in on its way out")
        #expect(round.toLocal["rss:kept:ep"] == [5, 500])
        #expect(round.removed == ["rss:gone:ep", "rss:gone:unheard"])
        // Newer here and still travelling: it goes up and is not removed.
        let newer = PodcastCloudSync.exchange(local: ["rss:gone:ep": [120, 10_000, 3_600]], cloud: cloud, isSubscribedShow: { $0 == "kept" })
        #expect(newer.toCloud["rss:gone:ep"] == [120, 10_000, 3_600])
        #expect(!newer.removed.contains("rss:gone:ep"), "one write puts it up and takes it out")
        #expect(PodcastCloudSync.exchange(local: local, cloud: cloud, isSubscribedShow: nil).removed.isEmpty, "a roomy pot loses nothing")
    }
}
#endif
