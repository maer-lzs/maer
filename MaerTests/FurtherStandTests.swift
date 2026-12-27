// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Another device's further place arrives after the start, for a title whose
/// stand lives in the pot: what plays goes on, the further place stays in the
/// stock and in the pot and is where the next start begins, until it is
/// passed, the person chooses a place, or ten minutes were heard here.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles)
struct FurtherStandTests {
    /// The pot, as the carrier holds it.
    private final class Pot: StandCarrier {
        let name = "further-stand"
        let historyService: SyncHistoryEntry.Service = .maerSync
        let sendCadenceSeconds: Double = 60
        let hasRoomLimit = false
        var held: [String: [Double]] = [:]
        var writes = 0
        func stands() -> [String: [Double]] { held }
        func write(upserts: [String: [Double]], removing: Set<String>, by caller: String) {
            writes += 1
            for id in removing { held[id] = nil }
            for (id, entry) in upserts { held[id] = entry }
        }
        func start(onChange: @escaping @MainActor () -> Void) {}
        func stop() {}
        func refresh(by caller: String) async {}
    }

    private nonisolated static let length: Double = 3_600
    /// Where the play begins, and when that place was left.
    private static let began: Double = 1_200
    private static let beganMinutesAgo: Double = 600

    @MainActor
    private final class Rig {
        let id = "rss:further-\(UUID().uuidString):ep"
        let pot = Pot()
        let sync: PodcastCloudSync
        let detail: LibraryItemDetail
        var model: PlayerViewModel
        var clock: Double = 1_000

        init(identity: @escaping () -> String? = { nil }, shelf: RestingShelf? = nil) async throws {
            AppStorageKeys.set(true, for: AppStorageKeys.podcastICloudSync)
            sync = PodcastCloudSync(carrier: pot, defaults: AppStorageKeys.store, identity: identity, shelf: shelf)
            detail = TrackFileSizeTests.book(id, path: try HeldTrack.address(), size: 1, seconds: FurtherStandTests.length)
            ListeningStore.record(id, position: FurtherStandTests.began, duration: FurtherStandTests.length,
                                  atMs: RestoreAsksFirstTests.ago(FurtherStandTests.beganMinutesAgo))
            model = Self.player()
            await loads()
        }

        private static func player() -> PlayerViewModel {
            PlayerViewModel(provider: TrackFileSizeTests.SizedProvider(original: false), localTracks: { _ in [:] },
                            isOnline: { true }, stats: OwnStats.make())
        }

        private func loads() async {
            model.listeningClock = { [weak self] in self?.clock ?? 0 }
            await model.load(item: detail)
        }

        /// The title is left and opened again.
        func opensAgain() async {
            await ends()
            model = Self.player()
            await loads()
        }

        func ends() async {
            model.stop()
            await model.stopRound?.value // may be nil: a stop of a silent player keeps no round
        }

        /// The app ends and starts again: the memory holds nothing of this
        /// title any more, and the first round of the start asks the pot.
        /// Twenty titles left since push it out of the memory; each began
        /// long before it, so what the device keeps of it stays.
        func appStartsAgain() async {
            await ends()
            for _ in 0..<RunningPlay.leftKept {
                let other = RunningPlay(itemId: "rss:gone:\(UUID().uuidString)", place: 0)
                other.plays(at: 0, beganMs: 1, epoch: ListeningStore.ownerEpoch(), now: 0)
                other.ends()
            }
            sync.reconcile()
        }

        /// What the device keeps of the play for the next start of the app.
        var keptPlay: [Double]? { FurtherStandTests.keptPlays[id] as? [Double] }

        /// Heard on to `place` at normal speed, and kept as each fifth second does.
        func hears(to place: Double) {
            clock += max(0, place - model.currentTime)
            model.currentTime = place
            model.missedPlaceSounds(to: place)
            model.saveLocalStand(id)
        }

        /// Another device's stand reaches the pot, and the pot this device.
        func arrives(_ place: Double, minutesAgo: Double, pushing: Bool = true) {
            pot.held[id] = [place, RestoreAsksFirstTests.ago(minutesAgo), FurtherStandTests.length]
            sync.reconcile(pushing: pushing)
        }

        var kept: Double? { ListeningStore.mark(id)?.position }
        var potPlace: Double? { pot.held[id]?.first }
        var finishedHere: Bool { ProgressMark.isPlayed(stored: ListeningStore.backup(id) ?? [], currentDuration: FurtherStandTests.length, tail: 0) }
    }

    /// What the device keeps of the plays, under its key.
    private static var keptPlays: [String: Any] { AppStorageKeys.dictionary("runningPlays") ?? [:] }

    /// Plays from 1200, stands at 1560.
    private func with(identity: @escaping () -> String? = { nil }, shelf: RestingShelf? = nil,
                      _ body: (Rig) async throws -> Void) async throws {
        let rig = try await Rig(identity: identity, shelf: shelf)
        try #require(rig.model.currentTime == Self.began, "the precondition: it stands at \(rig.model.currentTime)")
        rig.model.play(caller: "further stand")
        try #require(rig.model.isPlaying, "the precondition: it plays")
        rig.hears(to: 1_560)
        try #require(rig.kept == 1_560, "the precondition: the own place is kept: \(String(describing: rig.kept))")
        try await body(rig)
        await rig.ends()
        ListeningStore.clearBackup(rig.id)
        ListeningStore.forgetUserDeleted(rig.id)
    }

    @Test("it arrives while the title plays: the title goes on, every write leaves the further place, and the next start begins there",
          .heldTrack)
    func theNextStartBeginsThere() async throws {
        try await with { rig in
            rig.arrives(2_400, minutesAgo: 5)
            #expect(rig.model.currentTime == 1_560 && rig.model.isPlaying, "what plays jumped to \(rig.model.currentTime)")
            rig.hears(to: 1_600)
            await rig.model.syncProgress(.tick)
            #expect(rig.kept == 2_400, "a second heard put \(String(describing: rig.kept)) over it")
            rig.model.pause()
            await rig.model.pauseRound?.value // may be nil: the pause above set it
            rig.sync.reconcile()
            #expect(rig.kept == 2_400 && rig.potPlace == 2_400, "the pause put \(String(describing: rig.kept)) over it, the pot \(String(describing: rig.potPlace))")
            await rig.opensAgain()
            rig.sync.reconcile()
            #expect(rig.potPlace == 2_400, "the stop put \(String(describing: rig.potPlace)) over it")
            #expect(rig.model.currentTime == 2_400, "the next start begins at \(rig.model.currentTime)")
        }
    }

