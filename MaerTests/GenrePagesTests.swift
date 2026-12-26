// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The two lists of a genre: a page that did not come is said until one
/// comes.
@MainActor
struct GenrePagesTests {
    private static func songs(_ range: Range<Int>) -> String {
        #""songsByGenre": {"song": [\#(range.map { #"{"id": "\#($0)", "title": "T\#($0)"}"# }.joined(separator: ", "))]}"#
    }

    @Test("the line of a page that did not come goes with the next page that comes")
    func aLaterPageTakesTheLineAway() async throws {
        let size = MusicGenreDetailPage.songPageSize
        let stand = try await SubsonicStand.start(["getSongsByGenre": Self.songs(0..<size)])
        defer { stand.stop() }
        func next(_ held: PagedList<MusicTopSong>) async -> PagedList<MusicTopSong> {
            let outcome = await MusicPageLoad.run("genre songs", reachable: true, isCurrent: { true }) {
                try await MusicGenreDetailPage.moreSongs(of: "Jazz", behind: held, from: stand.provider)
            }
            return MusicGenreDetailPage.landed(outcome, on: held)
        }
        var list = await next(PagedList())
        #expect(list.items.count == size && list.failure == nil)
        stand.block("getSongsByGenre")
        list = await next(list)
        #expect(list.items.count == size, "a page that did not come took songs away")
        #expect(list.failure != nil, "a page that did not come is not said")
        stand.block("getSongsByGenre", false)
        stand.answer("getSongsByGenre", Self.songs(size..<(size + 1)))
        list = await next(list)
        #expect(list.items.count == size + 1)
        #expect(list.failure == nil, "the songs came and the line stays")
    }
}
#endif
