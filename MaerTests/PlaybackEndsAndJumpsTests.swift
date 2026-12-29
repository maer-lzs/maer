// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AVFoundation
import Foundation
import Testing
@testable import Maer

/// The edges of playback: a jump that cannot be built, a play after the end,
/// a title that was left while it loaded or ended, chapters of one book one
/// after another, and a begun episode started from a folder.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(3)))
struct PlaybackEndsAndJumpsTests {
    /// A source of a witness's own. A track path that starts with `net/` is
    /// a stream at `port` with a sign-in, every other one is a file.
    final class PlainSource: AudioProvider {
        var tracks: [(path: String, seconds: Double)]
        var chapters: [ABSChapter]?
        var port: UInt16 = 9
        /// Whether it can name the address of a track now.
        var namesAddresses = true
        private(set) var written: [Double] = []
        init(tracks: [(path: String, seconds: Double)], chapters: [ABSChapter]? = nil) {
            self.tracks = tracks
            self.chapters = chapters
        }
        var providerId: String { "plain" }
        var keepsMarksOnDevice: Bool { true }
        var capabilities: ProviderCapabilities { [] }
        var streamAuthHeaders: [String: String] { ["Authorization": "Bearer witness"] }
        var isAvailable: Bool { true }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
            var start = 0.0
            var parts: [ABSAudioTrack] = []
            for (index, track) in tracks.enumerated() {
                parts.append(ABSAudioTrack(index: index, startOffset: start, duration: track.seconds,
                                           contentUrl: track.path, metadata: nil))
                start += track.seconds
            }
            return LibraryItemDetail(
                id: itemId,
                media: LibraryItemMedia(metadata: nil, duration: start, chapters: chapters, tracks: parts),
                userMediaProgress: nil)
        }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? {
            guard namesAddresses else { return nil }
            return contentPath.hasPrefix("net/") ? URL(string: "http://127.0.0.1:\(port)/\(contentPath)") : URL(fileURLWithPath: contentPath)
        }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {
            written.append(currentTime)
        }
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    private static func model(_ source: PlainSource, id: String) async throws -> PlayerViewModel {
        let model = PlayerViewModel(provider: source, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await source.fetchItemDetail(itemId: id))
        // The answer that lets this start write its stands.
        await model.reconcileWithServer()
        model.player?.volume = 0
        return model
    }

    private static func title(_ id: String) -> LibraryItem {
        LibraryItem(id: id, media: LibraryItemMedia(metadata: nil, duration: 60, chapters: nil, tracks: nil), addedAt: nil)
    }

    private func waitFor(_ condition: () -> Bool, seconds: Double = 15) async {
        await GateHeader.until(condition, seconds: seconds)
    }

    // MARK: A jump that cannot be built

