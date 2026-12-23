// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import SwiftUI
@testable import Maer

/// The status line of the featured cards wraps at large type instead of
/// being cut, and both cards draw it through the one building block.
struct CardStatusLineTests {
    @Test("one line up to the usual size, two above it, up to the limit of the cards")
    func linesFollowTheTypeSize() {
        #expect(CardStatusLine.lines(for: .xSmall) == 1)
        #expect(CardStatusLine.lines(for: .large) == 1)
        #expect(CardStatusLine.lines(for: .xLarge) == 2)
        #expect(CardStatusLine.lines(for: .xxxLarge) == 2)
        #expect(CardStatusLine.lines(for: .accessibility1) == 2)
    }

    @Test("the line breaks only after the separator, never in the middle of an entry such as „vor 1 Stunde“")
    func theLineBreaksOnlyAfterTheSeparator() {
        let line = CardStatusLine.joined(["noch 24 Min.", "vor 1 Stunde"])
        #expect(line == "noch\u{00A0}24\u{00A0}Min.\u{00A0}· vor\u{00A0}1\u{00A0}Stunde", "\(line.unicodeScalars.map { String($0.value, radix: 16) })")
        // Exactly one place where a line may break: the space after the separator.
        #expect(line.filter { $0 == " " }.count == 1)
        #expect(CardStatusLine.joined(["Gehoert"]) == "Gehoert")
    }

    @Test("a book's and an episode's line keep each part whole: one place to break, the separator")
    @MainActor
    func bothTextsJoinThroughTheRule() {
        let id = "card-line-\(UUID().uuidString)"
        let dayAgo = Date().timeIntervalSince1970 * 1000 - 26 * 3600 * 1000
        let media = LibraryItemMedia(metadata: LibraryItemMetadata(title: "T", authorName: nil, narratorName: nil, seriesName: nil,
                                                                   genres: [], publishedYear: nil, description: nil),
                                     duration: 7200, chapters: [], tracks: [])
        let book = LibraryEntry(item: Maer.LibraryItem(id: id, media: media, addedAt: nil),
                                progress: BookProgress(fraction: 0.5, isFinished: false, lastUpdate: dayAgo, currentTime: 3600))
        let episode = Maer.LibraryItem(id: "podcast:" + id, media: media, addedAt: dayAgo)
        for line in [CardStatusLine.bookText(book), CardStatusLine.episodeText(episode)] {
            #expect(line.contains("\u{00A0}· "), "\(line) lacks a part")
            #expect(line.filter { $0 == " " }.count == 1, "\(line) breaks inside a part")
        }
    }

    @Test("the book page says last listened with the words of the card")
    @MainActor
    func theBookPageSaysWhatTheCardSays() {
        // A server stand in seconds, as an old server or the seed once gave:
        // the card's words name the same moment as in milliseconds.
        let id = "card-equals-page-\(UUID().uuidString)"
        let ms = Date().timeIntervalSince1970 * 1000 - 26 * 3600 * 1000
        let heard = CardStatusLine.lastHeard(itemId: id, server: ms)
        #expect(heard != nil)
        #expect(CardStatusLine.lastHeard(itemId: id, server: ms / 1000) == heard)
    }
}
#endif
