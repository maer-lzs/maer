// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Combine
@testable import Maer

/// A played mark that comes from elsewhere takes the title out of Up Next,
/// and only the change counts: the rule, the listen log that carries the
/// stand carriers and gpodder, the twins, and the fence over every caller.
@MainActor
@Suite(.serialized)
struct HeardElsewhereTests {
    private static func progress(_ fraction: Double, finished: Bool = false) -> BookProgress {
        BookProgress(fraction: fraction, isFinished: finished, lastUpdate: 1_000)
    }

    @Test("the rule as a table: only the change to played counts, a title without a prior answer does not")
    func theRuleAsATable() {
        #expect(HeardElsewhere.became(wasPlayed: false, isPlayed: true))
        #expect(!HeardElsewhere.became(wasPlayed: true, isPlayed: true), "played before and after: no change")
        #expect(!HeardElsewhere.became(wasPlayed: false, isPlayed: false))
        #expect(!HeardElsewhere.became(wasPlayed: true, isPlayed: false))
        #expect(HeardElsewhere.isPlayed([600, 1_000, 600], duration: 600, tail: 60))
        #expect(!HeardElsewhere.isPlayed([100, 1_000, 600], duration: 600, tail: 60))
        #expect(!HeardElsewhere.isPlayed(nil, duration: 600, tail: 60), "no entry is not played")
        let before = ["a": Self.progress(0.5), "b": Self.progress(1, finished: true), "c": Self.progress(0.2)]
        let after = ["a": Self.progress(1, finished: true), "b": Self.progress(1, finished: true),
                     "c": Self.progress(0.3), "d": Self.progress(1, finished: true)]
        #expect(HeardElsewhere.newlyFinished(before: before, after: after) == ["a"],
                "b was finished before, c is not, d has no answer before")
    }

    @Test("a title the answer before does not name asks the set kept from an earlier run")
    func theKeptSetFillsTheGap() {
        let before = ["b": Self.progress(0.5), "c": Self.progress(1, finished: true)]
        let after = ["a": Self.progress(1, finished: true), "b": Self.progress(1, finished: true),
                     "c": Self.progress(1, finished: true), "d": Self.progress(1, finished: true),
                     "e": Self.progress(0.4)]
        #expect(HeardElsewhere.newlyFinished(before: before, after: after, held: ["a", "c"]) == ["a", "b"],
                "a was held unfinished, b changed in this run, c was finished in this run, d was held by nobody")
        #expect(HeardElsewhere.newlyFinished(before: [:], after: after) == [], "without a kept set the first answer is no change")
        #expect(HeardElsewhere.unfinished(after) == ["e"])
    }

    @Test("after a cold start a book and an episode finished elsewhere meanwhile leave Up Next; the first answer ever brings nothing")
    func aColdStartComparesWithTheKeptSet() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("held-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("maer.sqlite").path
        for kind in [HeldUnfinished.Kind.books, .absEpisodes] {
            let first = HeldUnfinished(database: MaerDatabase(path: path), kind: kind)
            #expect(first.adopt(before: [:], after: ["a": Self.progress(0.5), "b": Self.progress(1, finished: true)]) == [],
                    "the first answer ever took something out")
            await first.awaitPendingWrites()
            // A new start: the progress of the run is gone, the kept set is not.
            let next = HeldUnfinished(database: MaerDatabase(path: path), kind: kind)
            #expect(next.held == ["a"], "the set did not survive the start: \(next.held)")
            #expect(next.adopt(before: [:], after: ["a": Self.progress(1, finished: true), "b": Self.progress(1, finished: true)]) == ["a"],
                    "a title finished while the app was closed stayed")
            await next.awaitPendingWrites()
            #expect(HeldUnfinished(database: MaerDatabase(path: path), kind: kind).held.isEmpty,
                    "an answer with nothing unfinished left the old set behind")
        }
    }

    @Test("a server that leaves the device takes its kept set along: the next account's first answer takes nothing out")
    func aLeavingServerForgetsItsKeptSet() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("held-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("maer.sqlite").path
        let held = HeldUnfinished(database: MaerDatabase(path: path), kind: .books)
        _ = held.adopt(before: [:], after: ["a": Self.progress(0.5)])
        await held.awaitPendingWrites()
        try #require(HeldUnfinished(database: MaerDatabase(path: path), kind: .books).held == ["a"], "the precondition: the set is kept")
        held.forget()
        await held.awaitPendingWrites()
        let next = HeldUnfinished(database: MaerDatabase(path: path), kind: .books)
        #expect(next.held.isEmpty, "the set of the server that left survived: \(next.held)")
        #expect(next.adopt(before: [:], after: ["a": Self.progress(1, finished: true)]) == [],
                "the next account's first answer compared with the former server's set")
    }

    @Test("the library's first server answer after a start takes out a book finished elsewhere, by the set kept from the run before")
    func theLibrarysFirstAnswerAsksTheKeptSet() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("held-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("maer.sqlite").path
        let run = UUID().uuidString.prefix(8)
        let book = "held-book-\(run)", other = "held-other-\(run)"
        let before = HeldUnfinished(database: MaerDatabase(path: path), kind: .books)
        _ = before.adopt(before: [:], after: [book: Self.progress(0.5)])
        await before.awaitPendingWrites()
        let queue = PlayQueue(isPlayable: { _ in true })
        queue.playLast(book)
        queue.playLast(other)
        let model = LibraryViewModel(provider: ABSServerSwitchTests.Server(books: []), database: OwnDatabase.make(), upNext: queue,
                                     heldUnfinished: HeldUnfinished(database: MaerDatabase(path: path), kind: .books))
        model.noteServerAnswer([book: Self.progress(1, finished: true), other: Self.progress(1, finished: true)])
        #expect(!queue.contains(book), "a book finished while the app was closed stayed in Up Next")
        #expect(queue.contains(other), "a book no answer held unfinished was taken out")
    }

    /// A library with one book in Up Next, and the set an earlier run kept.
    private struct OwnLibrary {
        static let book = "held-book"
        static let started = [book: HeardElsewhereTests.progress(0.5)]
        static let finished = [book: HeardElsewhereTests.progress(1, finished: true)]
        let provider = MockProvider()
        let queue = PlayQueue(isPlayable: { _ in true })
        let held: HeldUnfinished
        let model: LibraryViewModel

        init(_ database: MaerDatabase) {
            held = HeldUnfinished(database: database, kind: .books)
            provider.items = [ABSServerSwitchTests.Server.book(Self.book)]
            model = LibraryViewModel(provider: provider, database: database, upNext: queue, heldUnfinished: held)
            queue.playLast(Self.book)
        }
    }

    @Test("each answer of the server is compared with the one before it, from a load as from a refresh", .ownStores, arguments: [false, true])
    func everyAnswerIsTheNextBaseline(byRefresh: Bool) async {
        let own = OwnLibrary(OwnDatabase.make())
        own.provider.progress = OwnLibrary.started
        await own.model.loadLibrary()
        #expect(own.queue.contains(OwnLibrary.book), "the first answer took a started book out")
        #expect(own.held.held == [OwnLibrary.book], "the answer did not move the kept set")
        own.provider.progress = OwnLibrary.finished
        if byRefresh { await own.model.refreshProgress() } else { await own.model.loadLibrary() }
        #expect(!own.queue.contains(OwnLibrary.book), "a book finished elsewhere stayed in Up Next")
        #expect(own.held.held.isEmpty)
    }

    @Test("a load whose progress did not arrive is no answer: the kept set stands", .ownStores)
    func aFailedReadIsNoAnswer() async {
        let own = OwnLibrary(OwnDatabase.make())
        _ = own.held.adopt(before: [:], after: OwnLibrary.started)
        own.provider.failProgress = true
        await own.model.loadLibrary()
        #expect(own.model.entries.contains { $0.id == OwnLibrary.book }, "the precondition: the load brought the book")
        #expect(own.held.held == [OwnLibrary.book], "a failed read emptied the kept set")
        own.provider.failProgress = false
        own.provider.progress = OwnLibrary.finished
        await own.model.refreshProgress()
        #expect(!own.queue.contains(OwnLibrary.book), "the first real answer had nothing to compare with")
    }

    /// The disk cache knows no account: what it shows is no answer.
    @Test("the library shown from the disk cache is no baseline and moves no kept set", .ownStores)
    func theCacheIsNoBaseline() async throws {
        let database = OwnDatabase.make()
        let rows = try await LibraryRowStore(connection: try database.connection())
        _ = try await rows.replaceAll(LibraryDiskCache(items: [ABSServerSwitchTests.Server.book(OwnLibrary.book)],
                                                       progress: OwnLibrary.started))
        let own = OwnLibrary(database)
        await own.model.showCachedLibraryIfAvailable()
        #expect(own.model.entries.first { $0.id == OwnLibrary.book }?.progress?.fraction == 0.5,
                "the precondition: the cache showed the started book")
        #expect(own.held.held.isEmpty, "the cached render moved the kept set")
        own.model.noteServerAnswer(OwnLibrary.finished)
        #expect(own.queue.contains(OwnLibrary.book), "the first answer compared with what the cache laid down")
    }

    @Test("a book finished on this device and put back stays when the server's answer says the same", .ownStores)
    func aLocalWriteIsTheBaseline() async {
        let own = OwnLibrary(OwnDatabase.make())
        own.provider.progress = OwnLibrary.started
        await own.model.loadLibrary()
        own.model.noteLocalProgress(itemId: OwnLibrary.book, currentTime: 1_000, duration: 1_000, isFinished: true)
        own.model.noteServerAnswer(OwnLibrary.finished)
        #expect(own.queue.contains(OwnLibrary.book), "the server's echo of this device's mark took the book out")
    }

    @Test("a left server's answer is no baseline for the next one", .ownStores)
    func aLeftServersAnswerIsNoBaseline() async {
        let own = OwnLibrary(OwnDatabase.make())
        own.provider.progress = OwnLibrary.started
        await own.model.loadLibrary()
        own.model.forgetHeldUnfinished()
        own.model.noteServerAnswer(OwnLibrary.finished)
        #expect(own.queue.contains(OwnLibrary.book), "the next server's first answer compared with the former server's")
    }

    @Test("an episode finished on the server leaves Up Next; after the server left, the next one's first answer takes nothing out",
          .ownStores, arguments: [false, true])
    func theEpisodesOfALeftServerAreNoBaseline(serverLeft: Bool) async throws {
        func answer(_ fraction: Double, finished: Bool) -> LoopbackServer.Reply {
            .answer(.json(#"{"mediaProgress":[{"libraryItemId":"s","episodeId":"e","progress":\#(fraction),"isFinished":\#(finished),"lastUpdate":1}]}"#))
        }
        let started = answer(0.5, finished: false), done = answer(1, finished: true)
        let server = try await LoopbackServer.start { _ in started }
        defer { server.stop() }
        let database = OwnDatabase.make()
        let queue = PlayQueue(isPlayable: { _ in true })
        queue.playLast("abspod:s:e")
        let provider = ABSPodcastProvider(upNext: queue, known: ABSKnownEpisodes(database: database),
                                          heldUnfinished: HeldUnfinished(database: database, kind: .absEpisodes),
                                          server: APIClient(baseURL: server.url(), token: "t"))
        await provider.refreshProgress()
        #expect(provider.episodeProgress["abspod:s:e"]?.fraction == 0.5, "the precondition: the first answer arrived")
        if serverLeft { provider.forgetServerSets() }
        server.reply { _ in done }
        await provider.refreshProgress()
        #expect(provider.episodeProgress["abspod:s:e"]?.isFinished == true, "the precondition: the second answer arrived")
        #expect(queue.contains("abspod:s:e") == serverLeft)
    }

    @Test("the first answer after a start takes out an episode finished elsewhere, by the set kept from the run before", .ownStores)
    func theEpisodesFirstAnswerAsksTheKeptSet() async throws {
        let server = try await LoopbackServer.start { _ in
            .answer(.json(#"{"mediaProgress":[{"libraryItemId":"s","episodeId":"e","progress":1,"isFinished":true,"lastUpdate":1},{"libraryItemId":"s","episodeId":"f","progress":1,"isFinished":true,"lastUpdate":1}]}"#))
        }
        defer { server.stop() }
        let database = OwnDatabase.make()
        let before = HeldUnfinished(database: database, kind: .absEpisodes)
        _ = before.adopt(before: [:], after: ["abspod:s:e": Self.progress(0.5)])
        await before.awaitPendingWrites()
        let queue = PlayQueue(isPlayable: { _ in true })
        queue.playLast("abspod:s:e")
        queue.playLast("abspod:s:f")
        let provider = ABSPodcastProvider(upNext: queue, known: ABSKnownEpisodes(database: database),
                                          heldUnfinished: HeldUnfinished(database: database, kind: .absEpisodes),
                                          server: APIClient(baseURL: server.url(), token: "t"))
        await provider.refreshProgress()
        #expect(provider.episodeProgress["abspod:s:e"]?.isFinished == true, "the precondition: the answer arrived")
        #expect(!queue.contains("abspod:s:e"), "an episode finished while the app was closed stayed in Up Next")
        #expect(queue.contains("abspod:s:f"), "an episode no answer held unfinished was taken out")
    }

    private static func log(in folder: URL, queue: PlayQueue) -> PodcastListenLog {
        PodcastListenLog(database: MaerDatabase(path: folder.appendingPathComponent("maer.sqlite").path), upNext: queue)
    }

    @Test("a sync that marks an episode played takes it out of Up Next; one already played stays if the sync does not change its mark", .ownStores)
    func onlyTheChangeTakesItOut() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("heard-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let became = "rss:heard:became", kept = "rss:heard:kept"
        let queue = PlayQueue()
        queue.playLast(became)
        queue.playLast(kept)
        let log = Self.log(in: folder, queue: queue)
        let now = Date().timeIntervalSince1970 * 1000
        // What the carrier wrote: both played now.
        ListeningStore.store(became, entry: [600, now, 600])
        ListeningStore.store(kept, entry: [600, now, 600])
        log.noteReconciled(guids: [became, kept],
                           before: [became: [100, now - 60_000, 600], kept: [600, now - 60_000, 600]])
        #expect(!queue.contains(became), "an episode that became played stayed in Up Next")
        #expect(queue.contains(kept), "an episode played before, put back on purpose, was taken out again")
    }

    @Test("gpodder brings many ids in one sync: the queue is written once", .ownStores)
    func aWholeHistoryWritesTheQueueOnce() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("heard-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ids = (0..<450).map { "rss:heard:\($0)" }
        defer { try? FileManager.default.removeItem(at: folder) }
        let queue = PlayQueue()
        for id in ids { queue.playLast(id) }
        let log = Self.log(in: folder, queue: queue)
        let now = Date().timeIntervalSince1970 * 1000
        for id in ids { ListeningStore.store(id, entry: [600, now, 600]) }
        var changes = 0
        let watch = queue.$ids.dropFirst().sink { _ in changes += 1 }
        defer { watch.cancel() }
        await log.noteReconciled(batched: ids, before: [:])
        #expect(queue.isEmpty, "\(queue.ids.count) episodes stayed")
        #expect(changes == 1, "the queue was written \(changes) times for one round")
    }

    @Test("a change of the account between two parts of a history ends it: the rest is noted for nobody, and the queue stays", .ownStores)
    func aHistoryEndsWithTheAccount() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let ids = (0..<450).map { "rss:heard:\($0)" }
        let queue = PlayQueue()
        for id in ids { queue.playLast(id) }
        let log = Self.log(in: folder.url, queue: queue)
        let now = Date().timeIntervalSince1970 * 1000
        for id in ids { ListeningStore.store(id, entry: [600, now, 600]) }
        var asked = 0
        await log.noteReconciled(batched: ids, before: [:]) {
            asked += 1
            return asked == 1
        }
        #expect(asked == 2, "asked \(asked) times")
        #expect(queue.ids.count == ids.count, "A's history emptied B's queue")
    }

    @Test("a played abspod episode takes its queued RSS twin along and the other way round")
    func aTwinLeavesWithIt() {
        let twins = ["abspod:s:e": "rss:k:g", "rss:k:g": "abspod:s:e",
                     "abspod:s:f": "rss:k:h", "rss:k:h": "abspod:s:f"]
        let queue = PlayQueue(equivalents: { id in [id] + (twins[id].map { [$0] } ?? []) })
        queue.playLast("rss:k:g")
        queue.playLast("abspod:s:f")
        queue.playLast("book-1")
        queue.markedPlayed(["abspod:s:e"])
        #expect(queue.ids == ["abspod:s:f", "book-1"], "the RSS twin stayed")
        queue.markedPlayed(["rss:k:h"])
        #expect(queue.ids == ["book-1"], "the abspod twin stayed")
    }
}
#endif