    @Test("a jump whose stream cannot be asked moves neither the place nor the stand, says so, and goes there once the server answers", .needsAudio)
    func aJumpThatCannotBeBuilt() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let host = try HeaderRedirectMeasureTests.RecordingHost(body: try Data(contentsOf: file), contentType: "audio/x-caf")
        try await host.start()
        defer { host.stop() }
        let id = "jump-refused-\(UUID().uuidString)"
        let source = PlainSource(tracks: [(file.path, 60), ("net/second.caf", 60)])
        let model = try await Self.model(source, id: id)
        defer { model.stop(); ListeningStore.clearBackup(id) }
        await model._testPlansSettled()
        await model.seek(to: 10)
        try #require(model.currentTime == 10 && source.written.last == 10, "the precondition: a jump inside the file lands")
        await model.seek(to: 70)
        #expect(model.currentTime == 10, "the place moved to \(model.currentTime)")
        #expect(source.written.last == 10, "the stand moved: \(source.written)")
        #expect(model.sourceHint?.kind == .cannotPlay, "nothing said it: \(String(describing: model.sourceHint))")
        model.play()
        await waitFor { model.currentTime > 10.5 }
        #expect(model.currentTime > 10.5 && model.currentTime < 40, "what played no longer runs its clock: \(model.currentTime)")
        source.port = host.port
        await model.seek(to: 70)
        #expect(model.currentTime >= 70, "with an answer the jump does not go there: \(model.currentTime)")
        #expect((model.player?.currentItem?.asset as? AVURLAsset)?.url.lastPathComponent == "second.caf")
    }

    // MARK: A play after the end

    @Test("a play after the end sounds from the beginning, and from the place chosen after it", .needsAudio)
    func aPlayAfterTheEnd() async throws {
        let file = try TickWorkTests().tone(seconds: 3)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "after-end-\(UUID().uuidString)"
        let model = try await Self.model(PlainSource(tracks: [(file.path, 3)]), id: id)
        defer { model.stop(); ListeningStore.clearBackup(id) }
        func heardToTheEnd() async throws {
            await waitFor { model.isFinished && !model.isPlaying && model.player?.currentItem == nil }
            try #require(model.isFinished && model.player?.currentItem == nil, "the precondition: the title played to its end")
        }
        model.play()
        try await heardToTheEnd()
        model.play()
        await waitFor { (model.player?.currentTime().seconds ?? 0) > 0.3 && model.currentTime < 3 }
        #expect(model.isPlaying && model.player?.currentItem != nil, "says it plays and holds nothing to play")
        #expect(model.currentTime < 3 && !model.isFinished, "stands at \(model.currentTime)")
        try await heardToTheEnd()
        await model.seek(to: 1.5)
        #expect(model.player?.currentItem != nil, "the chosen place has nothing to play")
        model.play()
        await waitFor { (model.player?.currentTime().seconds ?? 0) > 1.7 }
        #expect((model.player?.currentTime().seconds ?? 0) > 1.4, "it did not play from the chosen place")
    }

    @Test("a play after a pause in the middle goes on with the item it had", .needsAudio)
    func aPlayInTheMiddleBuildsNothing() async throws {
        let file = try TickWorkTests().tone(seconds: 30)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "middle-\(UUID().uuidString)"
        let model = try await Self.model(PlainSource(tracks: [(file.path, 30)]), id: id)
        defer { model.stop(); ListeningStore.clearBackup(id) }
        model.play()
        await waitFor { model.currentTime > 0.5 }
        let item = try #require(model.player?.currentItem)
        model.pause()
        model.play()
        #expect(model.player?.currentItem === item)
    }

    // MARK: A title that was left

    @Test("a title left while its end is written starts nothing after it; one that was not left does", .needsAudio, arguments: [true, false])
    func theEndOfALeftTitle(left: Bool) async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "left-end-\(UUID().uuidString)"
        let server = HaltStandTests.Server(file: file.path, position: 55)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        var ended: [String] = []
        model.onBookFinished = { ended.append($0) }
        server.holdsNextWrite = true
        let end = Task { await model.finishBook() }
        await server.untilHolding()
        if left { model.stop() }
        server.release()
        await end.value
        #expect(ended == (left ? [] : [id]), "\(ended)")
        model.stop()
        ListeningStore.clearBackup(id)
    }

    // MARK: The history at an end

    @Test("a song heard to its end between two saves enters the history when the next one begins; a jump out of it does not enter it",
          .needsAudio, arguments: [false, true])
    func aSongInTheMiddleEnters(jumpsOut: Bool) async throws {
        let first = try TickWorkTests().tone(seconds: 12), second = try TickWorkTests().tone(seconds: 40)
        defer { for file in [first, second] { try? FileManager.default.removeItem(at: file) } }
        let id = FreeCatalog.jamendoPrefix + UUID().uuidString
        let model = try await Self.model(PlainSource(tracks: [(first.path, 12), (second.path, 40)]), id: id)
        defer { model.stop(); ListeningStore.clearBackup(id) }
        let history = ListenHistory(database: OwnDatabase.make(), identity: { nil })
        model.listenHistory = history
        // No save comes in between.
        model.localSaveSeconds = .infinity
        await model.seek(to: 5)
        model.play()
        await waitFor { model.currentTime > 5.5 }
        if jumpsOut { await model.seek(to: 13) }
        await waitFor({ model.placeTrackIndex == 1 && model.currentTime > 14 }, seconds: 30)
        try #require(model.placeTrackIndex == 1 && model.currentTime > 14, "the precondition: the second song plays")
        let song = CatalogSongID.make(album: id, index: 0)
        #expect(Array(history.entries.keys) == (jumpsOut ? [] : [song]), "entered: \(history.entries.keys.sorted())")
    }

    @Test("a title whose account changes while its end is written does not enter the history of the next account",
          .needsAudio, arguments: ["account-end-", "jf:song:"], [true, false])
    func anEndOfTheAccountBefore(prefix: String, changes: Bool) async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = prefix + UUID().uuidString
        let server = HaltStandTests.Server(file: file.path, position: 5)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        model.musicAccount = { _ in .init(address: "https://music.example", user: "anna") }
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        await model.reconcileWithServer()
        defer { model.stop(); ListeningStore.clearBackup(id) }
        let history = ListenHistory(database: OwnDatabase.make(), identity: { nil })
        model.listenHistory = history
        server.holdsNextWrite = true
        let end = Task { await model.finishBook() }
        await server.untilHolding()
        if changes {
            if model.isMusicItem {
                model.musicAccount = { _ in .init(address: "https://music.example", user: "ben") }
            } else {
                model.accountReplaced = true
            }
        }
        model.stop()
        server.release()
        await end.value
        #expect(history.entries.isEmpty == changes, "entered: \(history.entries.keys.sorted())")
    }

    @Test("a title overtaken while it still loads takes neither the lock screen nor the keys from the one opened after it", .needsAudio)
    func anOvertakenLoadStaysSilent() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let slow = try HeaderRedirectMeasureTests.RecordingHost(body: try HeaderRedirectMeasureTests.tone(),
                                                                contentType: "audio/x-caf", delay: 4)
        try await slow.start()
        defer { slow.stop() }
        let first = "overtaken-\(UUID().uuidString)", second = "after-\(UUID().uuidString)"
        let waiting = PlainSource(tracks: [("net/slow.caf", 1)])
        waiting.port = slow.port
        let quick = PlainSource(tracks: [(file.path, 60)])
        let coordinator = CoordinatorRig.make(provider: quick)
        coordinator.route = { $0 == first ? waiting : quick }
        defer { coordinator.viewModel?.stop() }
        try await Reachability.$assumed.withValue(true) {
            let overtaken = Task { await coordinator.open(item: Self.title(first), autoplay: false) }
            await waitFor { !slow.recorded.isEmpty }
            try #require(!slow.recorded.isEmpty && coordinator.viewModel == nil, "the precondition: the first title still loads")
            await coordinator.open(item: Self.title(second), autoplay: false)
            let running = try #require(coordinator.viewModel)
            await overtaken.value
            #expect(coordinator.viewModel === running && running.item?.id == second)
            #expect(PlayerViewModel.nowPlayingWriter == ObjectIdentifier(running), "the title that was left wrote the lock screen last")
        }
    }

    // MARK: Chapters of one book in Up Next

    @Test("two chapters of one book in Up Next play one after the other, and the title behind them waits", .needsAudio)
    func twoChaptersOfOneBook() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let book = "li_chapters-\(UUID().uuidString)"
        let source = PlainSource(tracks: [(file.path, 60)], chapters: [
            ABSChapter(id: 0, start: 0, end: 30, title: "One"), ABSChapter(id: 1, start: 30, end: 60, title: "Two"),
        ])
        let one = ItemNamespace.chapterEntryId(bookId: book, startMs: 0)
        let two = ItemNamespace.chapterEntryId(bookId: book, startMs: 30_000)
        let behind = "behind-\(UUID().uuidString)"
        let coordinator = CoordinatorRig.make(provider: source)
        coordinator.route = { _ in source }
        coordinator.known = { Self.title($0) }
        coordinator.resolveBook = { Self.title($0) }
        for id in [one, two, behind] { coordinator.orders.playLast(id) }
        defer {
            for id in [one, two, behind] { coordinator.orders.remove(id) }
            coordinator.viewModel?.stop()
            ListeningStore.clearBackup(book)
        }
        try await Reachability.$assumed.withValue(true) {
            await coordinator.open(item: Self.title(one))
            let model = try #require(coordinator.viewModel)
            try #require(coordinator.orders.running == one, "the precondition: the first chapter runs as an entry")
            // The clock reaches the end of the chapter.
            model.currentTime = 30.1
            // The way there is over within a moment; what it leaves is waited for.
            await waitFor { coordinator.orders.running == two && !coordinator.isAdvancing }
        }
        #expect(coordinator.orders.running == two, "the second chapter does not run: \(coordinator.orders.running ?? "nothing")")
        #expect(coordinator.orders.contains(two), "the running chapter left Up Next")
        #expect(coordinator.activeItem?.id == book, "the title behind cut the chapter off: \(coordinator.activeItem?.id ?? "-")")
        #expect(!coordinator.orders.contains(one) && coordinator.orders.contains(behind))
    }

    // MARK: A folder of unheard episodes

    @Test("a begun episode at the head of a folder of all unheard goes on where it stands", .needsAudio)
    func aBegunEpisodeGoesOn() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let begun = "begun-\(UUID().uuidString)", fresh = "fresh-\(UUID().uuidString)"
        ListeningStore.record(begun, position: 25, duration: 60, atMs: Date().timeIntervalSince1970 * 1000 - 60_000)
        let source = PlainSource(tracks: [(file.path, 60)])
        let coordinator = CoordinatorRig.make(provider: source)
        coordinator.route = { _ in source }
        defer {
            coordinator.viewModel?.stop()
            for id in [begun, fresh] { ListeningStore.clearBackup(id) }
        }
        await Reachability.$assumed.withValue(true) {
            await RoutinePlayback.playUnheard([Self.title(begun), Self.title(fresh)], name: "Folder", shuffled: false, on: coordinator)
        }
        #expect(coordinator.activeItem?.id == begun)
        #expect((coordinator.viewModel?.currentTime ?? 0) >= 24, "it began at \(coordinator.viewModel?.currentTime ?? -1)")
        #expect(!source.written.contains { $0 < 24 }, "its stand was set back: \(source.written)")
    }

    // MARK: A feed episode its server took

    @Test("what is heard after the handover to the server episode goes there too, in the same player", .needsAudio)
    func theServerEpisodeFollows() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let feed = "rss:follow:\(UUID().uuidString)", server = "abspod:follow:\(UUID().uuidString)"
        let model = try await Self.model(PlainSource(tracks: [(file.path, 60)]), id: feed)
        let save = model.serverSave
        var pushed: [(id: String, position: Double)] = []
        save.push = { id, position, _, _ in pushed.append((id, position)) }
        defer {
            save.push = nil
            model.stop()
            for id in [feed, server] { ListeningStore.clearBackup(id) }
        }
        model.play()
        await model.seek(to: 20)
        await save.migrateProgress(from: feed, to: server, duration: 60)
        try #require(pushed.first?.id == server, "the precondition: the handover sent the stand")
        let item = model.player?.currentItem
        await model.seek(to: 40)
        model.pause()
        await waitFor { (pushed.last?.position ?? 0) >= 40 }
        #expect(pushed.last?.id == server && (pushed.last?.position ?? 0) >= 40, "the server episode stands at \(pushed.last?.position ?? -1)")
        #expect((ListeningStore.position(server) ?? 0) >= 40, "the device keeps the old stand of the server episode")
        #expect(model.player?.currentItem === item, "the player was built anew")
        // A newer stand of the server episode, heard elsewhere, stays.
        ListeningStore.record(server, position: 55, duration: 60, atMs: Date().timeIntervalSince1970 * 1000 + 60_000)
        let before = pushed.count
        model.serverSave.standWritten(itemId: feed, duration: 60)
        let taken = try #require(model.serverSave.following, "the stand was not taken up")
        await taken.value
        #expect(pushed.count == before && ListeningStore.position(server) == 55, "an older stand went over the newer one")
    }

    // MARK: The mark of the book page

    @Test("the book page's own mark holds until a newer progress speaks: after a new beginning the page shows it, and a tap marks, never unmarks")
    func theOwnMarkGivesWay() {
        func progress(_ fraction: Double, _ at: Double, finished: Bool = false) -> BookProgress {
            BookProgress(fraction: fraction, isFinished: finished, lastUpdate: at, currentTime: fraction * 100)
        }
        let mark = BookFinishMark.OnPage(finished: true, over: progress(1, 2_000, finished: true))
        #expect(mark.holds(for: progress(1, 2_000, finished: true)) == true)
        #expect(mark.holds(for: progress(0.4, 1_000)) == true, "an older answer took the mark back")
        let begun = progress(0.05, 3_000)
        #expect(mark.holds(for: begun) == nil, "the mark still covers the new beginning")
        #expect(ProgressMark.markGesture(atTrueEnd: mark.holds(for: begun) ?? begun.atTrueEnd).marksPlayed,
                "the next tap takes the new stand back")
        #expect(BookFinishMark.OnPage(finished: true, over: nil).holds(for: nil) == true)
    }

    @Test("the book page asks its mark against its progress, for the badge and for the button", .needsTheSources)
    func thePageAsksTheMark() throws {
        let page = try FetchAnswerTests.squeezedSource("Sources/Views/BookDetailScreen.swift")
        #expect(page.components(separatedBy: "ownMark?.holds(for: progress)").count - 1 == 2, "the page overrides a newer progress")
        #expect(page.contains("ownMark = BookFinishMark.OnPage(finished: target, over: currentProgress)"))
    }

    // MARK: The age of a claim

    @Test("a claim that stood there before the app started is as old as its stamp; one that follows it counts from its arrival, whatever the other clock says")
    func theAgeOfAClaimSurvivesARestart() {
        let carrier = ClaimCarrierTests.RecordingCarrier()
        var clock: Double = 1_000_000_000
        carrier.held = [PlaybackClaim(deviceId: "dev-b", itemId: "rss:f:ep", t: clock - 3 * 86_400_000, position: 300)]
        let sync = PlaybackClaimSync(carrier: carrier, deviceId: { "dev-a" }, deviceName: { "iPhone" }, now: { clock })
        func start(_ claim: PlaybackClaim) -> Double? {
            PlaybackClaimRules.takeoverPosition(claim: claim, itemId: "rss:f:ep", ownDeviceId: "dev-a", nowMs: clock,
                                                receivedMs: sync.arrivalMs(of: claim))
        }
        sync.poll()
        #expect(start(carrier.held[0]) == nil, "a claim three days old starts the title")
        clock += 10_000
        carrier.held = [PlaybackClaim(deviceId: "dev-b", itemId: "rss:f:ep", t: clock - 20 * 60_000, position: 420)]
        sync.poll()
        #expect(start(carrier.held[0]) == 420, "a claim that just arrived from a clock behind counts as old")
    }
}
#endif
