// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Synchronization
@testable import Maer

/// The stands follow the account (a new beginning):
/// the part of the stock that travels with the account rests on the shelf
/// at a switch, the new account sees none of it and gets none of it, a
/// playback that began under the account before writes, sends and claims
/// nothing afterwards, and the way back brings every stand back, in the
/// stock and in its rows. Serialized: the hook of the rows is one global.
@MainActor
@Suite(.serialized, .ownStores)
struct StandOwnerTests {
    /// One pot per account, with every write it got.
    private final class AccountCarrier: StandCarrier {
        var name: String { "accounts" }
        let scope: () -> String?
        var pots: [String: [String: [Double]]] = [:]
        var written: [String: Set<String>] = [:]
        init(scope: @escaping () -> String?) { self.scope = scope }
        func stands() -> [String: [Double]] { pots[scope() ?? "-"] ?? [:] }
        func write(upserts: [String: [Double]], removing: Set<String>, by caller: String) {
            let key = scope() ?? "-"
            pots[key, default: [:]].merge(upserts) { _, new in new }
            for id in removing { pots[key]?[id] = nil }
            written[key, default: []].formUnion(upserts.keys)
        }
        func start(onChange: @escaping @MainActor () -> Void) {}
        func stop() {}
        func refresh(by caller: String) async {}
        var hasRoomLimit: Bool { false }
        var pullSeconds: Double { 60 }
        var sendCadenceSeconds: Double { 60 }
    }

    private final class RecordingClaims: ClaimCarrier {
        var name: String { "claims" }
        var written: [PlaybackClaim] = []
        func write(_ claim: PlaybackClaim) { written.append(claim) }
        func claims() -> [PlaybackClaim] { written }
        func remove(deviceId: String) {}
        func start(onChange: @escaping @MainActor () -> Void) {}
        func stop() {}
        var heartbeatSeconds: Double { 0 }
    }

    private struct Rig {
        let suite: String
        let defaults: UserDefaults
        let folder: URL
        var shelf: RestingShelf { RestingShelf(directory: folder) }
        func cleanup() {
            UserDefaults().removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private func rig() -> Rig {
        let suite = "stand-owner-\(UUID().uuidString)"
        return Rig(suite: suite, defaults: UserDefaults(suiteName: suite)!,
                   folder: FileManager.default.temporaryDirectory.appendingPathComponent("stand-owner-\(UUID().uuidString)"))
    }

    /// The runner rounds only with the sync switch on, set in the settings
    /// of the case.
    private func withSyncOn(_ body: () async throws -> Void) async rethrows {
        AppStorageKeys.set(true, for: AppStorageKeys.podcastICloudSync)
        try await body()
    }

    @Test("A listens offline, switch to B, B gets nothing, the piece that plays on writes nothing, back to A the stand is with A, also in the rows")
    func theStandsRestUnderTheirAccount() async throws {
        let rig = rig()
        defer { rig.cleanup() }
        let defaults = rig.defaults
        let rows = try await StandStore(connection: try SQLiteConnection(path: ":memory:"))
        let mirror = StandMirror(store: rows)
        defer { ListeningStore.listen(to: defaults, nil) }
        mirror.start(defaults: defaults)
        try await withSyncOn {
            var scope: String? = "account-a"
            let carrier = AccountCarrier(scope: { scope })
            carrier.pots["account-b"] = ["rss:b-1": [120, 1_700_000_000_000, 1800]]
            let runner = PodcastCloudSync(carrier: carrier, defaults: defaults, identity: { scope }, shelf: rig.shelf)
            let claims = PlaybackClaimSync(carrier: RecordingClaims(), deviceId: { "this-device" },
                                           ownerEpoch: { ListeningStore.ownerEpoch(in: defaults) })
            runner.reconcile(pushing: false)

            // A listens offline: nothing reaches A's pot yet. A book of the
            // audiobook server stands beside it and belongs to that server.
            let t = 1_700_000_100_000.0
            let epochOfA = ListeningStore.ownerEpoch(in: defaults)
            ListeningStore.record("rss:a-1", position: 600, duration: 3600, atMs: t, epoch: epochOfA, in: defaults)
            ListeningStore.record("abs-book", position: 50, duration: 9000, atMs: t, in: defaults)
            let standOfA = try #require(ListeningStore.backup("rss:a-1", in: defaults))

            scope = "account-b"
            runner.reconcile()
            #expect(ListeningStore.backup("rss:a-1", in: defaults) == nil, "B sees A's stand")
            #expect(ListeningStore.backup("rss:b-1", in: defaults) != nil, "B's stand did not come in")
            #expect(ListeningStore.backup("abs-book", in: defaults) != nil, "the audiobook server's stand left")

            // The playback that began under A runs on: it writes, sends and
            // claims nothing under B, so the pot has nothing of it to send.
            ListeningStore.record("rss:a-1", position: 700, duration: 3600, atMs: t + 60_000, epoch: epochOfA, in: defaults)
            runner.sendState(changedId: "rss:a-1", deliberate: true, nowMs: t + 60_000)
            runner.reconcile(changedId: "rss:a-1")
            claims.claimIfDue(itemId: "rss:a-1", position: 700, duration: 3600, epoch: epochOfA, forced: true)
            claims.release(itemId: "rss:a-1", position: 700, duration: 3600, epoch: epochOfA)
            #expect(ListeningStore.backup("rss:a-1", in: defaults) == nil, "the playback of A wrote into B's stock")
            #expect(!(carrier.written["account-b"] ?? []).contains("rss:a-1"), "A's stand went to B")
            #expect(carrier.pots["account-b"]?["rss:a-1"] == nil)
            #expect((claims.current?.itemId ?? "") != "rss:a-1", "A's playback claimed at B")

            // A playback under B writes into B's stock.
            ListeningStore.record("rss:b-2", position: 30, duration: 600, atMs: t + 70_000,
                                  epoch: ListeningStore.ownerEpoch(in: defaults), in: defaults)
            runner.reconcile()
            #expect(carrier.pots["account-b"]?["rss:b-2"] != nil)

            scope = "account-a"
            runner.reconcile()
            #expect(ListeningStore.backup("rss:a-1", in: defaults) == standOfA, "A's stand did not come back as it was")
            #expect(ListeningStore.backup("rss:b-1", in: defaults) == nil && ListeningStore.backup("rss:b-2", in: defaults) == nil,
                    "B's stands stayed with A")
            #expect(carrier.pots["account-a"]?["rss:a-1"] == standOfA, "the stand heard offline did not reach A")
            #expect(carrier.pots["account-a"]?["rss:b-2"] == nil, "B's stand went to A")

            // Row for row.
            await mirror.awaitPendingWrites()
            #expect(try await rows.stand(for: "rss:a-1")?.entry == standOfA)
            #expect(try await rows.stand(for: "rss:b-1") == nil)
            #expect(try await rows.stand(for: "rss:b-2") == nil)
            #expect(try await rows.stand(for: "abs-book") != nil)
            withExtendedLifetime(runner) {}
        }
    }

