// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import AVFoundation
import Foundation
import Testing
@testable import Maer

/// A chapter entry on its way through the coordinator: added to Up Next,
/// opened, left, played to its end, stopped and found again after a restart.
/// The book, its chapters and its detail are the case's own.
@MainActor
@Suite(.ownStores, .ownWidgetFiles)
struct ChapterEntryWayTests {
    /// A book of five chapters of 100 s over one silent file, no server
    /// behind it, that stands where the case puts it.
    final class ChapterBook: AudioProvider {
        let file: URL
        var stand: Double
        /// The book lies in two files, and the one from 300 s on has no
        /// address now.
        var losesItsSecondFile = false
        init(file: URL, stand: Double) {
            self.file = file
            self.stand = stand
        }
        static let chapters = ["One", "Two", "Three", "Four", "Five"].enumerated().map {
            ABSChapter(id: $0.offset, start: Double($0.offset) * 100, end: Double($0.offset + 1) * 100, title: $0.element)
        }
        static func detail(_ id: String, chapters: [ABSChapter] = ChapterBook.chapters, stand: Double = 0) -> LibraryItemDetail {
            LibraryItemDetail(
                id: id,
                media: LibraryItemMedia(metadata: nil, duration: 500, chapters: chapters,
                                        tracks: [ABSAudioTrack(index: 0, startOffset: 0, duration: 500, contentUrl: "book", metadata: nil)]),
                userMediaProgress: MediaProgress(currentTime: stand, duration: 500, progress: nil, isFinished: false, lastUpdate: nil))
        }
        var providerId: String { "chapter-book" }
        var keepsMarksOnDevice: Bool { true }
        var capabilities: ProviderCapabilities { [] }
        var streamAuthHeaders: [String: String] { [:] }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
            let detail = Self.detail(itemId, stand: stand)
            guard losesItsSecondFile else { return detail }
            let files = [("book", 0.0, 300.0), ("gone", 300.0, 200.0)].enumerated().map {
                ABSAudioTrack(index: $0.offset, startOffset: $0.element.1, duration: $0.element.2, contentUrl: $0.element.0, metadata: nil)
            }
            return LibraryItemDetail(id: itemId, media: LibraryItemMedia(metadata: nil, duration: 500, chapters: Self.chapters, tracks: files),
                                     userMediaProgress: detail.userMediaProgress)
        }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { contentPath == "gone" ? nil : file }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        /// Runs once inside the next write of a stand.
        var duringWrite: (@MainActor () async -> Void)?
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {
            let once = duringWrite
            duringWrite = nil
            await once?()
        }
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    /// What a case asks: the coordinator, its book and what was asked of it.
    @MainActor
    final class Rig {
        let folder: OwnFolder
        let bookId = "way-\(UUID().uuidString)"
        let coordinator: PlayerCoordinator
        let book: ChapterBook
        /// The ids the coordinator asked a title for (`known`).
        var asked: [String] = []
        /// The titles the advance finds; the book is none of them unless a
        /// case adds it.
        var titles: Set<String> = []
        /// The chapters and the stand the lists know, apart from the player.
        var listedStand: Double = 0

        /// `stand`: the book stands there and has its sound; without one the
        /// case opens nothing.
        init(stand: Double? = nil, listed: [ABSChapter]? = ChapterBook.chapters) throws {
            let folder = try OwnFolder()
            if stand != nil { try folder.write(SilentAudio.wav(seconds: 500), to: "book.wav") }
            let book = ChapterBook(file: folder.file("book.wav"), stand: stand ?? 0)
            let coordinator = CoordinatorRig.make(provider: book, notices: PlaybackNotices(ablage: Ablage(directory: folder.url)))
            self.folder = folder
            self.coordinator = coordinator
            self.book = book
            coordinator.isOnline = { true }
            // The mirror follows every bump of the one revision, outside the
            // stores of the case: there it finds no pointer to this book and
            // would take it down. With the stamps unknown it leaves it.
            coordinator.choiceStamps = { nil }
            coordinator.route = { _ in book }
            coordinator.resolveBook = { Self.title($0) }
            coordinator.known = { [weak self] id in
                self?.asked.append(id)
                return self?.titles.contains(id) == true ? Self.title(id) : nil
            }
            coordinator.chapterSource = BookChapterSource(
                playing: { [weak coordinator] in
                    guard let model = coordinator?.viewModel, let id = model.item?.id else { return nil }
                    return (id, model.chapters, model.currentTime)
                },
                listed: { id in
                    LibraryItem(id: id, media: LibraryItemMedia(metadata: nil, duration: 500, chapters: listed, tracks: nil), addedAt: nil)
                },
                listedPosition: { [weak self] _ in self?.listedStand },
                fetch: { ChapterBook.detail($0) }, changed: {})
        }