    @Test("passed, the own place counts again, in the stock and in the pot", .heldTrack)
    func passedTheOwnPlaceCounts() async throws {
        try await with { rig in
            rig.arrives(1_700, minutesAgo: 5)
            rig.hears(to: 1_695)
            #expect(rig.kept == 1_700)
            rig.hears(to: 1_710)
            rig.sync.reconcile()
            #expect(rig.kept == 1_710 && rig.potPlace == 1_710)
        }
    }

    @Test("ten minutes heard since play was pressed: the own place counts, also when the further one arrives only then", .heldTrack,
          arguments: [true, false])
    func tenMinutesHeard(arrivesBefore: Bool) async throws {
        try await with { rig in
            if arrivesBefore { rig.arrives(2_400, minutesAgo: 5) }
            rig.hears(to: 1_790)
            #expect(rig.kept == (arrivesBefore ? 2_400 : 1_790), "ten minutes are not full yet")
            rig.hears(to: 1_810)
            if !arrivesBefore { rig.arrives(2_400, minutesAgo: 5) }
            rig.sync.reconcile()
            #expect(rig.kept == 1_810 && rig.potPlace == 1_810, "\(String(describing: rig.kept)), the pot \(String(describing: rig.potPlace))")
        }
    }

    @Test("a pause and play on stay at the place here; a stand written later than that one is followed by the silent player", .heldTrack)
    func aPauseAndPlayOn() async throws {
        try await with { rig in
            rig.arrives(2_400, minutesAgo: 5)
            rig.model.pause()
            await rig.model.pauseRound?.value // may be nil: the pause above set it
            rig.model.followStoredStand()
            #expect(rig.model.storedStandTarget() == nil, "the pause goes to the place that is held")
            #expect(rig.model.currentTime == 1_560)
            rig.model.play(caller: "further stand")
            rig.hears(to: 1_580)
            #expect(rig.kept == 2_400, "play pressed again forgets the further place")
            rig.model.pause()
            await rig.model.pauseRound?.value // may be nil: the pause above set it
            rig.arrives(2_700, minutesAgo: -1)
            #expect(rig.model.storedStandTarget() == 2_700, "the later stand of the other device is not followed")
        }
    }

    @Test("the person chooses a place, before or after it arrives: that place counts at once, everywhere", .heldTrack, arguments: [true, false])
    func thePersonChooses(arrivesBefore: Bool) async throws {
        try await with { rig in
            if arrivesBefore { rig.arrives(2_400, minutesAgo: 5) }
            await rig.model.seek(to: 1_300, userInitiated: true)
            if !arrivesBefore { rig.arrives(2_400, minutesAgo: 5) }
            rig.model.saveLocalStand(rig.id)
            rig.sync.reconcile()
            #expect(rig.kept == 1_300 && rig.potPlace == 1_300, "\(String(describing: rig.kept)), the pot \(String(describing: rig.potPlace))")
        }
    }

    @Test("a chapter or a bookmark tapped in the pause plays from there, and that place counts", .heldTrack)
    func aPlaceTappedInThePause() async throws {
        try await with { rig in
            rig.arrives(2_400, minutesAgo: 5)
            rig.model.pause()
            await rig.model.pauseRound?.value // may be nil: the pause above set it
            await rig.model.play(from: 1_300)
            await eventually("it plays") { rig.model.isPlaying }
            #expect(rig.model.currentTime == 1_300, "it plays from \(rig.model.currentTime)")
            rig.hears(to: 1_310)
            rig.sync.reconcile()
            #expect(rig.kept == 1_310 && rig.potPlace == 1_310, "\(String(describing: rig.kept))")
        }
    }

    @Test("a call comes in and ends: the title goes on where it was, not at the held place", .heldTrack)
    func aCall() async throws {
        try await with { rig in
            rig.arrives(2_400, minutesAgo: 5)
            rig.model.handleInterruption(began: true, shouldResume: false)
            #expect(!rig.model.isPlaying, "the precondition: the call holds it")
            rig.model.handleInterruption(began: false, shouldResume: true)
            await eventually("it plays on") { rig.model.isPlaying }
            #expect(rig.model.currentTime <= 1_560, "after the call it plays at \(rig.model.currentTime)")
            rig.hears(to: 1_570)
            #expect(rig.kept == 2_400, "the call forgets the further place")
        }
    }

    @Test("the other device's clock runs an hour ahead: after passing its place two own ones in a row both reach the pot", .heldTrack)
    func theOtherClockRunsAhead() async throws {
        try await with { rig in
            rig.arrives(1_600, minutesAgo: -60)
            rig.hears(to: 1_610)
            rig.sync.reconcile()
            #expect(rig.potPlace == 1_610)
            rig.hears(to: 1_620)
            rig.sync.reconcile()
            #expect(rig.potPlace == 1_620, "the second own place stays behind: \(String(describing: rig.potPlace))")
        }
    }

    @Test("a few seconds back or on with the key choose no place; past the further one the own counts", .heldTrack)
    func theKeyChoosesNothing() async throws {
        try await with { rig in
            rig.arrives(1_600, minutesAgo: 5)
            await rig.model.seek(to: 1_530, by: .skip)
            rig.model.saveLocalStand(rig.id)
            #expect(rig.kept == 1_600, "the key back gave the further place away: \(String(describing: rig.kept))")
            await rig.model.seek(to: 1_620, by: .skip)
            rig.model.saveLocalStand(rig.id)
            #expect(rig.kept == 1_620)
        }
    }

    @Test("finished elsewhere stays finished when the title ends here soon after; ten minutes on it is not finished any more", .heldTrack,
          arguments: [true, false])
    func finishedElsewhere(hearsOn: Bool) async throws {
        try await with { rig in
            rig.arrives(Self.length, minutesAgo: 5)
            if hearsOn { rig.hears(to: 1_810) }
            await rig.ends()
            rig.sync.reconcile()
            #expect(rig.finishedHere == !hearsOn, "the stock says \(String(describing: rig.kept))")
            #expect(rig.potPlace == (hearsOn ? 1_810 : Self.length))
        }
    }

