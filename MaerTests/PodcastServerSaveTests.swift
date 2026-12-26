// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The re-key after a server save: the stand of the feed episode moves onto
/// the server episode, and the server gets only the stand that won. A newer
/// stand of the server-side twin is neither painted over locally nor on the
/// server.
@MainActor
struct PodcastServerSaveTests {
    @Test("two server episodes of one title: the stand goes to the one the download made, not the first of the title")
    func theStandFindsTheEpisodeTheDownloadMade() {
        func episode(_ guid: String, _ pubDate: Double) -> PodcastEpisode {
            PodcastEpisode(guid: guid, title: "Trailer", audioURL: "https://abs.example/\(guid).mp3", pubDate: pubDate, duration: 60)
        }
        let old = episode("abspod:s:old", 1_000), new = episode("abspod:s:new", 2_000)
        #expect(ABSPodcastProvider.serverEpisodeId(in: [old, new], title: "Trailer", publishedAt: 2_000, before: [old.guid])
                == new.guid, "the episode that stood on the server before took the stand")
        #expect(ABSPodcastProvider.serverEpisodeId(in: [old, new], title: "Trailer", publishedAt: 2_000, before: [])
                == new.guid, "both new: the publication date decides")
        #expect(ABSPodcastProvider.serverEpisodeId(in: [old], title: "Trailer", publishedAt: 2_000, before: [old.guid]) == nil,
                "only the old one: the new one is not there yet, the poll asks again")
    }

    private func suite() -> UserDefaults {
        UserDefaults(suiteName: "server-save-\(UUID().uuidString)")!
    }

    @Test("if the server episode holds a newer state, it stays local and no older one goes to the server")
    func aNewerTwinIsNotPaintedOver() {
        let d = suite()
        ListeningStore.record("rss:save:e1", position: 30, duration: 1800, atMs: 1_000, in: d)
        ListeningStore.record("abspod:save:e1", position: 900, duration: 1800, atMs: 9_000, in: d)
        let pushed = PodcastServerSave.moveStand(from: "rss:save:e1", to: "abspod:save:e1", in: d)
        let kept = ListeningStore.position("abspod:save:e1", in: d)
        #expect(kept == 900, "the newer stand of the twin was painted over locally: \(String(describing: kept))")
        #expect(pushed == nil, "the older stand goes to the server over the newer one: \(String(describing: pushed))")
        #expect(ListeningStore.backup("rss:save:e1", in: d) == nil, "the feed episode keeps a stand")
    }

    @Test("if the state of the feed episode is newer or the target empty, it goes over and to the server")
    func theWinningStandGoesToTheServer() {
        let d = suite()
        ListeningStore.record("rss:save:e2", position: 300, duration: 1800, atMs: 9_000, in: d)
        ListeningStore.record("abspod:save:e2", position: 100, duration: 1800, atMs: 1_000, in: d)
        let newer = PodcastServerSave.moveStand(from: "rss:save:e2", to: "abspod:save:e2", in: d)
        #expect(newer?.first == 300, "the newer arriving stand did not go to the server: \(String(describing: newer))")
        #expect(ListeningStore.position("abspod:save:e2", in: d) == 300)

        ListeningStore.record("rss:save:e3", position: 42, duration: 1800, atMs: 2_000, in: d)
        let alone = PodcastServerSave.moveStand(from: "rss:save:e3", to: "abspod:save:e3", in: d)
        #expect(alone?.first == 42, "onto an empty target nothing went to the server: \(String(describing: alone))")
        #expect(PodcastServerSave.moveStand(from: "rss:save:none", to: "abspod:save:none", in: d) == nil,
                "a feed episode without a stand pushed something")
    }

    // MARK: Another account signs in while the feed's title plays on

    /// A feed episode with a stand of a minute, and the writes of a save of
    /// its own.
    private final class Handed {
        let save = PodcastServerSave.witness()
        let queue = SyncQueue(storage: RewindStartTests.Waiting(), defaults: AppStorageKeys.store)
        let feed = "rss:left:\(UUID().uuidString)", server = "abspod:left:\(UUID().uuidString)"
        var pushed: [Double] = []
        init() {
            AbsSignIn.hold()
            save.syncQueue = queue
            save.push = { [weak self] _, position, _, _ in self?.pushed.append(position) }
            hear(60, at: 1_000)
        }
        func hear(_ position: Double, at ms: Double) {
            ListeningStore.record(feed, position: position, duration: 1_800, atMs: ms)
        }
        func handOver(account: AccountStamp? = nil) async {
            await save.migrateProgress(from: feed, to: server, duration: 1_800, account: account)
        }
        func follow() { save.standWritten(itemId: feed, duration: 1_800) }
    }

    @Test("what is heard after another account signed in goes to no server episode of the one before, and stays on the device", .ownStores)
    func aStandAfterTheSwitchStays() async {
        let handed = Handed()
        await handed.handOver()
        handed.hear(90, at: 2_000)
        handed.follow()
        await handed.save.following?.value // may be nil: the expectation below then fails
        #expect(handed.pushed == [60, 90], "the precondition: the handover and a later stand went out")

        AbsSignIn.replace()
        handed.hear(120, at: 3_000)
        handed.follow()
        await handed.save.following?.value // may be nil: the expectation below then fails
        #expect(handed.pushed == [60, 90], "a stand went out under the next account: \(handed.pushed)")
        #expect(ListeningStore.position(handed.feed) == 120, "what was heard is gone from the device")
    }

    @Test("while nobody knows who signed in nothing goes out; the same person's later stands go on", .ownStores)
    func anUnknownPersonWaits() async {
        let handed = Handed()
        await handed.handOver()
        AbsSignIn.replaceUnnamed()
        handed.hear(90, at: 2_000)
        handed.follow()
        await handed.save.following?.value // may be nil: nothing followed
        #expect(handed.pushed == [60], "a stand went out while nobody knows whose the account is")
        AppStorageKeys.set(nil, for: AppStorageKeys.absUserUnanswered)
        AbsSignIn.hold("anna")
        handed.hear(120, at: 3_000)
        handed.follow()
        await handed.save.following?.value // may be nil: the expectation below then fails
        #expect(handed.pushed == [60, 120], "the open question ended the hand over: \(handed.pushed)")
    }

    @Test("a stand that waits for the one before is not sent once another account signed in", .ownStores, .timeLimit(.minutes(1)))
    func aWaitingStandStays() async {
        let handed = Handed()
        await handed.handOver()
        let (gate, opener) = AsyncStream<Void>.makeStream()
        handed.save.push = { _, position, _, _ in
            handed.pushed.append(position)
            for await _ in gate {}
        }
        handed.hear(90, at: 2_000)
        handed.follow()
        handed.hear(120, at: 3_000)
        handed.follow()
        await eventually("the first stand is on its way") { handed.pushed == [60, 90] }
        AbsSignIn.replace()
        opener.finish()
        await handed.save.following?.value // may be nil: the expectation below then fails
        #expect(handed.pushed == [60, 90], "the waiting stand went out under the next account: \(handed.pushed)")
        #expect(ListeningStore.position(handed.feed) == 120)
        handed.save.push = nil
    }

    @Test("a stand whose write fails while another account signs in does not wait in the queue under its name", .ownStores)
    func aFailedWriteIsNotQueued() async {
        let handed = Handed()
        handed.save.push = { _, _, _, _ in
            AbsSignIn.replace()
            throw URLError(.networkConnectionLost)
        }
        await handed.handOver()
        let queued = handed.queue.pendingUpdate(itemId: handed.server)
        #expect(queued == nil, "the next account gets the stand from the queue")
        #expect(ListeningStore.position(handed.server) == 60, "the stand is gone from the device")
    }

    @Test("a stand the server did not take waits at the moment it was heard, from the hand over and from a later write", .ownStores)
    func aFailedWriteWaitsAtItsMoment() async {
        let handed = Handed()
        handed.save.push = { _, _, _, _ in throw URLError(.networkConnectionLost) }
        let heard = (Date().timeIntervalSince1970 * 1000).rounded() - 120_000
        handed.hear(90, at: heard)
        await handed.handOver()
        let first = handed.queue.pendingUpdate(itemId: handed.server)
        #expect(first?.queuedAt == heard && first?.currentTime == 90,
                "it waits as heard when it was queued, and goes over what was heard elsewhere in between")
        handed.hear(120, at: heard + 30_000)
        handed.follow()
        await handed.save.following?.value // may be nil: the expectation below then fails
        let second = handed.queue.pendingUpdate(itemId: handed.server)
        #expect(second?.queuedAt == heard + 30_000 && second?.currentTime == 120)
        handed.save.push = nil
    }

    @Test("a stand whose write fails late leaves the later one that waits by then", .ownStores, .timeLimit(.minutes(1)))
    func aLateFailureLeavesTheLaterStand() async {
        let handed = Handed()
        let (gate, opener) = AsyncStream<Void>.makeStream()
        handed.save.push = { _, position, _, _ in
            handed.pushed.append(position)
            if position == 60 { for await _ in gate {} }
            throw URLError(.networkConnectionLost)
        }
        let handing = Task { await handed.handOver() }
        await eventually("the stand of the hand over is on its way") { handed.pushed == [60] }
        handed.hear(90, at: 2_000)
        handed.follow()
        await handed.save.following?.value // may be nil: the expectation below then fails
        #expect(handed.queue.pendingUpdate(itemId: handed.server)?.currentTime == 90, "the precondition: the later stand waits")
        opener.finish()
        await handing.value
        let waiting = handed.queue.pendingUpdate(itemId: handed.server)
        #expect(waiting?.currentTime == 90, "the stand of the hand over took the place of what was heard after it")
        handed.save.push = nil
    }

    @Test("an episode that appears after another account signed in is not handed over", .ownStores)
    func aLateEpisodeIsNotHandedOver() async {
        let handed = Handed()
        let account = AccountStamp.now(of: handed.server)
        AbsSignIn.replace()
        await handed.handOver(account: account)
        #expect(handed.pushed.isEmpty)
        #expect(ListeningStore.position(handed.feed) == 60 && ListeningStore.backup(handed.server) == nil,
                "the stand moved to an episode of the account before")
    }
}
#endif
