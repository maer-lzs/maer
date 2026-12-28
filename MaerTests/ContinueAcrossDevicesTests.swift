// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Continuing between two devices. A silent, loaded player follows a stand
/// another device wrote later. Every own stand and claim is stamped by a
/// hybrid clock in `atMs`: past everything this device has seen of the
/// title, else its own clock, so a clock that runs ahead on the other
/// device cannot win over a later hand-over, and an hour heard offline
/// still wins by its time.
struct ContinueAcrossDevicesTests {
    // MARK: d: the silent player follows

    @Test("a silent, loaded player follows a stand written later elsewhere; a running, loading, older or equal one does not move")
    func theSilentPlayerFollows() {
        let follow = { (playing: Bool, loaded: Bool, position: Double, atMs: Double) in
            SyncRules.silentFollow(isPlaying: playing, isLoaded: loaded, position: position, atMs: atMs,
                                   ownStandMs: 1_000, currentTime: 100)
        }
        #expect(follow(false, true, 600, 2_000) == 600, "later elsewhere: it follows")
        #expect(follow(false, true, 600, 500) == nil, "older: it stays")
        #expect(follow(true, true, 600, 2_000) == nil, "running: it stays")
        #expect(follow(false, false, 600, 2_000) == nil, "loading: it takes the store at the end of its load")
        #expect(follow(false, true, 101, 2_000) == nil, "the same stand: nothing moves")
    }

    /// A model on a server of its own, loaded and answered, that does not play.
    @MainActor
    private static func silentModel(_ id: String, file: URL) async throws -> (PlayerViewModel, CutOffServer) {
        let server = CutOffServer(file: file.path, position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        await model.reconcileWithServer()
        return (model, server)
    }

    @Test("the silent player jumps to a later stand of its title and takes its stamp, and writes nothing", .needsAudio, .ownStores, .ownWidgetFiles) @MainActor
    func theFollowWritesNothing() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "follow-\(UUID().uuidString)"
        let (model, server) = try await Self.silentModel(id, file: file)
        defer { model.stop() }
        let written = server.writes
        let later = Date().timeIntervalSince1970 * 1000 + 60_000
        ListeningStore.record(id, position: 34, duration: 60, atMs: later)
        model.followStoredStand()
        await eventually("the player followed") { model.currentTime == 34 }
        #expect(model.ownStandMs == later, "the follow does not know whose stand it holds")
        for _ in 0..<20 { await Task.yield() }
        #expect(server.writes == written, "the follow wrote to the server")
        #expect(ListeningStore.mark(id)?.updatedAtMs == later, "the follow stamped the other device's stand anew")
    }

    @Test("a standby whose title stays follows a later stand of it", .needsAudio, .ownStores, .ownWidgetFiles) @MainActor
    func theKeptStandbyFollows() async throws {
        let rig = try ChapterEntryWayTests.Rig(stand: 50)
        defer { rig.end() }
        await Reachability.$assumed.withValue(true) {
            await rig.coordinator.open(item: ChapterEntryWayTests.Rig.title(rig.bookId), autoplay: false, origin: .mirror)
        }
        let model = try #require(rig.coordinator.viewModel, "the precondition: the book stands by")
        AppStorageKeys.set(rig.bookId, for: AppStorageKeys.lastPlayedItemId)
        ListeningStore.record(rig.bookId, position: 300, duration: 500, atMs: Date().timeIntervalSince1970 * 1000 + 60_000)
        // Asked once inside the stores of the case, which name the book.
        rig.coordinator.choiceStamps = { [:] }
        await rig.coordinator.refreshStandbyFromTruth()
        rig.coordinator.choiceStamps = { nil }
        await eventually("the standby followed") { model.currentTime == 300 }
        #expect(rig.coordinator.viewModel === model, "the standby was opened anew instead of following")
    }

    // MARK: e: the hybrid clock