    @Test("an open replacement of an earlier run and a third account: B's rest carries no stand of A, A's stay with A")
    func aThirdAccountAfterAnOpenReplacement() async throws {
        let rig = rig()
        defer { rig.cleanup() }
        let defaults = rig.defaults
        let t = 1_700_000_000_000.0
        // The replacement of a run before never landed: A's stand is live.
        defaults.set([600.0, t, 3600], forKey: AppStorageKeys.localPosition("rss:a-1"))
        let restOfA = ListeningStore.Resting(backups: ["rss:a-1": [600.0, t, 3600]])
        let restOfB = ListeningStore.Resting(backups: ["rss:b-1": [120.0, t, 1800]])
        let shelf = rig.shelf
        try shelf.lay(restOfA, of: "stands", owner: "account-a")
        try shelf.lay(restOfB, of: "stands", owner: "account-b")
        try shelf.setHolding(.init(owner: "account-b", replacing: true, from: "account-a", replacement: "open"), of: "stands")
        try await withSyncOn {
            let carrier = AccountCarrier(scope: { "account-c" })
            let runner = PodcastCloudSync(carrier: carrier, defaults: defaults, identity: { "account-c" }, shelf: shelf,
                                          standsMarked: { _ in false })
            #expect(ListeningStore.backup("rss:a-1", in: defaults) != nil, "the precondition: A's stand is live")
            runner.reconcile(pushing: false)
            let restedB = try shelf.rest(ListeningStore.Resting.self, of: "stands", owner: "account-b")
            let restedA = try shelf.rest(ListeningStore.Resting.self, of: "stands", owner: "account-a")
            #expect(restedB == restOfB, "A's stand was laid as B's")
            #expect(restedA == restOfA)
            #expect(ListeningStore.backup("rss:a-1", in: defaults) == nil, "C sees a stand of another account")
            withExtendedLifetime(runner) {}
        }
    }

