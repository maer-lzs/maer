// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A large Keep Listening card names the chapter the player names: the
/// player's own chapter while it holds the book, the chapter source's list
/// and stand otherwise, and after a switch the stand the player left.
@MainActor
@Suite(.ownStores, .ownWidgetFiles)
struct FeaturedChapterTests {
    static func ch(_ id: Int, _ start: Double, _ end: Double) -> ABSChapter {
        ABSChapter(id: id, start: start, end: end, title: "C\(id)")
    }

    static func track(_ i: Int, _ duration: Double) -> ABSAudioTrack {
        ABSAudioTrack(index: i, startOffset: nil, duration: duration, contentUrl: "https://x/\(i).mp3",
                      metadata: ABSFileMetadata(size: nil, title: nil))
    }

    static func source(_ path: String) throws -> String {
        try FetchAnswerTests.squeezedSource(path)
    }

    @Test("the card of the playing book names the player's chapter, not the chapter of the row's older stand")
    func theCardNamesThePlayersChapter() {
        let chapters = (0..<30).map { Self.ch($0, Double($0) * 100, Double($0 + 1) * 100) }
        // The row still stands in chapter 19, the player is in chapter 21.
        #expect(FeaturedChapter.title(heldChapter: chapters[21], isHeld: true,
                                      chapters: chapters, position: 1950) == "C21")
        // A book the player does not hold names the chapter of its stand.
        #expect(FeaturedChapter.title(heldChapter: nil, isHeld: false,
                                      chapters: chapters, position: 1950) == "C19")
        // A held book between chapters names none, as the player.
        #expect(FeaturedChapter.title(heldChapter: nil, isHeld: true,
                                      chapters: chapters, position: 1950) == nil)
    }

    @Test("the card counts chapters as the player: the resolved list with the files' fallback")
    func theCardCountsAsThePlayer() {
        // Chapters cover the first tenth only; the player navigates by file.
        let tracks = [Self.track(0, 300), Self.track(1, 300), Self.track(2, 400)]
        let resolved = ChapterModel.resolved(chapters: [Self.ch(0, 0, 100)], tracks: tracks, duration: 1000)
        #expect(resolved.isFallback)
        let player = ChapterModel.current(at: 700, in: resolved.chapters)
        #expect(player != nil)
        #expect(FeaturedChapter.title(heldChapter: nil, isHeld: false,
                                      chapters: resolved.chapters, position: 700) == player?.title)
    }

    @Test("the cases the card's old helper held stand with the rule: no stand, no chapters, past the end")
    func theOldCasesStand() {
        let raw = [Self.ch(0, 0, 100), Self.ch(1, 100, 200), Self.ch(2, 200, 300)]
        let valid = ChapterModel.validated(raw, duration: 300)
        #expect(FeaturedChapter.title(heldChapter: nil, isHeld: false, chapters: valid, position: 150) == "C1")
        #expect(FeaturedChapter.title(heldChapter: nil, isHeld: false, chapters: valid, position: nil) == nil)
        #expect(FeaturedChapter.title(heldChapter: nil, isHeld: false, chapters: [], position: 150) == nil)
        #expect(FeaturedChapter.title(heldChapter: nil, isHeld: false, chapters: nil, position: 150) == nil)
        #expect(FeaturedChapter.title(heldChapter: nil, isHeld: false, chapters: valid, position: 5000) == nil)
    }

    @Test("after a switch the card of the book left names the player's last stand, not the row's older one")
    func theLeftBookNamesItsLastStand() {
        let library = LibraryViewModel(provider: MockProvider(), database: OwnDatabase.make())
        let book = LibraryItem(id: "left-book", media: nil, addedAt: nil)
        library._seedForUITest([LibraryEntry(item: book, progress: BookProgress(
            fraction: 0.1, isFinished: false, lastUpdate: 1, currentTime: 100))])
        // What the player's stop writes when another book is opened.
        library.noteLocalProgress(itemId: "left-book", currentTime: 2150, duration: 3000, isFinished: false)
        #expect(library.shelvedEntry(id: "left-book")?.progress?.currentTime == 100,
                "the row is rebuilt on the next listening event, not now")
        #expect(library.knownStand(of: "left-book") == 2150)
        #expect(library.playedStand(of: "left-book") == 2150, "the stand of the row comes before the one the player left")
    }

    @Test("a book nobody played yet this run has the stand of its row, an unknown one none")
    func theRowsStandIsTheSecond() {
        let library = LibraryViewModel(provider: MockProvider(), database: OwnDatabase.make())
        library.continueListening = [LibraryEntry(item: LibraryItem(id: "shelf-book", media: nil, addedAt: nil), progress: BookProgress(
            fraction: 0.1, isFinished: false, lastUpdate: 1, currentTime: 100))]
        #expect(library.knownStand(of: "shelf-book") == nil, "the precondition: only the row knows the book")
        #expect(library.playedStand(of: "shelf-book") == 100)
        #expect(library.playedStand(of: "stranger") == nil)
    }

    /// The card's line over the app's own source of chapters, with a
    /// library and a player of the case's own.
    @Test("the card names the chapter of the stand at rest, the player's while it plays, and the one it was left in after a switch")
    func theLineFollowsRestPlayAndSwitch() {
        let library = LibraryViewModel(provider: MockProvider(), database: OwnDatabase.make())
        let chapters = (0..<30).map { Self.ch($0, Double($0) * 100, Double($0 + 1) * 100) }
        let book = LibraryItem(id: "line-book", media: LibraryItemMedia(metadata: nil, duration: 3000, chapters: chapters, tracks: nil), addedAt: nil)
        library._seedForUITest([LibraryEntry(item: book, progress: BookProgress(
            fraction: 0.1, isFinished: false, lastUpdate: 1, currentTime: 150))])
        var held: (bookId: String, chapters: [ABSChapter], position: Double)?
        let source = BookChapterSource(playing: { held }, listed: { library.shelvedEntry(id: $0)?.item },
                                       listedPosition: { library.playedStand(of: $0) },
                                       fetch: { _ in throw URLError(.notConnectedToInternet) }, changed: {})
        #expect(FeaturedChapter.resting(bookId: "line-book", in: source) == "C1", "at rest")
        held = ("line-book", chapters, 1250)
        #expect(FeaturedChapter.resting(bookId: "line-book", in: source) == "C12", "while the player holds the book")
        // Another book takes the player, which writes the stand it leaves.
        held = ("other-book", [], 5)
        library.noteLocalProgress(itemId: "line-book", currentTime: 2150, duration: 3000, isFinished: false)
        #expect(FeaturedChapter.resting(bookId: "line-book", in: source) == "C21", "after the switch the card names an older chapter")
        #expect(FeaturedChapter.resting(bookId: "stranger", in: source) == nil)
    }
}
#endif