    @Test("the hybrid stamp: past everything seen of the title, else the own clock")
    func theHybridStamp() {
        #expect(SyncRules.hybridStamp(nowMs: 1_000, seenMs: nil) == 1_000, "nothing seen: the clock, as an older app")
        #expect(SyncRules.hybridStamp(nowMs: 1_000, seenMs: 500) == 1_000, "the clock is ahead of what was seen")
        #expect(SyncRules.hybridStamp(nowMs: 1_000, seenMs: 61_000) == 61_001, "a clock that ran ahead elsewhere is passed")
    }

    @Test("two devices: the Mac runs 60 s ahead, after the hand-over the iPhone keeps its stand; an hour heard offline later on the Mac wins")
    func twoDevices() {
        let phoneNow: Double = 10_000_000
        // The Mac, 60 s ahead, releases at its own clock.
        let macRelease = phoneNow + 60_000
        // The iPhone has seen the release and plays on for 10 s.
        let phoneStand = SyncRules.hybridStamp(nowMs: phoneNow + 10_000, seenMs: macRelease)
        #expect(phoneStand > macRelease, "the iPhone's own stand is newer than what it saw")
        #expect(SyncRules.storedStand(position: 300, atMs: macRelease, ownStandMs: phoneStand, currentTime: 400) == .older,
                "the Mac's older release does not move the iPhone back")
        // Later the Mac hears an hour offline, it has seen only up to its own release.
        let macOffline = SyncRules.hybridStamp(nowMs: phoneNow + 3_660_000, seenMs: macRelease)
        #expect(macOffline > phoneStand, "the later hour wins by its time")
    }

    @Test("a release older than the stand held of its title does not become current; a running claim always does")
    func anOldReleaseIsNotTaken() {
        let release = PlaybackClaim(deviceId: "mac", itemId: "x", t: 5_000, released: true, position: 300)
        #expect(!PlaybackClaimRules.takesRelease(release, heldStandMs: 6_000))
        #expect(PlaybackClaimRules.takesRelease(release, heldStandMs: 4_000))
        #expect(PlaybackClaimRules.takesRelease(release, heldStandMs: nil))
        let running = PlaybackClaim(deviceId: "mac", itemId: "x", t: 5_000, position: 300)
        #expect(PlaybackClaimRules.takesRelease(running, heldStandMs: 6_000))
    }

    @Test("the age of a claimed position counts from its arrival here: a clock 20 minutes behind, received a minute ago, still starts there")
    func theAgeCountsFromArrival() {
        let nowMs: Double = 100_000_000
        let claim = PlaybackClaim(deviceId: "mac", itemId: "rss:f:ep", t: nowMs - 20 * 60_000, position: 300)
        #expect(PlaybackClaimRules.takeoverPosition(claim: claim, itemId: "rss:f:ep", ownDeviceId: "phone", nowMs: nowMs,
                                                    receivedMs: nowMs - 60_000) == 300)
        #expect(PlaybackClaimRules.takeoverPosition(claim: claim, itemId: "rss:f:ep", ownDeviceId: "phone", nowMs: nowMs) == nil,
                "without an arrival the claim's own time counts, as before")
    }

    @Test("a claim, its release and a halt's stand are stamped past everything seen of the title", .needsAudio, .ownStores, .ownWidgetFiles) @MainActor
    func noBareClock() async throws {
        AppStorageKeys.set(true, for: AppStorageKeys.podcastICloudSync)
        let carrier = ClaimCarrierTests.RecordingCarrier()
        let clock = 1_000_000_000.0, ahead = clock + 60_000
        let sync = PlaybackClaimSync(carrier: carrier, deviceId: { "phone" }, deviceName: { "iPhone" }, now: { clock })
        carrier.held = [PlaybackClaim(deviceId: "mac", itemId: "rss:f:ep", t: ahead, released: true, position: 300)]
        sync.poll()
        sync.claim(itemId: "rss:f:ep", position: 301)
        #expect(carrier.written.last?.t == ahead + 1, "the claim is stamped with the bare clock")
        sync.release(itemId: "rss:f:ep", position: 302, epoch: nil)
        #expect(carrier.written.last?.released == true)
        #expect(carrier.written.last?.t == ahead + 1, "the release is stamped with the bare clock")

        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "stamp-\(UUID().uuidString)"
        let (model, _) = try await Self.silentModel(id, file: file)
        defer { model.stop() }
        let seen = Date().timeIntervalSince1970 * 1000 + 600_000
        ListeningStore.record(id, position: 20, duration: 60, atMs: seen)
        model.isPlaying = true
        model.currentTime = 30
        model.recordHaltStand()
        #expect(ListeningStore.mark(id)?.position == 30, "the halt of what plays did not write")
        #expect(ListeningStore.mark(id)?.updatedAtMs == seen + 1, "the halt is stamped with the bare clock")
    }

    // MARK: A later halt writes only by comparison

    @Test("the halt rule as a table: a running piece stamps fresh, a paused one keeps its pause, a newer stand stays")
    func theHaltRuleAsATable() {
        #expect(AccountSwitchHold.haltStampMs(isPlaying: true, ownStandMs: 1_000, freshMs: 5_000) == 5_000)
        #expect(AccountSwitchHold.haltStampMs(isPlaying: false, ownStandMs: 1_000, freshMs: 5_000) == 1_000,
                "a paused piece took a fresh stamp for its old position")
        #expect(AccountSwitchHold.haltStampMs(isPlaying: false, ownStandMs: nil, freshMs: 5_000) == 5_000)
        #expect(AccountSwitchHold.haltWrites(storedMs: nil, haltMs: 1_000))
        #expect(AccountSwitchHold.haltWrites(storedMs: 1_000, haltMs: 1_000))
        #expect(!AccountSwitchHold.haltWrites(storedMs: 2_000, haltMs: 1_000), "the halt wrote over a newer stand")
    }

    @Test("two devices: a later halt of device A never overwrites the newer stand of device B")
    func aLaterHaltNeverOverwritesANewerStandOfAnotherDevice() throws {
        let suite = "halt-two-devices-\(UUID().uuidString)"
        let deviceA = try #require(UserDefaults(suiteName: suite))
        defer { deviceA.removePersistentDomain(forName: suite) }
        let id = "rss:haltfeed:episode-1"
        // Device A pauses at 100 s; its round ends in a conflict, the mark stays.
        ListeningStore.record(id, position: 100, duration: 3_600, atMs: 1_000, in: deviceA)
        // Device B listens on to 600 s; its stand reaches A, the newer wins.
        ListeningStore.merge(id, epoch: nil, in: deviceA) { stored in
            (stored?[1] ?? 0) < 2_000 ? [600, 2_000] : stored
        }
        #expect(ListeningStore.position(id, in: deviceA) == 600, "the precondition: B's stand is at A")
        // A changes its account: the halt of the paused piece, by the rule.
        let haltMs = AccountSwitchHold.haltStampMs(isPlaying: false, ownStandMs: 1_000, freshMs: 5_000)
        let storedMs = ListeningStore.positions(in: deviceA)[id]?[1]
        if AccountSwitchHold.haltWrites(storedMs: storedMs, haltMs: haltMs) {
            ListeningStore.record(id, position: 100, duration: 3_600, atMs: haltMs, in: deviceA)
        }
        #expect(ListeningStore.position(id, in: deviceA) == 600, "the old position of A overwrote B's newer stand")
    }

    @Test("the halt of a paused piece keeps the stamp of its pause, and leaves a newer stand of another device", .needsAudio, .ownStores, .ownWidgetFiles) @MainActor
    func recordHaltStandAsksTheRule() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "halt-rule-\(UUID().uuidString)"
        let (model, _) = try await Self.silentModel(id, file: file)
        defer { model.stop() }
        let paused = Date().timeIntervalSince1970 * 1000 - 60_000
        ListeningStore.record(id, position: 8, duration: 60, atMs: paused - 1_000)
        model.ownStandMs = paused
        model.currentTime = 10
        model.recordHaltStand()
        #expect(ListeningStore.mark(id)?.position == 10)
        #expect(ListeningStore.mark(id)?.updatedAtMs == paused, "a paused piece took a fresh stamp for its old position")

        ListeningStore.record(id, position: 40, duration: 60, atMs: paused + 30_000)
        model.recordHaltStand()
        #expect(ListeningStore.mark(id)?.position == 40, "the halt wrote over the newer stand of another device")
    }
}
#endif