    @Test("the replacement of the stands lands in one transaction with its mark; a restart before it does not replace again what B listened to afterwards")
    func theReplacementLandsWithItsMark() async throws {
        let rig = rig()
        defer { rig.cleanup() }
        let defaults = rig.defaults
        let connection = try SQLiteConnection(path: ":memory:")
        let rows = try await StandStore(connection: connection)
        let mirror = StandMirror(store: rows)
        defer { ListeningStore.listen(to: defaults, nil) }
        mirror.start(defaults: defaults)
        let shelf = rig.shelf
        try await withSyncOn {
            var scope = "account-a"
            let carrier = AccountCarrier(scope: { scope })
            let runner = PodcastCloudSync(carrier: carrier, defaults: defaults, identity: { scope }, shelf: shelf,
                                          standsMarked: { _ in false })
            runner.reconcile(pushing: false)
            let t = 1_700_000_100_000.0
            ListeningStore.record("rss:a-1", position: 600, duration: 3600, atMs: t,
                                  epoch: ListeningStore.ownerEpoch(in: defaults), in: defaults)
            scope = "account-b"
            runner.reconcile(pushing: false)
            let name = try #require(try shelf.holding(of: "stands")?.replacement)
            await mirror.awaitPendingWrites()
            // The holding settles one main-actor hop after the write landed
            // (`PodcastCloudSync`, the follower's `markLanded`).
            await eventually("the holding settles") {
                // bearable, because an unreadable holding is not the settled one and the expectation below reads it again
                (try? shelf.holding(of: "stands")) == .init(owner: "account-b")
            }
            let mark = try await connection.query("SELECT replacement FROM owner_mark WHERE family = ?", [.text("stands")])
            #expect(mark.first?["replacement"]?.string == name, "the rows of the replacement landed without its mark")
            #expect(try await rows.stand(for: "rss:a-1") == nil, "the rows still hold A's stand")
            #expect(try shelf.holding(of: "stands") == .init(owner: "account-b"), "the holding did not settle with the mark")

            ListeningStore.record("rss:b-1", position: 30, duration: 600, atMs: t + 60_000,
                                  epoch: ListeningStore.ownerEpoch(in: defaults), in: defaults)
            await mirror.awaitPendingWrites()
            try shelf.setHolding(.init(owner: "account-b", replacing: true, from: "account-a", replacement: name), of: "stands")
            let restarted = PodcastCloudSync(carrier: carrier, defaults: defaults, identity: { scope }, shelf: shelf,
                                             standsMarked: { $0 == name })
            restarted.reconcile(pushing: false)
            #expect(ListeningStore.backup("rss:b-1", in: defaults) != nil, "a landed replacement was done again over B's stand")
            #expect(try shelf.holding(of: "stands") == .init(owner: "account-b"))
            withExtendedLifetime(runner) {}
            withExtendedLifetime(restarted) {}
        }
    }

    @Test("a switch with sync off and no holder: A's stands rest under A, B sees none")
    func aSwitchWithSyncOffAndNoHolder() throws {
        let rig = rig()
        defer { rig.cleanup() }
        let defaults = rig.defaults
        defaults.set([600.0, 1_700_000_000_000, 3600], forKey: AppStorageKeys.localPosition("rss:a-1"))
        AppStorageKeys.set(false, for: AppStorageKeys.podcastICloudSync)
        #expect(!AppStorageKeys.syncAcrossDevicesEnabled, "the precondition: sync is off")
        let runner = PodcastCloudSync(carrier: AccountCarrier(scope: { "account-b" }), defaults: defaults,
                                      identity: { "account-b" }, shelf: rig.shelf, standsMarked: { _ in false })
        runner.followOwner(previous: "account-a")
        let restOfA = try rig.shelf.rest(ListeningStore.Resting.self, of: "stands", owner: "account-a")
        #expect(restOfA?.backups["rss:a-1"] != nil, "A's stand does not rest under A")
        #expect(ListeningStore.backup("rss:a-1", in: defaults) == nil, "B sees A's stand")
        withExtendedLifetime(runner) {}
    }

    /// Hands the stock over through the real runner and keeps its carrier:
    /// the app's carrier must never start in a witness.
    private final class HandOverOnly: AccessFollower {
        let runner: PodcastCloudSync
        let note: (String) -> Void
        init(_ runner: PodcastCloudSync, note: @escaping (String) -> Void) { self.runner = runner; self.note = note }
        var followerName: String { "stands" }
        func followOwner(previous: String?) {
            note("handover")
            runner.followOwner(previous: previous)
        }
        func followAccess(signedIn: Bool, identityChanged: Bool, by caller: String) {}
    }

    /// The register holds what plays before any family hands its stock to
    /// the next account: the stand at the hold carries the epoch of A and
    /// lands in A; written after the hand over it would count for nothing,
    /// and A would come back with the stand from before.
    @Test("a change of account holds the running piece before the hand over: its stand at the hold lands with A, none of it with B")
    func aSwitchHoldsWhatPlaysBeforeTheHandOver() async throws {
        let rig = rig()
        defer { rig.cleanup() }
        let defaults = rig.defaults
        try await withSyncOn {
            var scope: String? = "account-a"
            let carrier = AccountCarrier(scope: { scope })
            let runner = PodcastCloudSync(carrier: carrier, defaults: defaults, identity: { scope }, shelf: rig.shelf)
            runner.reconcile(pushing: false)
            let t = 1_700_000_100_000.0
            let epochOfA = ListeningStore.ownerEpoch(in: defaults)
            ListeningStore.record("rss:a-1", position: 600, duration: 3600, atMs: t, epoch: epochOfA, in: defaults)
            var order: [String] = []
            // The piece played under A runs on to 700 when the switch comes;
            // the hold records it with the epoch it was played in.
            let register = AccessRegister(identity: { scope }, defaults: defaults, onSwitch: {
                order.append("hold")
                ListeningStore.record("rss:a-1", position: 700, duration: 3600, atMs: t + 60_000,
                                      epoch: epochOfA, in: defaults)
            })
            let follower = register.enroll(HandOverOnly(runner) { order.append($0) })

            scope = "account-b"
            register.followAll(by: "sign-in")
            #expect(order == ["hold", "handover"], "order at the switch: \(order)")
            #expect(ListeningStore.backup("rss:a-1", in: defaults) == nil, "B sees A's stand")
            #expect(carrier.pots["account-b"]?["rss:a-1"] == nil, "A's stand went to B")

            // A second sign-in of B is no switch and holds nothing.
            register.followAll(by: "sign-in")
            #expect(order == ["hold", "handover", "handover"], "a sign-in without a switch held: \(order)")

            scope = "account-a"
            register.followAll(by: "sign-in")
            let back = ListeningStore.backup("rss:a-1", in: defaults)?.first ?? -1
            #expect(back == 700, "A's stand at the hold did not land in A: \(back)")
            withExtendedLifetime(follower) {}
        }
    }