        static func title(_ id: String) -> LibraryItem {
            LibraryItem(id: id, media: LibraryItemMedia(metadata: nil, duration: 500, chapters: nil, tracks: nil), addedAt: nil)
        }

        func entry(_ chapter: Int, continues: Bool = false) -> String {
            ItemNamespace.chapterEntryId(bookId: bookId, startMs: chapter * 100_000, continues: continues)
        }

        /// Opens an entry as the queue does, without playing it and without
        /// noting it as the person's choice.
        func open(_ entryId: String) async throws -> PlayerViewModel {
            coordinator.orders.playLast(entryId)
            await Reachability.$assumed.withValue(true) {
                await coordinator.open(item: Self.title(entryId), autoplay: false, preservesContext: true, origin: .mirror)
            }
            let model = try #require(coordinator.viewModel, "the precondition: the book opened")
            try #require(coordinator.orders.running == entryId, "the open did not say which entry plays")
            return model
        }

        func end() {
            coordinator.viewModel?.stop()
            folder.remove()
        }
    }

    // MARK: - The open

    @Test("a chain opens at the chapter the book's stand holds, a single entry at its own; both wait in Up Next while they play, hidden")
    func theOpenPlaysTheChapterTheRuleNames() async throws {
        for (continues, starts) in [(true, 250.0), (false, 0.0)] {
            let rig = try Rig(stand: 250)
            defer { rig.end() }
            let entry = rig.entry(0, continues: continues)
            rig.coordinator.context.replace(ids: [entry, "rss:feed:later"], source: "List", whole: [])
            let model = try await rig.open(entry)
            #expect(model.item?.id == rig.bookId, "the entry opened something other than its book")
            #expect(model.currentTime == starts, "the entry (chain: \(continues)) started at \(model.currentTime)")
            #expect(model.playsChapterEntry)
            #expect(rig.coordinator.orders.ids == [entry], "the entry left Up Next at its start")
            #expect(rig.coordinator.orders.shownIds.isEmpty, "the entry that plays is offered as the next title")
            #expect(!rig.coordinator.context.ids.contains(entry), "the context still holds the entry that plays")
        }
    }

    @Test("a chapter whose file cannot be loaded says so and stays in Up Next, and the book does not sound at its old place")
    func aChapterThatCannotBeReachedStays() async throws {
        let rig = try Rig(stand: 50)
        defer { rig.end() }
        rig.book.losesItsSecondFile = true
        let entry = rig.entry(3)
        rig.coordinator.orders.playLast(entry)
        await Reachability.$assumed.withValue(true) {
            await rig.coordinator.open(item: Rig.title(entry), autoplay: true, preservesContext: true, origin: .mirror)
        }
        let model = try #require(rig.coordinator.viewModel, "the precondition: the book opened")
        #expect(!model.isPlaying && model.currentTime == 50, "it sounds: \(model.isPlaying), stands at \(model.currentTime)")
        #expect(!model.playsChapterEntry && rig.coordinator.orders.running == nil, "an entry nobody hears counts as running")
        #expect(rig.coordinator.orders.shownIds == [entry], "Up Next shows \(rig.coordinator.orders.shownIds)")
        #expect(model.sourceHint?.kind == .cannotPlay, "nothing says why it does not play")
    }