    @Test("play pressed in the morning, before the night's place arrives: it is kept", .heldTrack)
    func theMorningAfter() async throws {
        try await with { rig in
            // Fifteen minutes heard yesterday, then a pause.
            rig.hears(to: 2_100)
            rig.model.pause()
            await rig.model.pauseRound?.value // may be nil: the pause above set it
            rig.model.play(caller: "further stand")
            rig.hears(to: 2_110)
            rig.arrives(3_000, minutesAgo: -0.001)
            rig.hears(to: 2_120)
            rig.sync.reconcile()
            #expect(rig.kept == 3_000 && rig.potPlace == 3_000, "\(String(describing: rig.kept))")
        }
    }

    @Test("a further place that comes on top is the one kept; a later one behind it ends the hold, and the running title writes on", .heldTrack)
    func aLaterOneDecides() async throws {
        try await with { rig in
            rig.arrives(2_400, minutesAgo: 5)
            rig.arrives(3_300, minutesAgo: 4)
            rig.hears(to: 1_570)
            #expect(rig.kept == 3_300)
            rig.arrives(600, minutesAgo: 3)
            rig.hears(to: 1_580)
            rig.sync.reconcile()
            #expect(rig.kept == 1_580 && rig.potPlace == 1_580, "\(String(describing: rig.kept))")
        }
    }

    @Test("held, the pot is left alone, and the place keeps its own moment; one device alone holds nothing", .heldTrack)
    func thePotIsLeftAlone() async throws {
        try await with { rig in
            rig.sync.reconcile()
            // The key goes back behind what the pot has from here.
            await rig.model.seek(to: 1_530, by: .skip)
            rig.sync.reconcile()
            rig.model.saveLocalStand(rig.id)
            #expect(rig.kept == 1_530, "the own echo counts as another device's place: \(String(describing: rig.kept))")
            rig.arrives(2_400, minutesAgo: 5)
            let moment = rig.pot.held[rig.id]?[1]
            let writes = rig.pot.writes
            for place in stride(from: 1_540.0, to: 1_600, by: 5) {
                rig.hears(to: place)
                rig.sync.reconcile()
            }
            #expect(rig.pot.writes == writes, "the pot was written \(rig.pot.writes - writes) times")
            #expect(rig.pot.held[rig.id]?[1] == moment && ListeningStore.mark(rig.id)?.updatedAtMs == moment)
        }
    }

    @Test("an episode of Audiobookshelf asks its server and holds nothing of the pot", .heldTrack)
    func anEpisodeOfAServer() async throws {
        let server = RestoreAsksFirstTests.Server(file: try HeldTrack.address(), id: "abspod:further:\(UUID().uuidString)", position: 20, minutesAgo: 60)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { model.stop() }
        await model.load(item: try await server.fetchItemDetail(itemId: server.id))
        model.play(caller: "further stand")
        #expect(model.isPlaying && model.runningPlay == nil)
        #expect(RunningPlay.word(on: [45, RestoreAsksFirstTests.ago(5)], of: server.id, epoch: ListeningStore.ownerEpoch()) == .usual)
    }

    @Test("started over, before or after it arrives: the beginning counts once it is heard, everywhere", .heldTrack, arguments: [true, false])
    func startedOver(arrivesBefore: Bool) async throws {
        try await with { rig in
            if arrivesBefore { rig.arrives(2_400, minutesAgo: 5) }
            await rig.model.startOver()
            if !arrivesBefore { rig.arrives(2_400, minutesAgo: 5) }
            #expect(rig.model.currentTime == 0 && !rig.model.holdsAnothersPlace, "the further place holds against the person")
            rig.model.startOverSounds(to: 2)
            rig.hears(to: 5)
            rig.sync.reconcile()
            #expect(rig.kept == 5 && rig.potPlace == 5, "\(String(describing: rig.kept)), the pot \(String(describing: rig.potPlace))")
        }
    }

    @Test("another title plays in between: the first one begins at the further place", .heldTrack)
    func anotherTitleInBetween() async throws {
        try await with { rig in
            rig.arrives(2_400, minutesAgo: 5)
            rig.hears(to: 1_580)
            let other = try await Rig()
            await rig.ends()
            other.model.play(caller: "further stand")
            other.hears(to: 1_250)
            rig.sync.reconcile()
            #expect(rig.kept == 2_400 && rig.potPlace == 2_400, "left for another title: \(String(describing: rig.kept))")
            #expect(other.kept == 1_250, "the hold of one title holds the other")
            await other.ends()
            await rig.opensAgain()
            #expect(rig.model.currentTime == 2_400, "it begins at \(rig.model.currentTime)")
            ListeningStore.clearBackup(other.id)
        }
    }

    @Test("heard to the end past the held place: finished, in the stock and in the pot", .heldTrack)
    func heardToTheEnd() async throws {
        try await with { rig in
            await rig.model.seek(to: 3_400, by: .skip)
            rig.arrives(3_500, minutesAgo: 5)
            rig.hears(to: 3_450)
            #expect(rig.kept == 3_500 && !rig.finishedHere, "the precondition: the place is held")
            rig.hears(to: Self.length)
            await rig.ends()
            rig.sync.reconcile()
            #expect(rig.finishedHere && rig.potPlace == Self.length, "\(String(describing: rig.kept)), the pot \(String(describing: rig.potPlace))")
        }
    }

    // MARK: Who takes stands in