    /// A player that holds a title at 500 of 600 seconds, on a server that
    /// does not answer.
    private func player() async -> (PlayerViewModel, String) {
        let id = "accounthold-\(UUID().uuidString)"
        let track = ABSAudioTrack(index: 0, startOffset: 0, duration: 600, contentUrl: "t.mp3", metadata: nil)
        let detail = LibraryItemDetail(
            id: id,
            media: LibraryItemMedia(metadata: nil, duration: 600, chapters: nil, tracks: [track]),
            userMediaProgress: MediaProgress(currentTime: 500, duration: 600, progress: nil, isFinished: false, lastUpdate: nil))
        let player = PlayerViewModel(provider: FailedLoadTests.DeadAddressProvider(), stats: OwnStats.make())
        await player.load(item: detail)
        return (player, id)
    }

    /// The stand must lie in the stock when the hold returns: the hand over
    /// to the next account follows at once, without a turn for the round of
    /// the pause. That the app's register calls the hold of the player is a
    /// row of the fence `OnePlaceFenceTests`; what a paused piece whose
    /// record waits does is the case after the next.
    @Test("the hold records a running piece at once, with the epoch it was played in, and pauses it; what stands still is not stamped anew")
    func theAppHoldsThePlayerAtASwitch() async {
        let (running, first) = await player()
        running.isPlaying = true
        running.currentTime = 510
        running.holdForAccountSwitch()
        let stand = ListeningStore.backup(first)?.first ?? -1
        #expect(stand == 510, "the stand was not in the stock when the hold returned: \(stand)")
        #expect(!running.isPlaying, "the piece plays on into the next account")
        #expect(running.pauseRecordPending, "the pause marks no record on its way")

        let (still, second) = await player()
        still.currentTime = 520
        let before = ListeningStore.backup(second)
        still.holdForAccountSwitch()
        #expect(ListeningStore.backup(second) == before, "a piece that stood still was stamped anew")

        // The stock passed to another account while this one played.
        let (ofTheAccountBefore, third) = await player()
        ofTheAccountBefore.isPlaying = true
        ofTheAccountBefore.currentTime = 530
        ListeningStore.replaceForNewOwner(with: nil, where: { $0 == third })
        ofTheAccountBefore.holdForAccountSwitch()
        #expect(ListeningStore.backup(third) == nil, "the hold recorded without the epoch, into another account's stock")
    }

    /// The rule of the hold: a playing piece and a paused one whose record
    /// waits for the server are recorded; a stand recorded long ago is not
    /// stamped anew.
    @Test("at a change of account the stand is recorded if a piece plays or the record of its pause is still pending, otherwise not")
    func theHoldRecordsWhatPlaysOrWaits() {
        #expect(AccountSwitchHold.records(isPlaying: true, pauseRecordPending: false))
        #expect(AccountSwitchHold.records(isPlaying: false, pauseRecordPending: true))
        #expect(AccountSwitchHold.records(isPlaying: true, pauseRecordPending: true))
        #expect(!AccountSwitchHold.records(isPlaying: false, pauseRecordPending: false))
        #expect(AccountSwitchHold.clearsPauseMark(roundBeganPending: true, roundWrote: true))
        #expect(!AccountSwitchHold.clearsPauseMark(roundBeganPending: true, roundWrote: false))
        #expect(!AccountSwitchHold.clearsPauseMark(roundBeganPending: false, roundWrote: true))
    }

    /// A paused piece whose record waits, then a sync round that leaves
    /// before its write (an unanswered start, a conflict): the mark stays,
    /// and the change of account records the stand of the pause. A round
    /// that writes clears it.
    @Test("a round without a write leaves the pause mark, the change of account records the stand; a round with a write clears it")
    func aRoundWithoutAWriteKeepsThePauseMark() async throws {
        func model(progress: Double?) async -> (PlayerViewModel, String) {
            let id = "pausemark-\(UUID().uuidString)"
            let track = ABSAudioTrack(index: 0, startOffset: 0, duration: 600, contentUrl: "t.mp3", metadata: nil)
            let detail = LibraryItemDetail(
                id: id,
                media: LibraryItemMedia(metadata: nil, duration: 600, chapters: nil, tracks: [track]),
                userMediaProgress: progress.map {
                    MediaProgress(currentTime: $0, duration: 600, progress: nil, isFinished: false, lastUpdate: nil)
                })
            let player = PlayerViewModel(provider: FailedLoadTests.DeadAddressProvider(), stats: OwnStats.make())
            await player.load(item: detail)
            return (player, id)
        }

        // No source answered the start: the round leaves before the write.
        let (unanswered, first) = await model(progress: nil)
        #expect(!unanswered.startSourceResolved, "the precondition: an unanswered start")
        unanswered.currentTime = 42
        unanswered.pauseRecordPending = true
        await unanswered.syncProgress(.pause)
        #expect(unanswered.pauseRecordPending, "a round without a write cleared the mark")
        unanswered.holdForAccountSwitch()
        let firstStand = ListeningStore.backup(first)?.first ?? -1
        #expect(firstStand == 42, "the change of account did not record the paused stand: \(firstStand)")

        // A backward jump nobody chose: the round raises the conflict and leaves.
        let (conflicted, second) = await model(progress: 500)
        #expect(conflicted.lastSyncedTime == 500, "the precondition: the server's stand is known")
        conflicted.currentTime = 100
        conflicted.pauseRecordPending = true
        await conflicted.syncProgress(.pause)
        #expect(conflicted.pendingServerConflict != nil, "the precondition: the round met the conflict")
        #expect(conflicted.pauseRecordPending, "a round that met the conflict cleared the mark")
        conflicted.holdForAccountSwitch()
        let secondStand = ListeningStore.backup(second)?.first ?? -1
        #expect(secondStand == 100, "the change of account did not record the paused stand: \(secondStand)")

        // A round that writes takes the stand and clears the mark.
        let (written, _) = await model(progress: 500)
        written.currentTime = 510
        written.pauseRecordPending = true
        await written.syncProgress(.pause)
        #expect(!written.pauseRecordPending, "a round that wrote kept the mark")
    }

