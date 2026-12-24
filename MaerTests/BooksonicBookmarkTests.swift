// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The decoder and the resume rule on the REAL answer of a Booksonic
/// Air 2201.1.0, captured 07.09.2026 against a live instance and frozen as
/// a fixture with the account cut out. A hand-built shape would only
/// prove that we agree with ourselves; a missing key in the real one
/// THROWS, and the read site swallows it with `try?`, so the row would go
/// quietly empty. Measured beside it, and the reason this fixture exists:
/// the server answers `v=1.16.1` with error 30 and names 1.15.0 in the
/// same body, so a client that does not step down never gets this far.
struct BooksonicBookmarkTests {
    private func response() throws -> Data {
        try CorpusFixture.data("getBookmarks-air-2201.1.0", ext: "json", subdirectory: "Booksonic")
    }

    private func bookmarks() throws -> [SubsonicBookmark] {
        struct Envelope: Decodable {
            struct Inner: Decodable { let bookmarks: SubsonicBookmarks? }
            let inner: Inner
            enum CodingKeys: String, CodingKey { case inner = "subsonic-response" }
        }
        let decoded = try JSONDecoder().decode(Envelope.self, from: try response())
        return decoded.inner.bookmarks?.bookmark ?? []
    }

    @Test("The real answer decodes, with all fields that the rule needs")
    func realShapeDecodes() throws {
        let list = try bookmarks()
        #expect(list.count == 1)
        let mark = try #require(list.first)
        // The position is in MILLISECONDS, as the Subsonic description
        // has it; Maer calculates internally in seconds and converts at this
        // door. 90500 ms were written.
        #expect(mark.position == 90500)
        // The comment carries the item identifier: a mark knows only song
        // and position, the membership in the album is only here.
        #expect(mark.comment == "sub:album:0")
        #expect(mark.changed == "2026-09-07T18:20:39.067Z")
        // `entry` is the WHOLE song object, not merely an identifier.
        let entry = try #require(mark.entry)
        #expect(entry.id == "5")
        #expect(entry.duration == 425)
    }

