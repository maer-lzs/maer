// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AVFoundation
import Combine
import Foundation
import Testing
@testable import Maer

/// A title that starts over is told with its first heard second. Until then
/// it stays finished, or where it stood, on the device, in the queue and at
/// its server, whatever ends the listening.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles, .timeLimit(.minutes(3)))
struct StartOverUnheardTests {
    /// The clock of a playing model reaches `place`.
    static func hears(_ place: Double, _ model: PlayerViewModel) {
        model.isPlaying = true
        model.currentTime = place
        model.startOverSounds(to: place)
    }

    private struct Rig {
        let server: RestoreAsksFirstTests.Server
        let queue: SyncQueue
        let id: String

        func player() -> PlayerViewModel {
            let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
            model.syncQueue = queue
            return model
        }

        /// The finished title, started over by a tap.
        func startedOver() async throws -> PlayerViewModel {
            let model = player()
            await model.load(item: server.detail(position: 60, lastUpdate: server.lastUpdate, finished: true), restart: true)
            try #require(model.currentTime == 0, "the precondition: it stands at the beginning")
            return model
        }

        func left(_ model: PlayerViewModel) async throws {
            model.stop()
            try await TaskWait.required(model.stopRound, "the stop's round")
        }

        func staysFinished(_ when: String) {
            #expect(server.finished && server.position == 60 && server.writes.isEmpty, "\(when) wrote at the server: \(server.writes)")
            #expect(queue.pendingUpdate(itemId: id) == nil, "\(when) left something waiting")
            #expect(ListeningStore.backup(id)?.first == 60, "\(when) moved the stand of the device: \(String(describing: ListeningStore.backup(id)))")
        }
    }