    /// The rows of a witness, with the mirror installed on its own defaults.
    private func mirrored(_ defaults: UserDefaults) async throws -> (StandStore, SQLiteConnection, StandMirror) {
        let connection = try SQLiteConnection(path: ":memory:")
        let rows = try await StandStore(connection: connection)
        let mirror = StandMirror(store: rows)
        mirror.start(defaults: defaults)
        return (rows, connection, mirror)
    }

    private func unhook(_ defaults: UserDefaults) {
        ListeningStore.listen(to: defaults, nil)
    }

    @Test("writes of non-travelling ids that land during an open replacement are not lost: the deletion of an audiobook stand and a music stand are correct in the table afterwards")
    func writesOfIdsThatDoNotTravelSurviveAReplacement() async throws {
        let rig = rig()
        defer { rig.cleanup() }
        let defaults = rig.defaults
        let (rows, connection, mirror) = try await mirrored(defaults)
        defer { unhook(defaults) }
        try await withSyncOn {
            var scope = "account-a"
            let runner = PodcastCloudSync(carrier: AccountCarrier(scope: { scope }), defaults: defaults,
                                          identity: { scope }, shelf: rig.shelf, standsMarked: { _ in false })
            runner.reconcile(pushing: false)
            let t = 1_700_000_100_000.0
            ListeningStore.record("abs-book", position: 50, duration: 9000, atMs: t, in: defaults)
            await mirror.awaitPendingWrites()
            let bookBefore = try await rows.stand(for: "abs-book")
            #expect(bookBefore != nil, "the precondition: the book's stand is in the table")
            let schema = try await connection.query("SELECT sql FROM sqlite_master WHERE name = 'stand_flushed'")
            let createFlushed = try #require(schema.first?["sql"]?.string)

            /// A switch whose own whole write throws, so the replacement
            /// stays open until `write` runs with the rows whole again:
            /// the chain runs at once, a queued write would race the switch.
            @MainActor func switchAndLand(to next: String, by write: () -> Void) async throws {
                _ = try await connection.execute("DROP TABLE stand_flushed")
                scope = next
                runner.reconcile(pushing: false)
                await mirror.awaitPendingWrites()
                let open = try rig.shelf.holding(of: "stands")
                #expect(open?.replacing == true, "the precondition: the replacement is open")
                _ = try await connection.execute(createFlushed)
                write()
                await mirror.awaitPendingWrites()
                let landed = try rig.shelf.holding(of: "stands")
                #expect(landed == .init(owner: next), "the precondition: this write landed the replacement")
            }

            try await switchAndLand(to: "account-b") { ListeningStore.clearBackup("abs-book", in: defaults) }
            let bookAfter = try await rows.stand(for: "abs-book")
            #expect(bookAfter == nil, "the cleared book stand came back")

            try await switchAndLand(to: "account-c") {
                ListeningStore.record("sub:song:1", position: 30, duration: 200, atMs: t + 1_000, in: defaults)
            }
            let song = try await rows.stand(for: "sub:song:1")
            #expect(song != nil, "the music stand was dropped")
            withExtendedLifetime(runner) {}
        }
    }

