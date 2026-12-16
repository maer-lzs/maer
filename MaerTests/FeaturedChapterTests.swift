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

    @Test("only the line of the playing book watches the player, the card asks the chapter source", .needsTheSources)
    func onlyTheLineWatchesThePlayer() throws {
        let card = try Self.source("Sources/Views/BookFeaturedCard.swift")
        #expect(!card.contains("FeaturedChapterCache"))
        #expect(!card.contains("chapterTitle(raw:"))
        #expect(card.contains("AppSession.shared.bookChapters"))
        #expect(card.contains("FeaturedChapter.title("))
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

    @Test("the inventory row of the large card names the rule, the source and the line", .needsTheSources)
    func theInventoryNamesTheChapter() throws {
        let rows = try String(contentsOf: SourceTree.root.appendingPathComponent("docs/components.md"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
        let row = try #require(rows.first { $0.hasPrefix("| `BookFeaturedCard` |") })
        #expect(row.contains("`FeaturedChapter.title`"))
        #expect(row.contains("`BookChapterSource`"))
        #expect(row.contains("`PlayingChapterLine`"))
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
    }

    @Test("the chapter source reads the stand the player left before the row's, and the card asks it without a stand of its own", .needsTheSources)
    func theSourceReadsTheLeftStandFirst() throws {
        let session = try Self.source("Sources/AppSession.swift")
        #expect(session.contains("listedPosition: { [unowned self] in libraryViewModel.knownStand(of: $0) ?? libraryViewModel.shelvedEntry(id: $0)?.progress?.currentTime }"))
        let card = try Self.source("Sources/Views/BookFeaturedCard.swift")
        #expect(card.contains("position(of: entry.id)"))
        #expect(card.contains(".onChange(of: playerCoordinator.activeItem?.id)"))
    }

    @Test("the watching line is built only for the playing book, and it hears the chapter, not the time", .needsTheSources)
    func theLineIsBuiltOnlyForThePlayingBook() throws {
        let card = try Self.source("Sources/Views/BookFeaturedCard.swift")
        #expect(card.components(separatedBy: "PlayingChapterLine(model:").count - 1 == 1)
        #expect(card.contains("if let model = playerCoordinator.viewModel, model.item?.id == entry.id { PlayingChapterLine(model: model)"))
        #expect(card.contains(".onReceive(model.$currentChapter)"))
        let line = try #require(card.range(of: "struct PlayingChapterLine"))
        #expect(!card[line.lowerBound...].contains("@ObservedObject"))
    }
}
#endif