    @Test("The mark lands on the timeline of the book, not on that of the song")
    func resumeLandsOnTheBooksTimeline() throws {
        // Album 0 of the test bench: two tracks, 246 s and 425 s. The mark
        // sits in the SECOND, so 246 s lead plus 90.5 s into it.
        let songs = [(id: "4", start: 0.0), (id: "5", start: 246.0)]
        let pick = try #require(BookmarkProgressMath.resume(
            bookmarks: try bookmarks(), itemId: "sub:album:0", songs: songs,
            stamp: { _ in 1 }))
        #expect(pick.time == 336.5)
    }

    @Test("A mark whose song is no longer in the album drops out cleanly")
    func bookmarkOfARemovedSongIsDropped() throws {
        // The counterpart to the rule above: the same album without the second track.
        // Without this case `resume` could return everything and the witness
        // would not see it.
        let songs = [(id: "4", start: 0.0)]
        #expect(BookmarkProgressMath.resume(bookmarks: try bookmarks(), itemId: "sub:album:0",
                                            songs: songs, stamp: { _ in 1 }) == nil)
    }

    @Test("A foreign item identifier in the comment carries nothing over here")
    func aForeignCommentIsNotOurs() throws {
        let songs = [(id: "4", start: 0.0), (id: "5", start: 246.0)]
        #expect(BookmarkProgressMath.resume(bookmarks: try bookmarks(), itemId: "sub:album:9",
                                            songs: songs, stamp: { _ in 1 }) == nil)
    }

    /// An album of two songs, 100 s and 200 s, the way `getAlbum` answers it.
    nonisolated private static let album = #"""
        "album": {"id": "al-1", "name": "Book", "song": [
          {"id": "s1", "title": "One", "duration": 100}, {"id": "s2", "title": "Two", "duration": 200}]}
        """#

    nonisolated private static func mark(song: String, positionMs: Int, changed: String) -> String {
        #""bookmarks": {"bookmark": [{"position": \#(positionMs), "comment": "sub:album:al-1", "changed": "\#(changed)", "entry": {"id": "\#(song)", "title": "x"}}]}"#
    }

    @Test("Subsonic: the bookmarks are asked at every read, so the stand another device wrote since is seen")
    @MainActor func theBookmarksAreAskedEachTime() async throws {
        let stand = try await SubsonicStand.start([
            "getAlbum": Self.album, "getBookmarks": Self.mark(song: "s1", positionMs: 30_000, changed: "2026-09-07T18:20:39.067Z")])
        defer { stand.stop() }
        #expect(try await stand.provider.fetchAllProgress()["sub:album:al-1"]?.currentTime == 30)
        #expect(try await stand.provider.fetchItemDetail(itemId: "sub:album:al-1").userMediaProgress?.currentTime == 30)
        stand.answer("getBookmarks", Self.mark(song: "s2", positionMs: 50_000, changed: "2026-09-07T19:20:39.067Z"))
        #expect(try await stand.provider.fetchAllProgress()["sub:album:al-1"]?.currentTime == 150, "the read answered from a kept list")
        #expect(try await stand.provider.fetchItemDetail(itemId: "sub:album:al-1").userMediaProgress?.currentTime == 150,
                "the open answered from a kept list")
    }

    @Test("Subsonic: after an open whose bookmarks did not read no bookmark is written until they read")
    @MainActor func anUnreadOpenWritesNoBookmark() async throws {
        let stand = try await SubsonicStand.start(["getAlbum": Self.album])
        defer { stand.stop() }
        stand.block("getBookmarks")
        let detail = try await stand.provider.fetchItemDetail(itemId: "sub:album:al-1")
        #expect(detail.userMediaProgress == nil)
        // What the write reports is not asked here, only what it sends.
        try? await stand.provider.updateProgress(itemId: "sub:album:al-1", currentTime: 10, duration: 300, isFinished: false)
        #expect(stand.asked("createBookmark").isEmpty, "a stand this device never read was written over")
        stand.block("getBookmarks", false)
        try await stand.provider.updateProgress(itemId: "sub:album:al-1", currentTime: 110, duration: 300, isFinished: false)
        let written = stand.asked("createBookmark")
        #expect(written.map { $0.query("id") } == ["s2"], "the write stayed held after a read")
        #expect(written.first?.query("position") == "10000")
        #expect(written.first?.query("comment") == "sub:album:al-1")
    }

    @Test("Subsonic: bookmarks that do not read are no answer about the place; none, or a server that knows none, is one")
    @MainActor func unreadBookmarksAreNoAnswer() async throws {
        let stand = try await SubsonicStand.start(["getAlbum": Self.album])
        defer { stand.stop() }
        #expect(stand.provider.serverPlace(itemId: "sub:album:al-1") == .unknown, "nothing was read yet")
        stand.block("getBookmarks")
        #expect(try await stand.provider.fetchItemDetail(itemId: "sub:album:al-1").progressIsUnread, "a failed read counts as no place")
        #expect(stand.provider.serverPlace(itemId: "sub:album:al-1") == .unknown)
        stand.block("getBookmarks", false)
        stand.refuse("getBookmarks")
        _ = try await stand.provider.fetchItemDetail(itemId: "sub:album:al-1")
        stand.provider.bookmarkClock = { ContinuousClock.now + .seconds(3) }
        let without = try await stand.provider.fetchItemDetail(itemId: "sub:album:al-1")
        #expect(!without.progressIsUnread && without.userMediaProgress == nil, "a server without bookmarks lets the title wait for good")
        stand.refuse("getBookmarks", false)
        let none = try await stand.provider.fetchItemDetail(itemId: "sub:album:al-1")
        #expect(!none.progressIsUnread && none.userMediaProgress == nil)
        #expect(stand.provider.serverPlace(itemId: "sub:album:al-1") == .kept)
    }
}
#endif