    @Test("if the whole write cannot land, stock not loaded or a throw, every other write still runs, and the replacement is tried again")
    func aHeldWholeWriteDropsNoOtherWrite() async throws {
        let rig = rig()
        defer { rig.cleanup() }
        let defaults = rig.defaults
        let (rows, connection, mirror) = try await mirrored(defaults)
        defer { unhook(defaults) }
        try await withSyncOn {
            var scope = "account-a"
            let runner = PodcastCloudSync(carrier: AccountCarrier(scope: { scope }), defaults: defaults,
                                          identity: { scope }, shelf: rig.shelf, standsMarked: { _ in false })
            runner.reconcile(pushing: false)
            let t = 1_700_000_100_000.0
            await mirror.awaitPendingWrites()
            // The whole write throws: the table it writes into is gone
            // before the switch opens the replacement, whenever it runs.
            let schema = try await connection.query("SELECT sql FROM sqlite_master WHERE name = 'stand_flushed'")
            let createFlushed = try #require(schema.first?["sql"]?.string)
            _ = try await connection.execute("DROP TABLE stand_flushed")
            scope = "account-b"
            runner.reconcile(pushing: false)
            ListeningStore.record("sub:song:1", position: 30, duration: 200, atMs: t, in: defaults)
            await mirror.awaitPendingWrites()
            let afterThrow = try await rows.stand(for: "sub:song:1")
            #expect(afterThrow != nil, "a write was dropped after the whole write threw")
            let heldAfterThrow = try rig.shelf.holding(of: "stands")
            #expect(heldAfterThrow?.replacing == true, "the replacement settled without its rows")

            // The stock not loaded: a write that reaches the rows without
            // asking the stock, so nothing loads it before the whole write.
            _ = try await connection.execute(createFlushed)
            let backups = ListeningStore.positions(in: defaults)
            ListeningStore.installTable(for: defaults) { ListeningStore.Stock(backups: backups, flushed: [:]) }
            mirror.note(itemId: "sub:song:2", entry: [40, t + 1_000, 200], in: ObjectIdentifier(defaults))
            await mirror.awaitPendingWrites()
            let afterUnloaded = try await rows.stand(for: "sub:song:2")
            #expect(afterUnloaded != nil, "a write was dropped while the stock was not loaded")
            let heldAfterUnloaded = try rig.shelf.holding(of: "stands")
            #expect(heldAfterUnloaded?.replacing == true, "the replacement settled without its rows")

            // The next write with the stock loaded lands the replacement.
            ListeningStore.record("sub:song:3", position: 50, duration: 200, atMs: t + 2_000, in: defaults)
            await mirror.awaitPendingWrites()
            let afterLanding = try await rows.stand(for: "sub:song:3")
            #expect(afterLanding != nil, "the write after the landing was dropped")
            let settled = try rig.shelf.holding(of: "stands")
            #expect(settled == .init(owner: "account-b"), "the replacement was not tried again")
            withExtendedLifetime(runner) {}
        }
    }

    /// Holds a mirror's chain while closed, until the witness opens it.
    private final class Latch: Sendable {
        private let state = Mutex<(open: Bool, waiting: [CheckedContinuation<Void, Never>])>((true, []))
        func close() { state.withLock { $0.open = false } }
        func wait() async {
            await withCheckedContinuation { (waiter: CheckedContinuation<Void, Never>) in
                let goes = state.withLock { state -> Bool in
                    if state.open { return true }
                    state.waiting.append(waiter)
                    return false
                }
                if goes { waiter.resume() }
            }
        }
        func open() {
            let waiting = state.withLock { state in
                state.open = true
                defer { state.waiting = [] }
                return state.waiting
            }
            waiting.forEach { $0.resume() }
        }
    }

    @Test("several writes of travelling ids of the account before it are in the chain at the switch: none writes its old stand into the rows of the new account, a write after the read runs")
    func queuedWritesOfTheAccountBeforeStayOutOfTheRows() async throws {
        let rig = rig()
        defer { rig.cleanup() }
        let defaults = rig.defaults
        let latch = Latch()
        let rows = try await StandStore(connection: try SQLiteConnection(path: ":memory:"))
        let mirror = StandMirror(store: rows, gate: { await latch.wait() })
        defer { unhook(defaults) }
        mirror.start(defaults: defaults)
        try await withSyncOn {
            var scope = "account-a"
            let carrier = AccountCarrier(scope: { scope })
            carrier.pots["account-b"] = ["rss:b-1": [120, 1_700_000_000_000, 1800]]
            let runner = PodcastCloudSync(carrier: carrier, defaults: defaults, identity: { scope },
                                          shelf: rig.shelf, standsMarked: { _ in false })
            runner.reconcile(pushing: false)
            // The start's own write lands first: run behind the switch, it
            // would bring the rows to the stock of the start.
            await mirror.awaitPendingWrites()
            latch.close()
            let t = 1_700_000_100_000.0
            let epochOfA = ListeningStore.ownerEpoch(in: defaults)
            // The chain is held: two writes of A wait in it, the switch after them.
            ListeningStore.record("rss:a-1", position: 600, duration: 3600, atMs: t, epoch: epochOfA, in: defaults)
            ListeningStore.record("rss:a-2", position: 900, duration: 3600, atMs: t, epoch: epochOfA, in: defaults)
            scope = "account-b"
            runner.reconcile(pushing: false)
            #expect(ListeningStore.backup("rss:a-2", in: defaults) == nil, "the precondition: B's stock holds nothing of A")
            let waited = try await rows.stand(for: "rss:a-1")
            #expect(waited == nil, "the precondition: the writes of A waited in the chain")
            latch.open()
            await mirror.awaitPendingWrites()
            let landed = try rig.shelf.holding(of: "stands")
            #expect(landed == .init(owner: "account-b"), "the precondition: the replacement landed")
            let first = try await rows.stand(for: "rss:a-1")
            let second = try await rows.stand(for: "rss:a-2")
            let ofB = try await rows.stand(for: "rss:b-1")
            #expect(first == nil, "the write that landed the whole wrote A's stand into B's rows")
            #expect(second == nil, "a queued write of A wrote its stand into B's rows")
            #expect(ofB != nil, "B's stand is not in the rows")

            // A write handed over after the whole read the stock runs.
            ListeningStore.record("rss:b-2", position: 30, duration: 600, atMs: t + 70_000,
                                  epoch: ListeningStore.ownerEpoch(in: defaults), in: defaults)
            await mirror.awaitPendingWrites()
            let after = try await rows.stand(for: "rss:b-2")
            #expect(after != nil, "a write after the whole was dropped")
            withExtendedLifetime(runner) {}
        }
    }