    @Test("a title opened while the entry's stand is written owns the session: the entry does not count as running")
    func anOvertakenEntryDoesNotRun() async throws {
        let rig = try Rig(stand: 0)
        defer { rig.end() }
        let entry = rig.entry(1), other = "other-\(UUID().uuidString)"
        let coordinator = rig.coordinator
        coordinator.orders.playLast(entry)
        rig.book.duringWrite = {
            await coordinator.open(item: Rig.title(other), autoplay: false, preservesContext: true, origin: .mirror)
        }
        await Reachability.$assumed.withValue(true) {
            await coordinator.open(item: Rig.title(entry), autoplay: false, preservesContext: true, origin: .mirror)
        }
        try #require(coordinator.activeItem?.id == other, "the precondition: the other title took over during the write")
        #expect(coordinator.orders.running == nil, "an entry nobody hears counts as running")
        #expect(coordinator.orders.shownIds == [entry], "Up Next hides an entry nobody hears")
    }

    @Test("the player names nothing after a chapter played alone when the series may go on after the book, and after the book it names the next one",
          .ownStores)
    func theLineAsksForTheEntry() async throws {
        let rig = try Rig(stand: 0)
        defer { rig.end() }
        let follower = "series-\(UUID().uuidString)"
        rig.coordinator.nextInSeriesProvider = { _ in Rig.title(follower) }
        AppStorageKeys.autoPlayNextInSeriesValue = true
        _ = try await rig.open(rig.entry(0))
        #expect(rig.coordinator.upNextPreview() == nil, "the line promises a book the end of the chapter does not open")
        rig.coordinator.viewModel?.endChapterEntry()
        rig.coordinator.orders.remove(rig.entry(0))
        #expect(rig.coordinator.upNextPreview()?.id == follower, "the precondition: after the book the series goes on")
    }

    // MARK: - The ways out

