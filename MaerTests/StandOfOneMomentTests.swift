// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// What the player says of a title is true of one moment: a place it has set,
/// and a finished mark that belongs to that place.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles, .timeLimit(.minutes(3)))
struct StandOfOneMomentTests {
    nonisolated enum Left: CaseIterable, Sendable { case whileItLoads, afterAFailedLoad, afterItLoaded }

    @Test("a title that is left before its load set the place names none: the list keeps what it knew, a finished one too, and the widget stays; one that loaded names its place",
          .needsAudio, arguments: Left.allCases, [true, false])
    func aLoadLeftEarlyNamesNoPlace(left: Left, wasFinished: Bool) async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        // bearable, because the folder of the run goes with the run
        defer { try? FileManager.default.removeItem(at: file) }
        let slow = try HeaderRedirectMeasureTests.RecordingHost(body: try HeaderRedirectMeasureTests.tone(),
                                                                contentType: "audio/x-caf", delay: 4)
        try await slow.start()
        defer { slow.stop() }
        let source = switch left {
        case .whileItLoads: PlaybackEndsAndJumpsTests.PlainSource(tracks: [("net/slow.caf", 60)])
        case .afterAFailedLoad: PlaybackEndsAndJumpsTests.PlainSource(tracks: [])
        case .afterItLoaded: PlaybackEndsAndJumpsTests.PlainSource(tracks: [(file.path, 60)])
        }
        source.port = slow.port
        let id = "li_left-\(UUID().uuidString)"
        let known = BookProgress(fraction: wasFinished ? 1 : 0.5, isFinished: wasFinished,
                                 lastUpdate: Date().timeIntervalSince1970 * 1000 - 60_000, currentTime: wasFinished ? 60 : 30)
        let library = LibraryViewModel(provider: source, database: OwnDatabase.make())
        library._seedForUITest([LibraryEntry(item: LibraryItem(id: id, media: nil, addedAt: nil), progress: known)])
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { if !model.isStopped { model.stop() } }
        model.bookLibrary = library
        let detail = try await source.fetchItemDetail(itemId: id)
        let loading = Task { await model.load(item: detail) }
        if left == .whileItLoads {
            await eventually("the stream of the title is asked") { !slow.recorded.isEmpty }
            try #require(model.player == nil, "the precondition: the title still loads")
        } else {
            await loading.value
            try #require((model.player != nil) == (left == .afterItLoaded), "the precondition: only a title with a track is built")
        }
        if left == .afterItLoaded { model.currentTime = 20 }
        // bearable, because a widget without a snapshot is the state wanted
        if let url = WidgetSnapshot.snapshotURL { try? FileManager.default.removeItem(at: url) }
        model.stop()
        // may be nil: a stop of a silent player keeps no round, and nothing is asked of it here
        await model.stopRound?.value
        await loading.value
        #expect(library.knownStand(of: id) == (left == .afterItLoaded ? 20 : known.currentTime),
                "the list shows \(String(describing: library.knownStand(of: id)))")
        #expect(WidgetSnapshot.load()?.itemId == (left == .afterItLoaded ? id : nil), "the widget shows a title that was not loaded")
        ListeningStore.clearBackup(id)
    }

    /// The same without a tone: the title is loaded or not, nothing plays.
    @Test("a title whose load built nothing names no place when it stops, one that has its place names it", .heldTrack, arguments: [true, false])
    func aStopNamesOnlyAPlaceThatWasSet(loads: Bool) async throws {
        let id = "li_silent-\(UUID().uuidString)"
        // A source without a sign-in: a stream is not asked before it is queued.
        let source = FailedLoadTests.MovingSource()
        let address = try HeldTrack.address()
        source.second = try #require(URL(string: address))
        let track = ABSAudioTrack(index: 0, startOffset: 0, duration: 60, contentUrl: "second", metadata: nil)
        source.answer = LibraryItemDetail(
            id: id,
            media: LibraryItemMedia(metadata: nil, duration: loads ? 60 : 0, chapters: nil, tracks: loads ? [track] : []),
            userMediaProgress: nil)
        let known = BookProgress(fraction: 0.5, isFinished: false, lastUpdate: Date().timeIntervalSince1970 * 1000 - 60_000, currentTime: 30)
        let library = LibraryViewModel(provider: source, database: OwnDatabase.make())
        library._seedForUITest([LibraryEntry(item: LibraryItem(id: id, media: nil, addedAt: nil), progress: known)])
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { if !model.isStopped { model.stop() } }
        model.bookLibrary = library
        await model.load(item: try await source.fetchItemDetail(itemId: id))
        try #require(model.awaitsPlace == !loads, "the precondition: only a title with a track has its place")
        // The place without its engine: nothing here ever plays.
        model.player = nil
        if loads { model.currentTime = 20 }
        model.stop()
        // may be nil: a stop of a silent player keeps no round, and nothing is asked of it here
        await model.stopRound?.value
        #expect(library.knownStand(of: id) == (loads ? 20 : 30), "the list shows \(String(describing: library.knownStand(of: id)))")
        ListeningStore.clearBackup(id)
    }

    @Test("a reset of the sound system builds no player for a title whose load set no place; the next start loads it whole", .needsAudio)
    func aResetBuildsNothingWithoutAPlace() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        // bearable, because the folder of the run goes with the run
        defer { try? FileManager.default.removeItem(at: file) }
        let source = PlaybackEndsAndJumpsTests.PlainSource(tracks: [(file.path, 60)])
        source.namesAddresses = false
        let id = "li_reset-\(UUID().uuidString)"
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await source.fetchItemDetail(itemId: id))
        try #require(model.player == nil && model.awaitsPlace, "the precondition: the load built nothing")
        source.namesAddresses = true
        model.handleMediaServicesReset()
        #expect(model.player == nil, "a player stands at a place nobody set")
        #expect(await model.readyForAJump())
        #expect(model.player != nil && !model.awaitsPlace, "the title was not loaded again")
        model.stop()
        // may be nil: a stop of a silent player keeps no round, and nothing is asked of it here
        await model.stopRound?.value
        ListeningStore.clearBackup(id)
    }

    @Test("a place that lands after another person signed in at the server is not noted in their list; without a change it is",
          .needsAudio, arguments: [true, false])
    func aLatePlaceStaysOutOfTheNextList(switches: Bool) async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        // bearable, because the folder of the run goes with the run
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "place-list-\(UUID().uuidString)"
        let server = CutOffServer(file: file.path, position: 5)
        let library = LibraryViewModel(provider: server, database: OwnDatabase.make())
        library._seedForUITest([LibraryEntry(item: LibraryItem(id: id, media: nil, addedAt: nil), progress: nil)])
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        model.bookLibrary = library
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        await model.reconcileWithServer()
        model.isPlaying = true
        model.currentTime = 20
        server.holdsNextWrite = true
        let round = Task { await model.syncProgress(.pause) }
        await server.untilHolding()
        if switches { MusicAccountSwitch.noteAudiobookshelfSwitch() }
        server.release()
        await round.value
        #expect(library.knownStand(of: id) == (switches ? nil : 20), "the place of the one before stands in the list")
        model.stop()
        // may be nil: a stop of a silent player keeps no round, and nothing is asked of it here
        await model.stopRound?.value
        ListeningStore.clearBackup(id)
    }

    /// What happens to the person's account while the end is written.
    nonisolated enum Change: CaseIterable, Sendable { case none, signsOut, anotherPerson, anotherStock }

    @Test("a title whose end is written while another person signs in enters no history of theirs; without a change and after a sign-out it does",
          .needsAudio, arguments: Change.allCases)
    func anEndStaysOutOfTheNextHistory(change: Change) async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        // bearable, because the folder of the run goes with the run
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "end-history-\(UUID().uuidString)"
        let server = CutOffServer(file: file.path, position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        await model.reconcileWithServer()
        var person: String? = change == .anotherStock ? nil : "anna"
        let history = ListenHistory(database: OwnDatabase.make(), identity: { person })
        model.listenHistory = history
        server.holdsNextWrite = true
        let end = Task { await model.finishBook() }
        await server.untilHolding()
        switch change {
        case .none: break
        case .signsOut: person = nil
        case .anotherPerson: person = "ben"
        case .anotherStock: ListeningStore.replaceForNewOwner(with: nil, where: { _ in true })
        }
        server.release()
        await end.value
        let stays = change == .none || change == .signsOut
        #expect(history.entries.isEmpty != stays, "entered: \(history.entries.keys.sorted())")
        model.stop()
        // may be nil: a stop of a silent player keeps no round, and nothing is asked of it here
        await model.stopRound?.value
        ListeningStore.clearBackup(id)
    }

    /// A write that fails, and where the title stands by then.
    nonisolated struct Failing: Sendable {
        let written: Double, now: Double, finished: Bool
        static let cases = [Failing(written: 60, now: 5, finished: false), Failing(written: 60, now: 60, finished: true),
                            Failing(written: 20, now: 60, finished: true), Failing(written: 20, now: 25, finished: false)]
    }

    @Test("a stand that waits after its write failed names the place of now and whether that place is the end",
          .needsAudio, arguments: Failing.cases)
    func whatWaitsIsOfOneMoment(_ failing: Failing) async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        // bearable, because the folder of the run goes with the run
        defer { try? FileManager.default.removeItem(at: file) }
        try await asksWhatWaits(after: failing, file: file.path, plays: true)
    }

    @Test("the same of a title that never plays: the stand that waits names the place of now and whether that is the end", .heldTrack, arguments: Failing.cases)
    func whatWaitsIsOfOneMomentInSilence(_ failing: Failing) async throws {
        try await asksWhatWaits(after: failing, file: try HeldTrack.address(), plays: false)
    }

    private func asksWhatWaits(after failing: Failing, file: String, plays: Bool) async throws {
        let id = "li_moment-\(UUID().uuidString)"
        let server = CutOffServer(file: file, position: 5)
        let queue = SyncQueue(storage: SyncQueueRowStorage(database: OwnDatabase.make()))
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { if !model.isStopped { model.stop() } }
        model.syncQueue = queue
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        // The place without its engine.
        if !plays { model.player = nil }
        await model.reconcileWithServer()
        model.isPlaying = true
        model.currentTime = failing.written
        server.holdsNextWrite = true
        let round = Task { await model.syncProgress(failing.written == 60 ? .bookEnd : .pause) }
        await server.untilHolding()
        model.currentTime = failing.now
        server.refuses = true
        server.release()
        await round.value
        let waiting = try #require(queue.pendingUpdate(itemId: id), "the stand waits nowhere")
        #expect(waiting.currentTime == failing.now)
        #expect(waiting.isFinished == failing.finished, "\(waiting.currentTime) s, finished: \(waiting.isFinished)")
        model.stop()
        // may be nil: a stop of a silent player keeps no round, and nothing is asked of it here
        await model.stopRound?.value
        ListeningStore.clearBackup(id)
    }
}
#endif