    /// A switch from A to B whose replacement never reaches the rows, then
    /// the end of the process: its mark is refused, so the whole write
    /// throws, while every other write lands. The next start finds the
    /// stands of both accounts in the rows and the replacement open, under
    /// `nextScope`. `leftInRows`: rows of A whose removal did not land.
    /// Answers the rows once the hand-over of that start landed.
    private func startAfterTheHeldWindow(_ rig: Rig, ofA: [String: [Double]], restOfB: ListeningStore.Resting = .init(),
                                         leftInRows: [String: [Double]] = [:], nextScope: String = "account-b",
                                         underB write: (_ nowMs: Double) -> Void) async throws -> StandStore {
        let defaults = rig.defaults
        let shelf = rig.shelf
        let (rows, connection, mirror) = try await mirrored(defaults)
        AppStorageKeys.set(true, for: AppStorageKeys.podcastICloudSync)
        try shelf.lay(restOfB, of: "stands", owner: "account-b")
        var scope = "account-a"
        let runner = PodcastCloudSync(carrier: AccountCarrier(scope: { scope }), defaults: defaults,
                                      identity: { scope }, shelf: shelf, standsMarked: { _ in false })
        runner.reconcile(pushing: false)
        for (id, entry) in ofA { ListeningStore.store(id, entry: entry, epoch: nil, in: defaults) }
        await mirror.awaitPendingWrites()
        _ = try await connection.execute(
            "CREATE TABLE owner_mark (family TEXT PRIMARY KEY, replacement TEXT NOT NULL CHECK (replacement = ''))")
        scope = "account-b"
        runner.reconcile(pushing: false)
        write(Date().timeIntervalSince1970 * 1000)
        await mirror.awaitPendingWrites()
        for (id, entry) in leftInRows { try await rows.upsert(try #require(Stand(itemId: id, entry: entry))) }
        let open = try shelf.holding(of: "stands")
        #expect(open?.owner == "account-b" && open?.replacing == true, "the precondition: the replacement is open")
        for id in ofA.keys { #expect(try await rows.stand(for: id) != nil, "the precondition: \(id) is still in the rows") }

        // The process ends here. The rows are the stock of the next start;
        // the open replacement of the mirror is gone.
        _ = try await connection.execute("DROP TABLE owner_mark")
        let table = ListeningStore.Stock(backups: try await rows.all().mapValues(\.entry),
                                         flushed: try await rows.allFlushed())
        ListeningStore.markMoved(for: ObjectIdentifier(defaults))
        ListeningStore.installTable(for: defaults) { table }
        let started = StandMirror(store: rows)
        started.start(defaults: defaults)
        let restarted = PodcastCloudSync(carrier: AccountCarrier(scope: { nextScope }), defaults: defaults,
                                         identity: { nextScope }, shelf: shelf, standsMarked: { _ in false })
        restarted.reconcile(pushing: false)
        await started.awaitPendingWrites()
        await eventually("the hand-over of the start lands") {
            // bearable, because an unreadable holding is not the settled one
            (try? shelf.holding(of: "stands")) == .init(owner: nextScope)
        }
        withExtendedLifetime(runner) {}
        withExtendedLifetime(restarted) {}
        return rows
    }

    private static let hourMs = 3_600_000.0

    @Test("a restart in the held window: what the new account heard in it stays, in the stock and in the rows, and no stand of the account before it")
    func aRestartInTheHeldWindow() async throws {
        let rig = rig()
        defer { rig.cleanup() }
        let defaults = rig.defaults
        defer { unhook(defaults) }
        let before = Date().timeIntervalSince1970 * 1000 - Self.hourMs
        let rows = try await startAfterTheHeldWindow(rig, ofA: ["rss:a-1": [600, before, 3600]]) { now in
            ListeningStore.record("rss:b-1", position: 30, duration: 600, atMs: now, in: defaults)
            ListeningStore.noteFlushed("rss:b-1", position: 30, atMs: now, epoch: nil, in: defaults)
        }
        #expect(ListeningStore.backup("rss:b-1", in: defaults)?.first == 30, "what B heard in the window is gone")
        #expect(ListeningStore.flushed("rss:b-1", in: defaults)?.first == 30, "what B sent in the window is gone")
        #expect(ListeningStore.backup("rss:a-1", in: defaults) == nil, "A's stand stands under B after the restart")
        let ofB = try await rows.stand(for: "rss:b-1")
        let ofA = try await rows.stand(for: "rss:a-1")
        #expect(ofB?.position == 30, "what B heard in the window is not in the rows")
        #expect(ofA == nil, "A's stand stays in B's rows after the restart")
        let restOfA = try rig.shelf.rest(ListeningStore.Resting.self, of: "stands", owner: "account-a")
        #expect(restOfA?.backups == ["rss:a-1": [600, before, 3600]], "A's rest changed")
    }

    @Test("a restart in the held window: a title both heard has B's stand, B's rest is back, and A's stands stay out, one dated ahead and one whose removal did not land too")
    func theWindowTakesOnlyWhatTheNewAccountWrote() async throws {
        let rig = rig()
        defer { rig.cleanup() }
        let defaults = rig.defaults
        defer { unhook(defaults) }
        let now = Date().timeIntervalSince1970 * 1000
        let rest = ListeningStore.Resting(backups: ["rss:both": [100, now - 3 * Self.hourMs, 3600],
                                                    "rss:own": [50, now - 3 * Self.hourMs, 600]])
        // Another device of A has a clock that runs ahead.
        let rows = try await startAfterTheHeldWindow(
            rig, ofA: ["rss:both": [600, now - Self.hourMs, 3600], "rss:a-ahead": [900, now + Self.hourMs, 3600]],
            restOfB: rest, leftInRows: ["rss:a-removed": [10, now - 2 * Self.hourMs, 60]]) { now in
            ListeningStore.record("rss:both", position: 140, duration: 3600, atMs: now, in: defaults)
        }
        #expect(ListeningStore.backup("rss:both", in: defaults)?.first == 140, "B's newer stand of the title is gone")
        #expect(ListeningStore.backup("rss:own", in: defaults) == rest.backups["rss:own"], "B's rest did not come back")
        #expect(ListeningStore.backup("rss:a-ahead", in: defaults) == nil, "a stand of A dated ahead went to B")
        #expect(ListeningStore.backup("rss:a-removed", in: defaults) == nil, "a stand A had removed went to B")
        let inTheRows = Set(try await rows.all().keys)
        #expect(inTheRows == ["rss:both", "rss:own"], "\(inTheRows)")
    }

    @Test("a restart in the held window under a third account: what B heard in the window rests with B, the third sees nothing of A or B")
    func theWindowRestsWithItsAccount() async throws {
        let rig = rig()
        defer { rig.cleanup() }
        let defaults = rig.defaults
        defer { unhook(defaults) }
        let before = Date().timeIntervalSince1970 * 1000 - Self.hourMs
        let rows = try await startAfterTheHeldWindow(rig, ofA: ["rss:a-1": [600, before, 3600]], nextScope: "account-c") { now in
            ListeningStore.record("rss:b-1", position: 30, duration: 600, atMs: now, in: defaults)
        }
        let restOfB = try rig.shelf.rest(ListeningStore.Resting.self, of: "stands", owner: "account-b")
        #expect(restOfB?.backups["rss:b-1"]?.first == 30, "what B heard in the window does not rest with B")
        #expect(restOfB?.backups["rss:a-1"] == nil, "A's stand rests with B")
        #expect(ListeningStore.positions(in: defaults).isEmpty, "the third account sees \(ListeningStore.positions(in: defaults).keys)")
        let inTheRows = try await rows.all()
        #expect(inTheRows.isEmpty, "\(inTheRows.keys)")
    }

    @Test("if the stock is not fully read, nothing rests, nothing is replaced and the round stops")
    func anUnreadStockHoldsTheRound() async throws {
        let rig = rig()
        defer { rig.cleanup() }
        let defaults = rig.defaults
        let t = 1_700_000_000_000.0
        defaults.set([600.0, t, 3600], forKey: AppStorageKeys.localPosition("rss:a-1"))
        defaults.set(true, forKey: ListeningStore.movedKey)
        struct Unreadable: Error {}
        ListeningStore.installTable(for: defaults) { throw Unreadable() }
        try await withSyncOn {
            var scope: String? = "account-a"
            let carrier = AccountCarrier(scope: { scope })
            let runner = PodcastCloudSync(carrier: carrier, defaults: defaults, identity: { scope }, shelf: rig.shelf)
            runner.reconcile(pushing: false)
            #expect(ListeningStore.readFailed(in: defaults))
            scope = "account-b"
            runner.reconcile()
            #expect(ListeningStore.backup("rss:a-1", in: defaults) != nil, "an unread stock was replaced")
            #expect(carrier.pots["account-b"] == nil, "the held round carried A's stand to B")
            let holding = try rig.shelf.holding(of: "stands")
            #expect(holding == .init(owner: "account-a"))
            withExtendedLifetime(runner) {}
        }
    }

    /// The invariant names two removals: the user's deletion, and the
    /// change of account. A third way to remove a stand needs its reason
    /// here first.
    nonisolated static let removalStock: [String: String] = [
        "clearBackup": "the server took the stand over, its witness stays",
        "move": "an id moved, the stand goes with it",
        "forgetUserDeleted": "the user deleted the item",
        "forgetBackups": "the title no longer exists in its library",
        "replaceForNewOwner": "another account owns the device; the travelling part rests on the shelf, read back",
    ]

}
#endif