    @Test("the end of a chain's chapter puts the next one at the end of Up Next and asks what follows")
    func theEndAsksForTheFollower() async throws {
        let rig = try Rig(stand: 0)
        defer { rig.end() }
        let first = rig.entry(0, continues: true)
        let model = try await rig.open(first)
        rig.coordinator.orders.playLast("rss:feed:waiting")
        model.currentTime = 100
        #expect(rig.coordinator.orders.ids == ["rss:feed:waiting", rig.entry(1, continues: true)],
                "after the chapter Up Next holds \(rig.coordinator.orders.ids)")
        #expect(rig.coordinator.orders.running == nil, "the ended entry still counts as running")
        #expect(rig.asked.contains("rss:feed:waiting"), "nothing asked what follows the chapter")
    }

    @Test("the end of a chapter is nobody's pause: a shuffle whose songs are still asked plays after it, unless a sleep ends there",
          .needsAudio, arguments: [false, true])
    func aShuffleOutlastsTheChapter(sleeps: Bool) async throws {
        let rig = try Rig(stand: 0)
        defer { rig.end() }
        let model = try await rig.open(rig.entry(0))
        let drawn = "drawn-\(UUID().uuidString)"
        model.takesTheSession = {}
        model.player?.volume = 0
        model.play()
        try #require(model.isPlaying, "the precondition: the chapter plays")
        model.sleepUntilChapterEnd = sleeps
        await Reachability.$assumed.withValue(true) {
            await ShufflePlayButton.start(pool: {
                model.currentTime = 100
                return .songs([Rig.title(drawn)])
            }, isOnline: true, coordinator: rig.coordinator)
        }
        try #require(rig.coordinator.orders.running == nil && !model.isPlaying, "the precondition: the chapter ended")
        #expect(rig.coordinator.activeItem?.id == (sleeps ? rig.bookId : drawn))
    }

    @Test("a title tapped while the advance still asks for the book of a chapter stays; the chapter waits in Up Next")
    func aTapDuringTheAdvanceStays() async throws {
        let rig = try Rig(stand: 0)
        defer { rig.end() }
        let coordinator = rig.coordinator
        let first = "first-\(UUID().uuidString)", tapped = "tapped-\(UUID().uuidString)"
        let entry = rig.entry(1)
        rig.titles = [rig.bookId, entry]
        let bookGate = AsyncStream<Void>.makeStream()
        var bookAsked = false
        coordinator.resolveBook = { id in
            bookAsked = true
            for await _ in bookGate.stream {}
            return Rig.title(id)
        }
        await Reachability.$assumed.withValue(true) {
            await coordinator.open(item: Rig.title(first), autoplay: false)
            coordinator.orders.playLast(entry)
            coordinator.viewModel?.onBookFinished?(first)
            await eventually("the advance asks for the book of the chapter") { bookAsked }
            await coordinator.open(item: Rig.title(tapped), autoplay: false, preservesContext: true)
            bookGate.continuation.finish()
            await eventually("the advance ended") { !coordinator.isAdvancing }
        }
        #expect(coordinator.activeItem?.id == tapped, "the chapter went over the title that was tapped")
        #expect(coordinator.orders.ids == [entry], "Up Next holds \(coordinator.orders.ids)")
    }

    @Test("a jump out of the chapter takes the entry out of Up Next and puts no follower in")
    func aJumpOutPutsNothingIn() async throws {
        let rig = try Rig(stand: 0)
        defer { rig.end() }
        let first = rig.entry(0, continues: true)
        let model = try await rig.open(first)
        model.currentTime = 350
        #expect(rig.coordinator.orders.ids.isEmpty, "after the jump Up Next holds \(rig.coordinator.orders.ids)")
        #expect(rig.coordinator.orders.running == nil)
        #expect(!model.playsChapterEntry, "the book still plays as the entry it left")
    }

    @Test("a stop inside the chapter shows the entry in Up Next again: it was not heard to its end")
    func aStopShowsTheEntryAgain() async throws {
        let rig = try Rig(stand: 0)
        defer { rig.end() }
        let entry = rig.entry(0)
        let model = try await rig.open(entry)
        model.stop()
        #expect(rig.coordinator.orders.running == nil, "the stopped entry still counts as running")
        #expect(rig.coordinator.orders.shownIds == [entry], "the entry vanished with the stop")
    }

    @Test("a book restored at the head of Up Next plays as its chapter entry again, with the same ways out")
    func theRestoreFindsTheEntry() async throws {
        let rig = try Rig(stand: 150)
        defer { rig.end() }
        let entry = rig.entry(1)
        rig.coordinator.orders.playLast(entry)
        AppStorageKeys.set(rig.bookId, for: AppStorageKeys.lastPlayedItemId)
        await Reachability.$assumed.withValue(true) {
            await rig.coordinator.restoreLastSession(from: [LibraryEntry(item: Rig.title(rig.bookId), progress: nil)])
        }
        let model = try #require(rig.coordinator.viewModel, "the precondition: the book was restored")
        #expect(!model.isPlaying, "the restore started the book by itself")
        #expect(model.playsChapterEntry, "the restored book plays as a book")
        #expect(rig.coordinator.orders.running == entry, "Up Next offers the entry that plays")
        #expect(rig.coordinator.orders.ids == [entry])
        model.currentTime = 400
        #expect(rig.coordinator.orders.ids.isEmpty, "a jump out of the restored entry left it in Up Next")
    }

    // MARK: - The advance

    @Test("the advance asks an entry's book, not the entry, and passes an entry whose chapter is gone")
    func theAdvanceResolvesChapters() throws {
        let rig = try Rig()
        defer { rig.end() }
        rig.titles = [rig.bookId, "rss:feed:after"]
        let gone = ItemNamespace.chapterEntryId(bookId: rig.bookId, startMs: 55_000)
        for id in [gone, "rss:feed:after"] { rig.coordinator.orders.playLast(id) }
        #expect(rig.coordinator.resolveAdvance(after: "rss:feed:before")?.id == "rss:feed:after",
                "an entry without its chapter held the advance")
        #expect(rig.asked.contains(rig.bookId), "the entry's book was not asked")
        #expect(!rig.asked.contains(gone), "a source was asked for the entry's own id")
    }

    @Test("a chapter that plays is not what comes next")
    func theAdvancePassesTheRunningEntry() throws {
        let rig = try Rig()
        defer { rig.end() }
        let running = rig.entry(0), after = "rss:feed:after"
        rig.titles = [rig.bookId, running, after]
        for id in [running, after] { rig.coordinator.orders.playLast(id) }
        #expect(rig.coordinator.resolveAdvance(after: "rss:feed:before")?.id == running,
                "the precondition: the entry can start")
        rig.coordinator.orders.running = running
        #expect(rig.coordinator.resolveAdvance(after: "rss:feed:before")?.id == after, "the running entry would start again")
    }

    @Test("a waiting chapter the book was heard past leaves Up Next; the one that plays and one still ahead stay")
    func aHeardChapterLeaves() throws {
        let rig = try Rig()
        defer { rig.end() }
        let heard = rig.entry(0), running = rig.entry(1), ahead = rig.entry(4)
        for id in [heard, running, ahead] { rig.coordinator.orders.playLast(id) }
        rig.coordinator.orders.running = running
        rig.listedStand = 250
        rig.coordinator.dropHeardChapters()
        #expect(rig.coordinator.orders.ids == [running, ahead], "Up Next holds \(rig.coordinator.orders.ids)")
    }

    // MARK: - Add Chapter

    @Test("Add Chapter puts one chapter per tap at the end: the one of the stand the card names, then the one after it")
    func addChapterAddsOne() async throws {
        let rig = try Rig()
        defer { rig.end() }
        rig.coordinator.orders.playLast("rss:feed:waiting")
        await rig.coordinator.addChapter(bookId: rig.bookId, title: "The Book", known: 120)
        #expect(rig.coordinator.orders.ids == ["rss:feed:waiting", rig.entry(1)])
        await rig.coordinator.addChapter(bookId: rig.bookId, title: "The Book", known: 120)
        #expect(rig.coordinator.orders.ids == ["rss:feed:waiting", rig.entry(1), rig.entry(2)])
        #expect(rig.coordinator.loadError == nil)
    }

    @Test("Add Chapter reads the detail once for a book whose chapters no list carries, and the rows know them afterwards")
    func addChapterReadsTheDetail() async throws {
        let rig = try Rig(listed: nil)
        defer { rig.end() }
        var read: [String] = []
        rig.coordinator.readChapterDetail = { id in
            read.append(id)
            return ChapterBook.detail(id)
        }
        await rig.coordinator.addChapter(bookId: rig.bookId, title: "The Book")
        await rig.coordinator.addChapter(bookId: rig.bookId, title: "The Book")
        #expect(read == [rig.bookId], "the detail was read \(read.count) times")
        #expect(rig.coordinator.orders.ids == [rig.entry(0), rig.entry(1)])
        #expect(rig.coordinator.bookChapters.chapters(of: rig.bookId) == ChapterBook.chapters, "the rows did not learn the chapters")
    }

    @Test("a chapter that cannot be added says why in the notice channel: the detail failed, one chapter only, none left")
    func theRefusalIsSaid() async throws {
        struct Case { let name: String; let detail: () throws -> LibraryItemDetail; let stand: Double; let sentence: String }
        let lost = URLError(.notConnectedToInternet)
        let whole = ABSChapter(id: 0, start: 0, end: 500, title: "All")
        let cases = [
            Case(name: "the detail failed", detail: { throw lost }, stand: 0, sentence: ErrorSentence.of(lost)),
            Case(name: "one chapter", detail: { ChapterBook.detail("book", chapters: [whole]) }, stand: 0,
                 sentence: String(localized: "This book has no chapters to go through one by one.")),
            Case(name: "none left", detail: { ChapterBook.detail("book") }, stand: 500,
                 sentence: String(localized: "No chapter follows from here.")),
        ]
        for refused in cases {
            let rig = try Rig(listed: nil)
            defer { rig.end() }
            rig.coordinator.readChapterDetail = { _ in try refused.detail() }
            await rig.coordinator.addChapter(bookId: rig.bookId, title: "The Book", known: refused.stand)
            #expect(rig.coordinator.orders.ids.isEmpty, "\(refused.name): something was added")
            #expect(rig.coordinator.notices.shown == .openFailed(refused.sentence, .unknown), "\(refused.name): not said in the channel")
            #expect(rig.coordinator.loadError == refused.sentence)
        }
    }
}
#endif
