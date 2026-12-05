// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A read of the Subsonic progress (every visit of Start) fetches the
/// detail of each bookmarked album, and the detail forgot the song counted
/// last: the next progress write counted the running song again, one play
/// more on the server per visit.
@MainActor
struct ScrobbleKeepTests {
    @Test("a detail read for the progress keeps the song counted last, the running song is not counted again")
    func aProgressReadKeepsTheCount() async {
        let book = ScrobbleBook()
        var sent: [String] = []
        let song: ScrobbleTurn.Song = ("song-1", 0)
        _ = await book.count(song, in: "album", send: { sent.append($0) })
        await book.keeping("album") { book.forget("album") }
        _ = await book.count(song, in: "album", send: { sent.append($0) })
        #expect(sent == ["song-1"], "the running song was counted again after a progress read: \(sent)")
    }

    @Test("a load for playing still counts its next song again")
    func aLoadForPlayingCountsAgain() async {
        let book = ScrobbleBook()
        var sent: [String] = []
        let song: ScrobbleTurn.Song = ("song-1", 0)
        _ = await book.count(song, in: "album", send: { sent.append($0) })
        book.forget("album")
        _ = await book.count(song, in: "album", send: { sent.append($0) })
        #expect(sent == ["song-1", "song-1"])
    }

    @Test("the progress read fetches its details inside the keeping of the count", .needsTheSources)
    func theProgressReadKeepsTheBook() throws {
        let provider = try FetchAnswerTests.squeezedSource("Sources/Providers/SubsonicProvider.swift")
        #expect(provider.contains("guard let detail = await scrobbles.keeping(itemId, { try? await fetchItemDetail(itemId: itemId) }),"))
    }
}
#endif