    @Test("heard for minutes without a network, over iCloud: what the cloud holds is asked before the own stand goes out", .heldTrack)
    func theQueueOfICloudGivesWay() async throws {
        try await with { rig in
            let database = CloudKitStandCarrierTests.FakeDatabase()
            let carrier = CloudKitStandCarrier(database: database, fallback: KeyValueStandCarrier(cloud: InMemoryCloudStore(), spacingSeconds: 0),
                                               defaults: AppStorageKeys.store)
            defer { carrier.stop() }
            carrier.start {}
            await carrier.refresh(by: "witness")
            let further = [2_400, RestoreAsksFirstTests.ago(5), Self.length]
            let own = try #require(ListeningStore.backup(rig.id), "the precondition: the own stand")
            database.refuseEveryModify = .transport("offline")
            carrier.write(upserts: [rig.id: own, "rss:another:ep": own], removing: [], by: "witness")
            await carrier.refresh(by: "witness")
            for id in [rig.id, "rss:another:ep"] { database.foreignWrite(CloudStandRecord(itemId: id, entry: further, tombstone: false)) }
            database.refuseEveryModify = nil
            await carrier.refresh(by: "witness")
            #expect(database.records[rig.id]?.record.entry == further, "the own stand went over it")
            #expect(carrier.stands()[rig.id] == further)
            #expect(database.records["rss:another:ep"]?.record.entry == own, "a title nobody plays keeps its stamp")
        }
    }

    @Test("heard for minutes without a network: the own stand waits in the carrier, and the further one of the service is not written over",
          .heldTrack)
    func theQueueOfTheCarrierGivesWay() async throws {
        try await with { rig in
            let transport = MaerSyncCarrierTests.FakeTransport()
            let access = MaerSyncAccess(baseURL: URL(string: "https://sync.example.test")!, token: "a-token")
            let service = MaerSyncStandCarrier(session: MaerSyncSession(transport: transport, announcer: MaerSyncCarrierTests.FakeAnnouncer(),
                                                                        access: { access }, deviceId: { "dev-a" }, defaults: AppStorageKeys.store))
            let further = [2_400, RestoreAsksFirstTests.ago(5), Self.length]
            let own = try #require(ListeningStore.backup(rig.id), "the precondition: the own stand")
            // The service has moved on; this device does not know it yet.
            transport.foreignWrite(kind: MaerSyncSession.standsKind, scope: "", body: try MaerSyncStandsWire.encode([rig.id: further]))
            service.write(upserts: [rig.id: own], removing: [], by: "witness")
            await service.refresh(by: "witness")
            #expect(try transport.stands()[rig.id] == further, "the own stand went over it")
            #expect(service.stands()[rig.id] == further)
            #expect(CloudKitStandCarrier.stays(waiting: own, arriving: further, of: "rss:another:ep"), "a title nobody plays keeps its stamp")
            #expect(!CloudKitStandCarrier.stays(waiting: own, arriving: further, of: rig.id))
        }
    }

    /// The row of the rig's title in a list.
    private func row(_ id: String) -> LibraryItem {
        LibraryItem(id: id, media: LibraryItemMedia(metadata: nil, duration: Self.length, chapters: nil, tracks: nil), addedAt: nil)
    }

