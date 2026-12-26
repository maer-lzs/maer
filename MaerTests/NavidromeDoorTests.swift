// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The door: every stored `sub:` identifier reaches the server in the
/// form it answers to. Navidrome 0.64 gave songs and playlists new
/// identifiers and answers an old one with error 70; what was stored before the
/// update carries the old one.
struct NavidromeDoorTests {
    @Test("the door converts when the rule applies, and not otherwise")
    func theDoorRewritesWhenTheRuleHolds() {
        #expect(SubsonicProvider.id("sub:song:\(Self.old)", kind: "song", canonical: true) == Self.new)
        #expect(SubsonicProvider.id("sub:playlist:\(Self.old)", kind: "playlist", canonical: true) == Self.new)
        #expect(SubsonicProvider.id("sub:song:\(Self.old)", kind: "song", canonical: false) == Self.old,
                "a server before 0.64 gets the id as it was stored")
        #expect(SubsonicProvider.id("sub:song:\(Self.new)", kind: "song", canonical: true) == Self.new,
                "a new id passes unchanged")
        #expect(SubsonicProvider.id("sub:album:\(Self.old)", kind: "song", canonical: true) == nil,
                "the kind still decides")
        #expect(SubsonicProvider.serverId(Self.old, canonical: true) == Self.new)
        #expect(SubsonicProvider.serverId(SubsonicProvider.serverId(Self.old, canonical: true), canonical: true) == Self.new,
                "twice through the door is once")
    }

    @Test("whether the rule applies is told by the remembered type and the remembered version of the registered server", .ownStores)
    @MainActor
    func theRuleFollowsTheServerSetUpHere() throws {
        let address = "https://door.example/music"
        let url = try #require(URL(string: address))
        let server = SubsonicClient.serverKey(for: url)
        AppStorageKeys.subsonicServerURLValue = address
        #expect(!SubsonicProvider.idsAreCanonical, "nothing reported yet: no rewriting")
        SubsonicClient.persistReportedType("navidrome", server: server)
        SubsonicClient.persistReportedVersion("0.63.2 (abc)", server: server)
        #expect(!SubsonicProvider.idsAreCanonical, "Navidrome before 0.64 keeps the old ids")
        SubsonicClient.persistReportedVersion("0.64.2 (38dc2727)", server: server)
        #expect(SubsonicProvider.idsAreCanonical)
        #expect(SubsonicProvider.id("sub:song:\(Self.old)", kind: "song") == Self.new,
                "the default asks the server set up here")
    }

    /// The first answer after the update can be the refusal of an old id.
    /// OpenSubsonic names its server in that envelope too, and that is what
    /// turns the new ids on.
    @Test("a refused request also teaches type and version", .ownStores)
    @MainActor
    func anErrorEnvelopeTeachesTheVersion() async throws {
        let stand = try await SubsonicStand.start()
        defer { stand.stop() }
        stand.server.reply { _ in
            .answer(.json(#"""
            {"subsonic-response":{"status":"failed","version":"1.16.1","type":"navidrome",
             "serverVersion":"0.64.2 (38dc2727)","openSubsonic":true,
             "error":{"code":70,"message":"data not found"}}}
            """#))
        }
        let client = try #require(SubsonicClient(serverURL: stand.server.url().absoluteString, username: "hoerer", password: "geheim-42"))
        await #expect(throws: (any Error).self, "the precondition: the request is refused") { try await client.ping() }
        let server = SubsonicClient.serverKey(for: stand.server.url())
        #expect(SubsonicClient.reportedType(server: server) == "navidrome")
        #expect(SubsonicClient.reportedVersion(server: server) == "0.64.2 (38dc2727)")
    }

    /// Sets the stand up as the music server of the case, a Navidrome that
    /// gave its songs and playlists new ids.
    @MainActor
    private func navidrome(_ answers: [String: String] = [:]) async throws -> SubsonicStand {
        let stand = try await SubsonicStand.start(answers)
        AppStorageKeys.subsonicServerURLValue = stand.server.url().absoluteString
        let server = SubsonicClient.serverKey(for: stand.server.url())
        SubsonicClient.persistReportedType("navidrome", server: server)
        SubsonicClient.persistReportedVersion("0.64.2 (38dc2727)", server: server)
        #expect(SubsonicProvider.idsAreCanonical, "the precondition: the server's ids are the new ones")
        return stand
    }

    @Test("a song and a playlist stored under the old id are asked, streamed and read for lyrics by the new one", .ownStores)
    @MainActor
    func noOldIdReachesTheServer() async throws {
        let stand = try await navidrome()
        defer { stand.stop() }
        _ = await stand.provider.songItems(forItemId: "sub:song:\(Self.old)")
        #expect(stand.asked("getSong").map { $0.query("id") } == [Self.new])
        _ = await stand.provider.songItems(forItemId: "sub:playlist:\(Self.old)")
        #expect(stand.asked("getPlaylist").map { $0.query("id") } == [Self.new])
        _ = try await stand.provider.lyrics(songId: Self.old)
        #expect(stand.asked("getLyricsBySongId").map { $0.query("id") } == [Self.new])
        let stream = try #require(stand.provider.streamURL(forContentPath: Self.old))
        #expect(URLComponents(url: stream, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "id" }?.value == Self.new)
    }

    /// That no file outside the door spells a stored id is held by the fence
    /// `onlyTheDoorSpellsAStoredId`.
    @Test("one reading of a stored identifier: an empty rest is none, a colon stays in the rest")
    func oneReadingOfAStoredId() {
        #expect(SubsonicProvider.id("sub:playlist:", kind: "playlist", canonical: false) == nil)
        #expect(SubsonicProvider.canonicalItemId("sub:playlist:", canonical: false) == "sub:playlist:")
        #expect(SubsonicProvider.subParts("sub:song:a:b")?.raw == "a:b", "a colon stays in the raw part")
        #expect(SubsonicProvider.subParts("jf:song:a") == nil)
    }

    // MARK: - Bookmarks: an id compared, not sent

    @Test("the canonical item identifier: only the raw part of a sub: identifier, and only when the rule applies")
    func theCanonicalItemId() {
        #expect(SubsonicProvider.canonicalItemId("sub:playlist:\(Self.old)", canonical: true) == "sub:playlist:\(Self.new)")
        #expect(SubsonicProvider.canonicalItemId("sub:playlist:\(Self.new)", canonical: true) == "sub:playlist:\(Self.new)")
        #expect(SubsonicProvider.canonicalItemId("sub:playlist:\(Self.old)", canonical: false) == "sub:playlist:\(Self.old)")
        #expect(SubsonicProvider.canonicalItemId("rss:feed:\(Self.old)", canonical: true) == "rss:feed:\(Self.old)")
        #expect(SubsonicProvider.canonicalItemId("sub:playlist:", canonical: true) == "sub:playlist:")
    }

    /// Bookmarks written before the update carry the playlist's old id in
    /// their comment, newer ones the new id. Both are this playlist.
    @Test("bookmarks: old and new comment are the same item, the youngest wins")
    func oldAndNewCommentsAreOneItem() throws {
        func bookmark(_ song: String, _ ms: Int, _ changed: String, comment: String) throws -> SubsonicBookmark {
            try JSONDecoder().decode(SubsonicBookmark.self, from: Data(
                "{\"position\":\(ms),\"comment\":\"\(comment)\",\"changed\":\"\(changed)\",\"entry\":{\"id\":\"\(song)\"}}".utf8))
        }
        let stamp: (SubsonicBookmark) -> Double = {
            ISO8601DateFormatter().date(from: $0.changed ?? "")!.timeIntervalSince1970 * 1000
        }
        let songs: [(id: String, start: Double)] = [("A", 0), ("B", 180)]
        let bookmarks = [
            try bookmark("A", 10_000, "2026-10-02T10:00:00Z", comment: "sub:playlist:\(Self.new)"),
            try bookmark("B", 20_000, "2026-10-02T11:00:00Z", comment: "sub:playlist:\(Self.old)"),
        ]
        let key: (String) -> String = { SubsonicProvider.canonicalItemId($0, canonical: true) }
        let pick = try #require(BookmarkProgressMath.resume(bookmarks: bookmarks, itemId: "sub:playlist:\(Self.new)",
                                                           songs: songs, stamp: stamp, key: key))
        #expect(pick.time == 200, "the newer bookmark under the old comment counts for the playlist")
        let fromOld = try #require(BookmarkProgressMath.resume(bookmarks: bookmarks, itemId: "sub:playlist:\(Self.old)",
                                                              songs: songs, stamp: stamp, key: key))
        #expect(fromOld.time == 200, "asked by the old id, the same answer")
        let plain = try #require(BookmarkProgressMath.resume(bookmarks: bookmarks, itemId: "sub:playlist:\(Self.new)",
                                                            songs: songs, stamp: stamp))
        #expect(plain.time == 10, "the precondition: without the key only the exact comment counts")
    }

    /// Two devices bookmarked one playlist, one before the update and one
    /// after it.
    @Test("bookmarks of a playlist under its old and its new identifier are one stand, and a write names the new one", .ownStores)
    @MainActor
    func bookmarksGoThroughTheCanonicalForm() async throws {
        func mark(_ list: String, _ song: String, _ ms: Int, _ hour: Int) -> String {
            #"{"position": \#(ms), "comment": "sub:playlist:\#(list)", "changed": "2026-10-02T\#(hour):00:00Z", "entry": {"id": "\#(song)", "title": "x"}}"#
        }
        let stand = try await navidrome([
            "getPlaylist": #""playlist": {"id": "\#(Self.new)", "name": "P", "entry": [{"id": "s1", "title": "One", "duration": 100}, {"id": "s2", "title": "Two", "duration": 200}]}"#,
            "getBookmarks": #""bookmarks": {"bookmark": [\#(mark(Self.new, "s1", 10_000, 10)), \#(mark(Self.old, "s2", 20_000, 11))]}"#,
        ])
        defer { stand.stop() }
        let progress = try await stand.provider.fetchAllProgress()
        #expect(progress.mapValues(\.currentTime) == ["sub:playlist:\(Self.new)": 120], "old and new comments are read apart")
        // Opened under the id it was stored with, before the update.
        let stored = "sub:playlist:\(Self.old)"
        #expect(try await stand.provider.fetchItemDetail(itemId: stored).userMediaProgress?.currentTime == 120)
        try await stand.provider.updateProgress(itemId: stored, currentTime: 130, duration: 300, isFinished: false)
        #expect(stand.asked("createBookmark").map { $0.query("comment") } == ["sub:playlist:\(Self.new)"], "a bookmark is written with an old id")
    }
}
#endif
