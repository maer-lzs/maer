// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// One moment per title, for the row that ranks it and the card that names
/// it. A title that plays is the newest thing there is.
struct ListeningMomentTests {
    static let now: Double = 1_800_000_000_000

    @Test("The newer of the two states wins, seconds and milliseconds on one clock")
    func newerStandWinsOnOneClock() {
        #expect(ListeningMoment.of(local: Self.now, server: Self.now - 5_000) == Self.now)
        #expect(ListeningMoment.of(local: Self.now - 5_000, server: Self.now) == Self.now)
        // A server or a seed may hand over seconds.
        #expect(ListeningMoment.of(local: 0, server: Self.now / 1000) == Self.now)
        #expect(ListeningMoment.of(local: 0, server: 0) == 0)
    }

    @Test("What is playing is the newest: a foreign state from just now does not push it back")
    func theRunningTitleStaysFirst() {
        // The running title's own stand is half a minute old (it is written
        // every thirty seconds), the other device's stand arrived a second
        // ago. Without the rule the running title lost its place.
        let running = ListeningMoment.of(local: Self.now - 30_000, server: 0, playingNowMs: Self.now)
        let foreign = ListeningMoment.of(local: 0, server: Self.now - 1_000)
        #expect(running > foreign)
        // Red probe: without the playing moment the row flips.
        #expect(ListeningMoment.of(local: Self.now - 30_000, server: 0) < foreign)
    }

    @Test("The label of the card: playing says playing, otherwise the moment, otherwise nothing")
    func theCardSaysWhatItKnows() {
        #expect(ListeningMoment.label(local: Self.now - 30_000, server: 0, playingNowMs: Self.now) == .playing)
        #expect(ListeningMoment.label(local: Self.now - 30_000, server: Self.now, playingNowMs: nil) == .at(Self.now))
        #expect(ListeningMoment.label(local: 0, server: 0, playingNowMs: nil) == .none)
    }

    /// The other title was heard a second ago, the playing one half a minute
    /// ago: by the stands alone it would rank second and name a time.
    @Test("what plays leads its row and its card says so, for a book and for an episode; without it both go by the stands")
    @MainActor func oneQuestionForRowAndCard() {
        let mark = UUID().uuidString
        let playing = "playing-\(mark)", other = "other-\(mark)"
        let now = Date().timeIntervalSince1970 * 1000
        func item(_ id: String) -> LibraryItem {
            LibraryItem(id: id, media: LibraryItemMedia(
                metadata: LibraryItemMetadata(title: id, authorName: nil, narratorName: nil, seriesName: nil,
                                              genres: nil, publishedYear: nil, description: nil),
                duration: 100, chapters: nil, tracks: nil), addedAt: nil)
        }
        func heard(_ id: String, _ moment: Double) -> LibraryEntry {
            LibraryEntry(item: item(id), progress: BookProgress(fraction: 0.5, isFinished: false, lastUpdate: moment))
        }
        let books = [heard(other, now - 1_000), heard(playing, now - 30_000)]
        func streams() -> (books: [String], episodes: [String]) {
            let streams = SharedRows.continueStreams(books: books, episodes: [item(other), item(playing)], hidden: [:], browsed: [])
            return (HomeSections.byRecency([streams.books], limit: 9),
                    streams.episodes.filter { $0.ts > 0 }.map(\.id))
        }
        let words = CardStatusLine.joined([String(localized: "Playing now")])

        PlayingTitle.$assumed.withValue(playing) {
            #expect(streams().books == [playing, other], "the row does not rank what plays first")
            #expect(streams().episodes == [playing], "the episodes do not know what plays")
            #expect(CardStatusLine.bookText(books[1]).hasSuffix(words), "the card of the book: \(CardStatusLine.bookText(books[1]))")
            #expect(!CardStatusLine.bookText(books[0]).contains(words), "another title says that it plays")
            #expect(CardStatusLine.episodeText(item(playing)).hasSuffix(words), "the card of the episode")
        }
        PlayingTitle.$assumed.withValue("nothing-\(mark)") {
            #expect(streams().books == [other, playing], "without a playing title the stands rank")
            #expect(streams().episodes.isEmpty)
            #expect(!CardStatusLine.bookText(books[1]).contains(words))
        }
    }
}
#endif