    @Test("held, the person marks the episode in a list, one or all of them: the mark counts here, stays, and goes to the pot where it travels",
          .heldTrack, arguments: [true, false], [true, false])
    func aMarkEndsTheHold(played: Bool, all: Bool) async throws {
        try await with { rig in
            rig.arrives(2_400, minutesAgo: 5)
            rig.model.pause()
            await rig.model.pauseRound?.value // may be nil: the pause above set it
            try #require(rig.model.holdsAnothersPlace && rig.kept == 2_400, "the precondition: the further place is held")
            let marked = played ? Self.length : 0
            // A finished episode of a show nobody follows here travels only
            // while the follows are not read (`PodcastCloudSync.travels`).
            let travels = !played
            PodcastProgressStore.shared.setPlayed(row(rig.id), played)
            #expect(!rig.model.holdsAnothersPlace, "the hold outlives the mark")
            if all { rig.sync.reconcile() } else { rig.sync.reconcile(changedId: rig.id) }
            #expect(rig.kept == marked && (!travels || rig.potPlace == marked),
                    "the further place is back over the mark: \(String(describing: rig.kept)), the pot \(String(describing: rig.potPlace))")
            rig.sync.reconcile()
            #expect(rig.kept == marked && (!travels || rig.potPlace == marked))
        }
    }

    @Test("held, a mark at another title changes nothing", .heldTrack)
    func aMarkElsewhereLeavesTheHold() async throws {
        try await with { rig in
            rig.arrives(2_400, minutesAgo: 5)
            let other = "rss:further-other-\(UUID().uuidString):ep"
            PodcastProgressStore.shared.setPlayed(row(other), false)
            rig.sync.reconcile()
            #expect(rig.model.holdsAnothersPlace && rig.kept == 2_400 && rig.potPlace == 2_400)
            ListeningStore.forgetUserDeleted(other)
        }
    }

    @Test("held, the mark waits in the carrier: it goes out over the further place of the service, and gpodder's does not undo it", .heldTrack)
    func aWaitingMarkGoesOut() async throws {
        try await with { rig in
            rig.arrives(2_400, minutesAgo: 5)
            let further = try #require(rig.pot.held[rig.id])
            let mark = PodcastProgressStore.shared.setPlayed(row(rig.id), false)
            #expect(!CloudKitStandCarrier.stays(waiting: further, arriving: mark, of: rig.id), "the precondition: the mark is the later word")
            #expect(CloudKitStandCarrier.stays(waiting: mark, arriving: further, of: rig.id), "the waiting mark is dropped")
            // It may add the length the mark does not know, never its place.
            #expect(GPodderMergePath.of(local: mark, serverTsMs: further[1], serverTotal: Self.length,
                                        word: RunningPlay.word(on: further, of: rig.id, epoch: ListeningStore.ownerEpoch())) != .adopt,
                    "gpodder's further place goes over the mark")
        }
    }

    @Test("held, a free audiobook is marked in the shelf: the mark counts")
    func aMarkedBookEndsTheHold() async {
        let id = FreeCatalog.librivoxPrefix + "further-\(UUID().uuidString)"
        let began = RestoreAsksFirstTests.ago(Self.beganMinutesAgo), further = [2_400, RestoreAsksFirstTests.ago(5), Self.length]
        let play = RunningPlay(itemId: id, place: Self.began)
        play.plays(at: Self.began, beganMs: began, epoch: ListeningStore.ownerEpoch(), now: 0)
        defer { play.ends() }
        #expect(RunningPlay.word(on: further, of: id, epoch: ListeningStore.ownerEpoch()) == .takes, "the precondition: it is held")
        let progress = BookProgress(fraction: 0.67, isFinished: false, lastUpdate: further[1], currentTime: 2_400)
        let database = OwnDatabase.make()
        _ = await BookFinishMark.apply(LibraryEntry(item: row(id), progress: progress), target: true, progress: progress,
                                       provider: MockProvider(), coordinator: CoordinatorRig.make(provider: MockProvider()),
                                       libraryViewModel: nil, history: ListenHistory(database: database, identity: { nil }),
                                       sync: SyncQueue(storage: SyncQueueRowStorage(database: database)), upNext: PlayQueue(isPlayable: { _ in true }))
        #expect(ListeningStore.mark(id)?.position == Self.length, "the precondition: the mark stands")
        #expect(RunningPlay.word(on: further, of: id, epoch: ListeningStore.ownerEpoch()) == .usual, "the further place goes over the mark")
        ListeningStore.forgetUserDeleted(id)
    }

    // MARK: The question

    /// A further place arrived while the title plays, and a second went by.
    private func isAsked(_ rig: Rig, place: Double = 2_400, minutesAgo: Double = 5) throws -> PlayerViewModel.ServerConflict {
        rig.arrives(place, minutesAgo: minutesAgo)
        rig.hears(to: rig.model.currentTime + 1)
        let asked = try #require(rig.model.shownConflict, "a further place is held and nobody is asked")
        #expect(asked.serverTime == place && asked.localTime == rig.model.currentTime && asked.itemId == rig.id)
        return asked
    }

    @Test("held, the question stands and the sound goes on; continue goes there, and the place counts", .heldTrack)
    func askedAndGoesThere() async throws {
        try await with { rig in
            _ = try isAsked(rig)
            #expect(rig.model.isPlaying && rig.model.currentTime == 1_561, "what plays jumped or stopped")
            await rig.model.cancelAndRestoreServerPosition().value
            #expect(rig.model.currentTime == 2_400 && !rig.model.holdsAnothersPlace)
            rig.hears(to: 2_405)
            rig.sync.reconcile()
            #expect(rig.kept == 2_405 && rig.potPlace == 2_405)
            #expect(rig.model.shownConflict == nil, "the answer is asked again")
        }
    }

    @Test("held, set back: the place here counts at once and goes out, nothing jumps", .heldTrack)
    func askedAndSetsBack() async throws {
        try await with { rig in
            _ = try isAsked(rig)
            await rig.model.confirmLowerProgress()
            #expect(rig.model.currentTime == 1_561 && rig.model.isPlaying && !rig.model.holdsAnothersPlace)
            #expect(rig.kept == 1_561, "the place here does not count: \(String(describing: rig.kept))")
            rig.sync.reconcile()
            #expect(rig.kept == 1_561 && rig.potPlace == 1_561, "the pot has \(String(describing: rig.potPlace))")
            rig.hears(to: 1_570)
            #expect(rig.model.shownConflict == nil, "the answer is asked again")
        }
    }

    @Test("held, closed without an answer: the place stays held, the same one is not asked again, a newer one is", .heldTrack)
    func askedAndClosed() async throws {
        try await with { rig in
            _ = try isAsked(rig)
            rig.model.dismissLowerProgressConflict()
            rig.hears(to: 1_600)
            rig.sync.reconcile()
            rig.hears(to: 1_605)
            #expect(rig.model.shownConflict == nil, "the same place is asked about twice")
            #expect(rig.model.holdsAnothersPlace && rig.kept == 2_400 && rig.potPlace == 2_400, "closing lost the further place")
            // The other device tells the same place again.
            rig.arrives(2_401, minutesAgo: 3)
            rig.hears(to: 1_610)
            #expect(rig.model.holdsAnothersPlace && rig.model.shownConflict == nil, "the same place, told again, is asked about twice")
            _ = try isAsked(rig, place: 2_700, minutesAgo: 1)
        }
    }

    @Test("the dialog closes the question before its button answers: the answer is still about the held place", .heldTrack, arguments: [true, false])
    func answeredAfterItClosed(goesThere: Bool) async throws {
        try await with { rig in
            let asked = try isAsked(rig)
            rig.model.dismissLowerProgressConflict()
            if goesThere { await rig.model.cancelAndRestoreServerPosition(of: asked).value } else { await rig.model.confirmLowerProgress(of: asked) }
            #expect(rig.model.currentTime == (goesThere ? 2_400 : 1_561) && !rig.model.holdsAnothersPlace)
        }
    }

    @Test("how far it lies ahead counts when it is there: the question stays while the title closes in, and a key back raises none", .heldTrack)
    func theDistanceCountsOnce() async throws {
        try await with { rig in
            _ = try isAsked(rig, place: 1_690)
            for place in stride(from: 1_565.0, through: 1_685, by: 5) { rig.hears(to: place) }
            #expect(rig.model.shownConflict?.serverTime == 1_690, "the question went while its place is still held")
            #expect(rig.model.shownConflict?.localTime == 1_685, "the question names where the title was, not where it is")
            rig.hears(to: 1_691)
            rig.arrives(1_800, minutesAgo: 1)
            rig.hears(to: 1_692)
            await rig.model.seek(to: 1_640, by: .skip)
            rig.hears(to: 1_641)
            #expect(rig.model.holdsAnothersPlace && rig.model.shownConflict == nil, "a key back raises the question")
        }
    }

    @Test("the same place is told again while the question stands: it stays", .heldTrack)
    func theSamePlaceToldAgain() async throws {
        try await with { rig in
            _ = try isAsked(rig)
            rig.arrives(2_401, minutesAgo: 1)
            #expect(rig.model.shownConflict?.serverTime == 2_400)
            rig.hears(to: 1_570)
            #expect(rig.model.shownConflict?.serverTime == 2_400)
        }
    }

    /// What ends a question by itself.
    enum End: CaseIterable, Sendable { case passes, tenMinutes, jump, mark, otherPlace }

    @Test("held, the question goes by itself once it is no longer true", .heldTrack, arguments: End.allCases)
    func theQuestionGoesByItself(_ end: End) async throws {
        try await with { rig in
            _ = try isAsked(rig, place: end == .passes ? 1_700 : 2_400)
            switch end {
            case .passes: for place in stride(from: 1_570.0, through: 1_710, by: 5) { rig.hears(to: place) }
            case .tenMinutes: for place in stride(from: 1_570.0, through: 2_180, by: 5) { rig.hears(to: place) }
            case .jump: await rig.model.seek(to: 600)
            case .mark: PodcastProgressStore.shared.setPlayed(row(rig.id), false)
            case .otherPlace: rig.arrives(1_000, minutesAgo: 1)
            }
            #expect(rig.model.shownConflict == nil, "the question stands after its reason went")
            if end == .tenMinutes { #expect(rig.kept == 2_180, "the place here does not count: \(String(describing: rig.kept))") }
        }
    }

    @Test("a place a few seconds away, one behind, and the own echo: nobody is asked", .heldTrack, arguments: [1_575.0, 1_555, 1_561, 1_000])
    func nobodyIsAsked(place: Double) async throws {
        try await with { rig in
            rig.arrives(place, minutesAgo: place == 1_561 ? 0 : 5)
            rig.hears(to: 1_561)
            #expect(rig.model.shownConflict == nil)
        }
    }

    @Test("one person and one device: a long play with its own pot never asks", .heldTrack)
    func oneDeviceIsNeverAsked() async throws {
        try await with { rig in
            for place in stride(from: 1_565.0, through: 2_300, by: 5) {
                rig.hears(to: place)
                rig.sync.reconcile()
                #expect(rig.model.shownConflict == nil)
            }
        }
    }

    @Test("held while a question of the server's stands on the plan: a held place holds no write of the queue back", .heldTrack)
    func theQuestionHoldsNoOtherWrite() async throws {
        try await with { rig in
            _ = try isAsked(rig)
            await rig.model.syncProgress(.tick)
            #expect(rig.model.shownConflict != nil && rig.kept == 2_400)
            rig.hears(to: 2_401)
            await rig.model.syncProgress(.tick)
            #expect(rig.kept == 2_401 && rig.model.shownConflict == nil, "the question holds the place here back")
        }
    }

    @Test("the same when the other device names the episode outward: the waiting stand gives way, and a round takes the further place",
          .heldTrack, arguments: ["service", "zone"])
    func theQueueGivesWayUnderTheOutwardName(way: String) async throws {
        try await with { rig in
            let name = try #require(OutwardEpisodeName.of(rig.id))
            let further = [2_400, RestoreAsksFirstTests.ago(5), Self.length]
            let own = try #require(ListeningStore.backup(rig.id), "the precondition: the own stand")
            let carrier: any StandCarrier
            let stored: () throws -> [String: [Double]]
            if way == "service" {
                let transport = MaerSyncCarrierTests.FakeTransport()
                let access = MaerSyncAccess(baseURL: URL(string: "https://sync.example.test")!, token: "a-token")
                let service = MaerSyncStandCarrier(session: MaerSyncSession(transport: transport, announcer: MaerSyncCarrierTests.FakeAnnouncer(),
                                                                            access: { access }, deviceId: { "dev-a" }, defaults: AppStorageKeys.store))
                transport.foreignWrite(kind: MaerSyncSession.standsKind, scope: "", body: try MaerSyncStandsWire.encode([name: further]))
                service.write(upserts: [rig.id: own], removing: [], by: "witness")
                (carrier, stored) = (service, { try transport.stands() })
            } else {
                let database = CloudKitStandCarrierTests.FakeDatabase()
                let zone = CloudKitStandCarrier(database: database, fallback: KeyValueStandCarrier(cloud: InMemoryCloudStore(), spacingSeconds: 0),
                                                defaults: AppStorageKeys.store)
                zone.start {}
                await zone.refresh(by: "witness")
                database.refuseEveryModify = .transport("offline")
                zone.write(upserts: [rig.id: own], removing: [], by: "witness")
                await zone.refresh(by: "witness")
                database.foreignWrite(CloudStandRecord(itemId: name, entry: further, tombstone: false))
                database.refuseEveryModify = nil
                (carrier, stored) = (zone, { database.records.mapValues(\.record.entry) })
            }
            defer { carrier.stop() }
            await carrier.refresh(by: "witness")
            #expect(try stored() == [name: further], "the own stand went over it, or beside it")
            PodcastCloudSync(carrier: carrier, defaults: AppStorageKeys.store).reconcile(pushing: false)
            #expect(rig.kept == 2_400, "the further place does not reach this device: \(String(describing: rig.kept))")
            #expect(RunningPlay.word(on: further, of: "rss:another:s:0123456789abcdef0123456789abcdef", epoch: ListeningStore.ownerEpoch()) == .usual)
        }
    }

    @Test("a further place under the outward name in the pot itself is held like any other", .heldTrack)
    func theRoundHoldsTheOutwardName() async throws {
        try await with { rig in
            let name = try #require(OutwardEpisodeName.of(rig.id))
            rig.pot.held[name] = [2_400, RestoreAsksFirstTests.ago(5), Self.length]
            rig.sync.reconcile()
            rig.hears(to: 1_600)
            rig.sync.reconcile()
            #expect(rig.kept == 2_400 && rig.pot.held[name]?.first == 2_400 && rig.potPlace == nil, "\(rig.pot.held)")
        }
    }

    @Test("gpodder: a further place wins over the seconds heard here, the own echo of a push does not", .heldTrack)
    func gpodder() async throws {
        try await with { rig in
            let own = try #require(ListeningStore.backup(rig.id), "the precondition: the own stand")
            func path(_ place: Double, _ atMs: Double) -> GPodderMergePath? {
                GPodderMergePath.of(local: own, serverTsMs: atMs, serverTotal: Self.length,
                                    word: RunningPlay.word(on: [place, atMs], of: rig.id, epoch: ListeningStore.ownerEpoch()))
            }
            #expect(path(1_400, RestoreAsksFirstTests.ago(5)) == nil)
            #expect(path(2_400, RestoreAsksFirstTests.ago(5)) == .adopt)
            #expect(path(1_560, RestoreAsksFirstTests.ago(-1)) == nil, "the echo of the own push ends the hold")
            #expect(rig.model.holdsAnothersPlace)
        }
    }

    /// What lies between the first play and the arrival of a further place
    /// that was written before any of it.
    enum Between: CaseIterable, Sendable { case pauseAndPlay, left, leftForAnother, openedAgainAndPlayed }

    @Test("play, and a pause, a stop or another start before the further place arrives: it is not written over", .heldTrack, arguments: Between.allCases)
    func aSecondStartForgetsNothing(_ between: Between) async throws {
        try await with { rig in
            var other: Rig?
            switch between {
            case .pauseAndPlay:
                rig.model.pause()
                await rig.model.pauseRound?.value // may be nil: the pause above set it
                rig.model.play(caller: "further stand")
                rig.hears(to: 1_580)
            case .left:
                await rig.ends()
            case .leftForAnother:
                await rig.ends()
                other = try await Rig()
                other?.model.play(caller: "further stand")
                other?.hears(to: 1_250)
            case .openedAgainAndPlayed:
                await rig.opensAgain()
                try #require(rig.model.currentTime == 1_560, "the precondition: it opens at \(rig.model.currentTime)")
                rig.model.play(caller: "further stand")
                rig.hears(to: 1_580)
            }
            rig.arrives(2_400, minutesAgo: 5)
            rig.sync.reconcile()
            #expect(rig.kept == 2_400 && rig.potPlace == 2_400, "the further place is lost: \(String(describing: rig.kept))")
            if let other {
                #expect(other.kept == 1_250, "the hold of one title holds the other")
                await other.ends()
                ListeningStore.clearBackup(other.id)
            }
        }
    }

    /// What makes the place here the later word, before the title is left.
    enum OwnWord: CaseIterable, Sendable { case tenMinutes, aChosenPlace, aMarkInAList }

    @Test("left after ten minutes, after a chosen place, or marked in a list since: the place here counts", .heldTrack, arguments: OwnWord.allCases)
    func leftWithAnOwnWord(_ word: OwnWord) async throws {
        try await with { rig in
            switch word {
            case .tenMinutes: rig.hears(to: 1_900)
            case .aChosenPlace: await rig.model.seek(to: 1_700)
            case .aMarkInAList: break
            }
            await rig.ends()
            if word == .aMarkInAList { PodcastProgressStore.shared.setPlayed(row(rig.id), true) }
            let own = rig.kept
            rig.arrives(2_400, minutesAgo: 5)
            #expect(rig.kept == own && rig.kept != 2_400, "the older place goes over the person's word: \(String(describing: rig.kept))")
        }
    }

    @Test("no further place, one from before this play, or another title: as before", .heldTrack)
    func whatStaysAsItWas() async throws {
        try await with { rig in
            rig.arrives(1_400, minutesAgo: 5)
            #expect(rig.kept == 1_560 && rig.potPlace == 1_560, "a place behind won")
            rig.arrives(2_400, minutesAgo: Self.beganMinutesAgo + 60)
            #expect(rig.kept == 1_560 && rig.potPlace == 1_560, "a place from before this play won")
            let other = "rss:further-other-\(UUID().uuidString):ep"
            ListeningStore.record(other, position: 100, duration: Self.length, atMs: RestoreAsksFirstTests.ago(1))
            rig.pot.held[other] = [900, RestoreAsksFirstTests.ago(5), Self.length]
            rig.sync.reconcile()
            #expect(ListeningStore.mark(other)?.position == 100, "a title nobody plays took the older entry")
            ListeningStore.clearBackup(other)
        }
    }

    // MARK: The app ends before the further place arrives

    @Test("the app ends before the further place arrives: it is taken, it is where the next start begins, and a title played again meanwhile goes on",
          .heldTrack, arguments: [false, true])
    func theAppEndsFirst(playedAgain: Bool) async throws {
        try await with { rig in
            await rig.appStartsAgain()
            try #require(rig.kept == 1_560 && rig.potPlace == 1_560, "the precondition: the own place is the last word")
            if playedAgain {
                await rig.opensAgain()
                rig.model.play(caller: "further stand")
                rig.hears(to: 1_580)
            }
            rig.arrives(2_400, minutesAgo: 5)
            #expect(rig.kept == 2_400 && rig.potPlace == 2_400, "the further place is lost: \(String(describing: rig.kept))")
            if playedAgain {
                rig.hears(to: 1_600)
                #expect(rig.model.isPlaying && rig.model.currentTime == 1_600 && rig.kept == 2_400, "\(String(describing: rig.kept))")
            }
            await rig.opensAgain()
            #expect(rig.model.currentTime == 2_400, "the next start begins at \(rig.model.currentTime)")
        }
    }

    @Test("the app started again, and the title stands loaded and silent when the further place arrives: play begins there", .heldTrack)
    func theSilentTitleGoesThere() async throws {
        try await with { rig in
            await rig.appStartsAgain()
            await rig.opensAgain()
            try #require(rig.model.currentTime == 1_560 && !rig.model.isPlaying, "the precondition: it stands at the own place")
            rig.arrives(2_400, minutesAgo: 5)
            #expect(rig.model.storedStandTarget() == 2_400, "play goes on at \(rig.model.currentTime)")
        }
    }

    @Test("the app started again: a place behind, one from before the play and the own echo behind a key back move nothing", .heldTrack)
    func afterTheEndNothingGoesBack() async throws {
        try await with { rig in
            rig.sync.reconcile()
            await rig.model.seek(to: 1_530, by: .skip)
            rig.model.saveLocalStand(rig.id)
            await rig.appStartsAgain()
            try #require(rig.kept == 1_530, "the precondition: the key back is kept")
            rig.arrives(1_400, minutesAgo: 5)
            #expect(rig.kept == 1_530, "a place behind won: \(String(describing: rig.kept))")
            rig.arrives(2_400, minutesAgo: Self.beganMinutesAgo + 60)
            #expect(rig.kept == 1_530, "a place from before the play won: \(String(describing: rig.kept))")
            rig.arrives(1_560, minutesAgo: 5)
            #expect(rig.kept == 1_530, "the own echo counts as another device's place: \(String(describing: rig.kept))")
        }
    }

    @Test("the app ends after ten minutes, after a chosen place, or the title is marked in a list since: the place here counts",
          .heldTrack, arguments: OwnWord.allCases)
    func anOwnWordOutlivesTheApp(_ word: OwnWord) async throws {
        try await with { rig in
            switch word {
            case .tenMinutes: rig.hears(to: 1_900)
            case .aChosenPlace: await rig.model.seek(to: 1_700)
            case .aMarkInAList: break
            }
            await rig.appStartsAgain()
            if word == .aMarkInAList { PodcastProgressStore.shared.setPlayed(row(rig.id), true) }
            let own = rig.kept
            rig.arrives(2_400, minutesAgo: 5)
            #expect(rig.kept == own && rig.kept != 2_400, "the older place goes over the person's word: \(String(describing: rig.kept))")
        }
    }

    @Test("what was heard before the end of the app counts towards the ten minutes", .heldTrack)
    func theTenMinutesGoOn() async throws {
        try await with { rig in
            await rig.appStartsAgain()
            await rig.opensAgain()
            rig.model.play(caller: "further stand")
            rig.hears(to: 1_810)
            rig.arrives(2_400, minutesAgo: 5)
            #expect(rig.kept == 1_810 && rig.potPlace == 1_810, "\(String(describing: rig.kept))")
        }
    }

    @Test("a sign-out leaves what was played here; another person who signs in has nothing of it, and it is back with its own", .heldTrack,
          arguments: [nil, "account-b"])
    func thePlayIsOfItsPerson(next: String?) async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        var scope: String? = "account-a"
        try await with(identity: { scope }, shelf: RestingShelf(directory: folder.url)) { rig in
            await rig.appStartsAgain()
            try #require(rig.keptPlay != nil, "the precondition: the device keeps the play")
            scope = next
            if next != nil { rig.pot.held = [:] }
            rig.sync.reconcile()
            #expect((rig.keptPlay == nil) == (next != nil), "kept for the next one: \(String(describing: rig.keptPlay))")
            if next != nil {
                ListeningStore.record(rig.id, position: 500, duration: Self.length, atMs: RestoreAsksFirstTests.ago(2))
                rig.arrives(900, minutesAgo: 5)
                #expect(rig.kept == 500, "the play of the one before speaks for the next: \(String(describing: rig.kept))")
                rig.pot.held = [:]
            }
            scope = "account-a"
            rig.sync.reconcile()
            try #require(rig.kept == 1_560, "the precondition: the own place is back: \(String(describing: rig.kept))")
            rig.arrives(2_400, minutesAgo: 5)
            #expect(rig.kept == 2_400, "the further place is lost: \(String(describing: rig.kept))")
        }
    }

    /// What an entry of the plays can hold that this build does not read.
    enum Unreadable: CaseIterable, Sendable { case words, tooShort, halfARange, turnedRange, noMoment, theWholeTable }

    @Test("a play that does not read changes nothing: the later stamp decides, and the play of another title still counts", .heldTrack,
          arguments: Unreadable.allCases)
    func anUnreadablePlay(_ form: Unreadable) async throws {
        try await with { rig in
            await rig.appStartsAgain()
            var plays = Self.keptPlays
            let whole = try #require(plays[rig.id] as? [Double], "the precondition: the device keeps the play")
            let other = "rss:kept:\(UUID().uuidString)"
            plays[other] = whole
            plays[rig.id] = switch form {
            case .words, .theWholeTable: ["a", "b"]
            case .tooShort: [whole[0]]
            case .halfARange: [whole[0], 0, 1_600]
            case .turnedRange: [whole[0], 0, 1_600, 1_500]
            case .noMoment: [0.0, 0]
            }
            AppStorageKeys.set(form == .theWholeTable ? "no table" : plays, for: "runningPlays")
            for id in [rig.id, other] {
                ListeningStore.record(id, position: 1_560, duration: Self.length, atMs: Date().timeIntervalSince1970 * 1000)
                rig.pot.held[id] = [2_400, RestoreAsksFirstTests.ago(5), Self.length]
            }
            await rig.appStartsAgain()
            #expect(rig.kept == 1_560, "\(String(describing: rig.kept))")
            #expect(ListeningStore.mark(other)?.position == (form == .theWholeTable ? 1_560 : 2_400))
            ListeningStore.clearBackup(other)
        }
    }

    @Test("the device keeps the plays of twenty titles, the latest ones", .heldTrack)
    func twentyPlaysAreKept() async throws {
        try await with { rig in
            await rig.appStartsAgain()
            #expect(Self.keptPlays.count <= RunningPlay.leftKept && rig.keptPlay != nil, "\(Self.keptPlays.count) kept")
        }
    }

    /// What ends the wait for a further place.
    enum Over: CaseIterable, Sendable { case itArrives, tenMinutes, theTitleIsGone }

    @Test("a play that waits for nothing any more is not kept", .heldTrack, arguments: Over.allCases)
    func whatIsOverIsNotKept(_ over: Over) async throws {
        try await with { rig in
            try #require(rig.keptPlay != nil, "the precondition: the device keeps the play")
            switch over {
            case .itArrives: rig.arrives(2_400, minutesAgo: 5)
            case .tenMinutes: rig.hears(to: 1_810)
            case .theTitleIsGone:
                await rig.ends()
                ListeningStore.forgetUserDeleted(rig.id)
                rig.pot.held = [:]
                await rig.appStartsAgain()
            }
            await eventually("it is let go") { rig.keptPlay == nil }
        }
    }

    @Test("while a title plays its play is written once a minute heard, not with every place", .heldTrack)
    func writtenOnceAMinute() async throws {
        try await with { rig in
            let before = try #require(rig.keptPlay, "the precondition: the device keeps the play")
            for place in stride(from: 1_565.0, through: 1_615, by: 5) { rig.hears(to: place) }
            #expect(rig.keptPlay == before, "written within the minute")
            rig.hears(to: 1_621)
            #expect(rig.keptPlay != before && rig.keptPlay?.first == before.first, "not written after the minute")
        }
    }

    @Test("a title whose server keeps its place leaves nothing on the device: the server is asked", .heldTrack,
          arguments: ["abspod:kept:", "kept-book-"])
    func aTitleOfAServerKeepsNoPlay(_ form: String) async throws {
        let server = RestoreAsksFirstTests.Server(file: try HeldTrack.address(), id: form + UUID().uuidString, position: 20, minutesAgo: 60)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { model.stop() }
        await model.load(item: try await server.fetchItemDetail(itemId: server.id))
        model.play(caller: "further stand")
        #expect(model.isPlaying && model.runningPlay == nil && Self.keptPlays[server.id] == nil)
    }
}
#endif