    /// A title finished an hour ago, here and at its server.
    private static func with(_ body: (Rig) async throws -> Void) async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) } // bearable, because the system clears its temporary folder
        let id = "start-over-\(UUID().uuidString)"
        let server = RestoreAsksFirstTests.Server(file: file.path, id: id, position: 60, minutesAgo: 60)
        server.finished = true
        ListeningStore.record(id, position: 60, duration: 60, atMs: RestoreAsksFirstTests.ago(60))
        try await body(Rig(server: server, queue: SyncQueue(storage: RewindStartTests.Waiting(), defaults: AppStorageKeys.store), id: id))
    }

    // MARK: Left before anything was heard

    @Test("a tap on a finished title that is left at once changes nothing", arguments: [true, false])
    func leftAtOnce(offline: Bool) async throws {
        try await Self.with { rig in
            let model = try await rig.startedOver()
            rig.server.offline = offline
            model.startSourceResolved = !offline
            Self.hears(0.5, model)
            for origin in [SyncOrigin.tick, .interruption, .background] { await model.syncProgress(origin) }
            model.saveLocalStand(rig.id)
            model.pause()
            try await TaskWait.required(model.pauseRound, "the pause's round")
            rig.staysFinished("a pause")
            model.isPlaying = true
            try await rig.left(model)
            rig.staysFinished("a stop")
        }
    }

    @Test("a finished title that lies open and is played is not told before it is heard", .needsAudio)
    func leftAtOnceFromTheEnd() async throws {
        try await Self.with { rig in
            let model = rig.player()
            await model.load(item: try await rig.server.fetchItemDetail(itemId: rig.id))
            try #require(model.currentTime >= 59, "the precondition: it lies open at its end")
            await model.playWithServerCheck(caller: "witness")
            model.pause()
            try #require(model.currentTime < 0.9, "the precondition: less than a second was heard")
            try await rig.left(model)
            rig.staysFinished("the play of a title at its end")
        }
    }

    /// The end left the queue empty, and the play itself starts the title over.
    @Test("a play after the end tells the list of books nothing before it is heard, nor when nothing can be built", .needsAudio,
          arguments: [true, false])
    func aPlayAfterTheEndTellsTheListNothing(builds: Bool) async throws {
        let file = try TickWorkTests().tone(seconds: 6)
        defer { try? FileManager.default.removeItem(at: file) } // bearable, because the system clears its temporary folder
        let id = "li_after-end-\(UUID().uuidString)"
        let source = PlaybackEndsAndJumpsTests.PlainSource(tracks: [(file.path, 6)])
        // Another place than the end the player stands at, so a word on it shows.
        let known = BookProgress(fraction: 1, isFinished: true, lastUpdate: RestoreAsksFirstTests.ago(1), currentTime: 5.5)
        let library = LibraryViewModel(provider: source, database: OwnDatabase.make())
        library._seedForUITest([LibraryEntry(item: LibraryItem(id: id, media: nil, addedAt: nil), progress: known)])
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await source.fetchItemDetail(itemId: id))
        await model.reconcileWithServer()
        model.player?.volume = 0
        model.play()
        await eventually("the title plays to its end", within: .seconds(20)) {
            model.isFinished && !model.isPlaying && model.player?.currentItem == nil
        }
        try #require(model.isFinished && model.player?.currentItem == nil, "the precondition: the end left the queue empty")
        // From here on, so the word of the end itself is not in it.
        model.bookLibrary = library
        source.namesAddresses = builds
        model.play()
        #expect(model.startsOverUnheard, "the play does not start the title over")
        #expect(library.knownStand(of: id) == 5.5, "the list was told a place: \(String(describing: library.knownStand(of: id)))")
        if !builds {
            await eventually("the play that builds nothing ends") { !model.isPlaying }
            // Asked before the stop, which tells the list the end of a finished title that lies open.
            #expect(library.knownStand(of: id) == 5.5, "the play that built nothing told the list a place: \(String(describing: library.knownStand(of: id)))")
            #expect(model.isFinished && !model.startsOverUnheard, "the title does not lie open as finished again")
        }
        model.stop()
        try await TaskWait.required(model.stopRound, "the stop's round")
        if builds {
            #expect(library.knownStand(of: id) == 5.5, "left at once it told the list a place: \(String(describing: library.knownStand(of: id)))")
        }
        ListeningStore.clearBackup(id)
    }

    @Test("from the beginning, chosen in the middle, keeps the place until it is heard", .needsAudio)
    func fromTheBeginningKeepsThePlace() async throws {
        try await Self.with { rig in
            rig.server.position = 30
            rig.server.finished = false
            ListeningStore.record(rig.id, position: 30, duration: 60, atMs: RestoreAsksFirstTests.ago(59))
            let model = rig.player()
            await model.load(item: try await rig.server.fetchItemDetail(itemId: rig.id))
            await model.reconcileWithServer()
            await model.startOver()
            try #require(model.currentTime == 0, "the precondition: it stands at the beginning")
            #expect(rig.server.position == 30, "it went out unheard: \(rig.server.writes)")
            Self.hears(1, model)
            await eventually("the start over goes out") { rig.server.position == 1 }
            try await rig.left(model)
        }
    }

    @Test("from the beginning holds before the place moves, so no stand at 0 is kept meanwhile", .needsAudio)
    func theHoldStandsBeforeThePlaceMoves() async throws {
        try await Self.with { rig in
            let model = rig.player()
            await model.load(item: try await rig.server.fetchItemDetail(itemId: rig.id))
            await model.seek(to: 30)
            var held: Bool?
            let watch = model.clock.$time.dropFirst().sink { if $0 == 0, held == nil { held = model.startsOverUnheard } }
            defer { watch.cancel() }
            await model.startOver()
            #expect(held == true, "the place moved to the beginning before the hold stood")
            try await rig.left(model)
        }
    }

    @Test("a second of the old place, while a jump is on its way, is none of the start over")
    func aJumpOnItsWayCountsNothing() async throws {
        try await Self.with { rig in
            let model = try await rig.startedOver()
            model._testJumpOnItsWay(to: 0)
            Self.hears(30, model)
            #expect(model.startsOverUnheard, "the old place counted as heard")
            model._testJumpOnItsWay(to: nil)
            model.isPlaying = false
            try await rig.left(model)
            rig.staysFinished("the jump")
        }
    }

    @Test("from the beginning, when that cannot be built, says so and leaves the title as it was", .needsAudio)
    func aRefusedBeginning() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) } // bearable, because the system clears its temporary folder
        let id = "start-over-refused-\(UUID().uuidString)"
        ListeningStore.record(id, position: 70, duration: 120, atMs: RestoreAsksFirstTests.ago(5))
        let source = PlaybackEndsAndJumpsTests.PlainSource(tracks: [("net/first.caf", 60), (file.path, 60)])
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { model.stop() }
        await model.load(item: try await source.fetchItemDetail(itemId: id))
        await model._testPlansSettled()
        try #require(model.currentTime == 70, "the precondition: it stands in the second file")
        await model.startOver()
        #expect(model.currentTime == 70 && !model.startsOverUnheard, "it waits for a beginning that does not come")
        #expect(model.sourceHint?.kind == .cannotPlay, "nothing said it: \(String(describing: model.sourceHint))")
    }

    // MARK: Heard

    @Test("the first heard second tells the start over, at the server and on the device")
    func theFirstSecondTellsIt() async throws {
        try await Self.with { rig in
            let model = try await rig.startedOver()
            var told = 0
            model.onStartOverHeard = { told += 1 }
            Self.hears(0.5, model)
            #expect(told == 0 && rig.server.writes.isEmpty)
            Self.hears(1, model)
            #expect(told == 1)
            #expect(ListeningStore.position(rig.id) == 1, "the device keeps \(String(describing: ListeningStore.position(rig.id)))")
            await eventually("the start over goes out") { rig.server.writes == [1] && !rig.server.finished }
            Self.hears(2, model)
            #expect(told == 1, "it is told twice")
            try await rig.left(model)
        }
    }

    @Test("heard without an answer it waits in the queue and lies on the device; an end of the app before that second keeps finished")
    func withoutNetwork() async throws {
        try await Self.with { rig in
            let first = try await rig.startedOver()
            rig.server.offline = true
            first.startSourceResolved = false
            // The app ends here: nothing of the model runs any more.
            rig.staysFinished("the tap")
            let model = try await rig.startedOver()
            model.startSourceResolved = false
            Self.hears(1, model)
            #expect(ListeningStore.position(rig.id) == 1, "an end of the app now loses the start over")
            await eventually("the start over waits") { rig.queue.pendingUpdate(itemId: rig.id)?.currentTime == 1 }
            #expect(rig.queue.pendingUpdate(itemId: rig.id)?.isFinished == false)
            // The app ends here too: what waits meets the finished entry alone.
            rig.server.offline = false
            await rig.queue.flush(targetFor: { _ in ProgressTarget(key: "start-over", client: rig.server) })
            #expect(rig.server.position == 1 && !rig.server.finished, "the start over was dropped: \(rig.server.writes)")
            try await rig.left(model)
        }
    }

    // MARK: What comes between

    @Test("an answer that names the end does not move a start over, also one younger than the tap", .needsAudio,
          arguments: [-60.0, 1])
    func theEndIsNoPlaceToGoTo(after minutes: Double) async throws {
        try await Self.with { rig in
            let model = try await rig.startedOver()
            model.startSourceResolved = false
            rig.server.lastUpdate = RestoreAsksFirstTests.ago(-minutes)
            await model.reconcileWithServer()
            #expect(model.currentTime == 0 && !model.isFinished, "the answer moved it to \(model.currentTime)")
            rig.staysFinished("the answer")
            Self.hears(1, model)
            await eventually("the start over goes out") { !rig.server.finished && rig.server.position == 1 }
            try await rig.left(model)
        }
    }

    @Test("a later end another device left in the store does not move it, a later place does")
    func aLaterEndInTheStore() async throws {
        try await Self.with { rig in
            let model = try await rig.startedOver()
            let later = Date().timeIntervalSince1970 * 1000 + 60_000
            ListeningStore.record(rig.id, position: 60, duration: 60, atMs: later)
            #expect(model.storedStandTarget() == nil, "the end takes the player back")
            ListeningStore.record(rig.id, position: 25, duration: 60, atMs: later + 1000)
            #expect(model.storedStandTarget() == 25)
            try await rig.left(model)
        }
    }

    @Test("a jump is the person's word and tells the start over at once", .needsAudio)
    func aJumpTellsIt() async throws {
        try await Self.with { rig in
            let model = try await rig.startedOver()
            await model.seek(to: 30)
            #expect(rig.server.writes == [30] && !rig.server.finished, "the jump wrote \(rig.server.writes)")
            try await rig.left(model)
        }
    }

    @Test("marked as finished before it was heard, the title is finished", .needsAudio)
    func aMarkEndsIt() async throws {
        try await Self.with { rig in
            let model = try await rig.startedOver()
            await model.toggleFinished()
            #expect(!model.startsOverUnheard, "the start over still waits behind the mark")
            try await rig.left(model)
            #expect(rig.server.finished, "the server lost the mark: \(rig.server.writes)")
        }
    }

    // MARK: The library and the marks

    @Test("the library hears of a start over with its first second", .needsAudio)
    func theLibraryHearsItWithTheFirstSecond() async throws {
        try await Self.with { rig in
            let coordinator = CoordinatorRig.make(provider: rig.server)
            coordinator.route = { _ in rig.server }
            defer { coordinator.viewModel?.stop() }
            var restarted: [String] = []
            coordinator.onItemRestarted = { restarted.append($0) }
            try await Reachability.$assumed.withValue(true) {
                await coordinator.open(item: TitleHost.item(rig.id))
                let model = try #require(coordinator.viewModel, "nothing opened")
                model.pause()
                try #require(model.currentTime < 0.9, "the precondition: less than a second was heard")
                #expect(restarted.isEmpty, "the finished mark went before anything was heard")
                await model.playWithServerCheck(caller: "witness")
                await eventually("the library hears it") { restarted == [rig.id] }
            }
        }
    }

    /// Opens the finished title at a chapter, which begins at 30.
    private static func atAChapter(_ rig: Rig, _ body: (PlayerCoordinator, PlayerViewModel) async throws -> Void) async throws {
        let coordinator = CoordinatorRig.make(provider: rig.server)
        coordinator.route = { _ in rig.server }
        defer { coordinator.viewModel?.stop() }
        try await Reachability.$assumed.withValue(true) {
            await coordinator.open(item: TitleHost.item(rig.id), thenSeekTo: 30)
            let model = try #require(coordinator.viewModel, "nothing opened")
            model.pause()
            try await body(coordinator, model)
        }
    }

    @Test("a tap on a chapter of a finished book is told with the first second of the chapter", .needsAudio)
    func aChapterOfAFinishedBook() async throws {
        try await Self.with { rig in
            try await Self.atAChapter(rig) { coordinator, model in
                try #require(model.currentTime >= 30 && model.currentTime < 30.9, "the precondition: it stands at the chapter, unheard: \(model.currentTime)")
                try await TaskWait.required(model.pauseRound, "the pause's round")
                rig.staysFinished("the tap on a chapter")
                await model.playWithServerCheck(caller: "witness")
                await eventually("the chapter goes out once it is heard") { !rig.server.finished && rig.server.position >= 30.9 }
                #expect(rig.server.writes.allSatisfy { $0 >= 30.9 }, "a place nobody heard went out: \(rig.server.writes)")
            }
        }
    }

    @Test("a second tap on a chapter, the same or another, moves the place and is not told before it is heard", .needsAudio,
          arguments: [30.0, 40])
    func aSecondTapOnAChapter(at place: Double) async throws {
        try await Self.with { rig in
            try await Self.atAChapter(rig) { coordinator, model in
                await coordinator.open(item: TitleHost.item(rig.id), thenSeekTo: place)
                model.pause()
                try #require(model.currentTime >= place && model.currentTime < place + 0.9,
                             "the second tap did not move the place: \(model.currentTime)")
                try await TaskWait.required(model.pauseRound, "the pause's round")
                rig.staysFinished("the second tap")
                await model.playWithServerCheck(caller: "witness")
                await eventually("the chapter goes out once it is heard") { !rig.server.finished && rig.server.position >= place + 0.9 }
            }
        }
    }

    @Test("two taps in a row, the second while the title still opens: the later chapter counts, and nothing is told", .needsAudio)
    func aDoubleTapWhileItOpens() async throws {
        try await Self.with { rig in
            let coordinator = CoordinatorRig.make(provider: rig.server)
            coordinator.route = { _ in rig.server }
            defer { coordinator.viewModel?.stop() }
            try await Reachability.$assumed.withValue(true) {
                let first = Task { await coordinator.open(item: TitleHost.item(rig.id), thenSeekTo: 30) }
                let second = Task { await coordinator.open(item: TitleHost.item(rig.id), thenSeekTo: 40) }
                await first.value
                await second.value
                let model = try #require(coordinator.viewModel, "nothing opened")
                model.pause()
                #expect(model.currentTime >= 40, "the first tap won: \(model.currentTime)")
                try #require(model.currentTime < 40.9, "the precondition: less than a second was heard")
                try await TaskWait.required(model.pauseRound, "the pause's round")
                rig.staysFinished("the double tap")
            }
        }
    }

    @Test("another title tapped while a second tap moves the place is the one that plays", .needsAudio)
    func anotherTitleWinsOverTheSecondTap() async throws {
        try await Self.with { rig in
            let host = try TitleHost()
            defer { host.remove() }
            let other = "start-over-other-\(UUID().uuidString)"
            try await Self.atAChapter(rig) { coordinator, _ in
                coordinator.route = { id in id == other ? host as any AudioProvider : rig.server }
                var asks = false, goesOn = false
                coordinator._testAfterNetworkQuestion = {
                    asks = true
                    await eventually("the second tap is through") { goesOn }
                }
                var opening: Task<Void, Never>?
                coordinator._testAfterChosenPlace = {
                    opening = Task { await coordinator.open(item: TitleHost.item(other)) }
                    await eventually("the other title is on its way") { asks }
                }
                await coordinator.open(item: TitleHost.item(rig.id), thenSeekTo: 40)
                goesOn = true
                try #require(opening != nil, "the precondition: the other title was tapped")
                await opening?.value // may be nil: the line above asked
                #expect(coordinator.activeItem?.id == other, "the later tap was dropped")
            }
        }
    }

    @Test("a chapter chosen with the controls of the open player is told at once, also before a second was heard", .needsAudio)
    func aChapterInTheOpenPlayer() async throws {
        try await Self.with { rig in
            try await Self.atAChapter(rig) { _, model in
                model.jumpToChapter(ABSChapter(id: 1, start: 40, end: 60, title: "Two"))
                await eventually("the jump goes out") { rig.server.writes.contains(40) && !rig.server.finished }
            }
        }
    }

    @Test("marking an episode as unheard writes at once")
    func unheardIsWrittenAtOnce() {
        let id = "rss:start-over-mark:\(UUID().uuidString)"
        ListeningStore.record(id, position: 60, duration: 60, atMs: RestoreAsksFirstTests.ago(60))
        podcastSetPlayed(TitleHost.item(id), false, syncCloud: false, router: .empty)
        #expect(ListeningStore.backup(id)?.first == 0)
    }

    // MARK: The rules

    @Test("the rule: no occasion writes while a start over is unheard, and its first second waits for the answer like any stand")
    func theGate() {
        for resolved in [true, false] {
            for origin in SyncOrigin.allCases {
                var state = SyncPlanTests.state(resolved: resolved, at: 0, last: 500)
                state.startOverUnheard = true
                #expect(SyncRules.plan(origin: origin, state: state).gate == .unheardStartOver, "\(origin) writes")
            }
        }
        #expect(SyncOrigin.restart.queuesUntilAnswered)
    }

    @Test("the rule: an entry at its end is no place for a start over, and one without a moment does not take a chosen one back")
    func theEndDecidesNothing() {
        func open(_ kind: SyncRules.OpenStandKind, atMs: Double, atItsEnd: Bool) -> SyncRules.OpenStart {
            SyncRules.openStart(standMs: 5, serverUpdateMs: atMs, playedOn: true, kind: kind, serverAtItsEnd: atItsEnd)
        }
        #expect(open(.chosen, atMs: 9, atItsEnd: true) == .own && open(.concluded, atMs: 9, atItsEnd: true) == .own)
        #expect(open(.chosen, atMs: 9, atItsEnd: false) == .usual && open(.concluded, atMs: 9, atItsEnd: false) == .usual)
        #expect(open(.restored, atMs: 9, atItsEnd: true) == .usual && open(.jumpedRestored, atMs: 9, atItsEnd: true) == .usual,
                "a jump over a kept stand takes a later end back")
        #expect(open(.chosen, atMs: 0, atItsEnd: false) == .own)
        #expect(open(.restored, atMs: 0, atItsEnd: false) == .usual)
    }
}
#endif
