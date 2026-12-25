// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// What reaches a music server as a play while an album of two songs runs,
/// sent by the app's own providers.
@MainActor
@Suite(.ownStores)
struct ScrobbleProviderTests {
    private static let subsonicAlbum = #""album": {"id": "a", "name": "A", "song": [{"id": "s1", "title": "One", "duration": 200}, {"id": "s2", "title": "Two", "duration": 200}]}"#

    private static func jellyfin() async throws -> JellyfinStand {
        try await JellyfinStand.start([
            "/Users/u/Items?ParentId=a": #"{"Items": [{"Id": "s1", "Name": "One", "RunTimeTicks": 2000000000}, {"Id": "s2", "Name": "Two", "RunTimeTicks": 2000000000}]}"#])
    }

    /// The songs a Jellyfin server was told are played, taken or refused.
    private static func played(_ stand: JellyfinStand) -> [String] {
        stand.server.requests.filter { $0.method == "POST" && $0.path.hasPrefix("/Users/u/PlayedItems/") }
            .map { String($0.path.split(separator: "/").last ?? "") }
    }

    private static func run(_ provider: any AudioProvider, _ itemId: String, at seconds: Double) async {
        try? await provider.updateProgress(itemId: itemId, currentTime: seconds, duration: 400, isFinished: false)
    }

    @Test("a song counts once on its server however often its place is written, and the next one as it starts")
    func aSongCountsOnce() async throws {
        let sub = try await SubsonicStand.start(["getAlbum": Self.subsonicAlbum])
        let jf = try await Self.jellyfin()
        defer { sub.stop(); jf.stop() }
        _ = try await sub.provider.fetchItemDetail(itemId: "sub:album:a")
        _ = try await jf.provider.fetchItemDetail(itemId: "jf:album:a")
        for seconds in [10.0, 40, 70, 230, 260] {
            await Self.run(sub.provider, "sub:album:a", at: seconds)
            await Self.run(jf.provider, "jf:album:a", at: seconds)
        }
        #expect(sub.asked("scrobble").map { $0.query("id") } == ["s1", "s2"])
        #expect(Self.played(jf) == ["s1", "s2"])
    }

    /// Jellyfin raises the number of plays only for a play that names its
    /// moment. It reads a moment in universal time as it is, and keeps it as
    /// the date of the last play.
    @Test("a play at Jellyfin names the moment it was heard, in universal time, also when the song is heard again")
    func aPlayNamesItsMoment() async throws {
        let jf = try await Self.jellyfin()
        defer { jf.stop() }
        _ = try await jf.provider.fetchItemDetail(itemId: "jf:album:a")
        let before = Date()
        for _ in 1...2 {
            jf.provider.notePlaybackStarted(itemId: "jf:album:a")
            await Self.run(jf.provider, "jf:album:a", at: 1)
            await Self.run(jf.provider, "jf:album:a", at: 40)
        }
        let after = Date()
        try #require(Self.played(jf) == ["s1", "s1"])
        let sent = jf.server.requests.filter { $0.path == "/Users/u/PlayedItems/s1" }.map { $0.query("datePlayed") ?? "" }
        #expect(sent.allSatisfy { $0.hasSuffix("Z") }, "\(sent)")
        let moments = sent.compactMap { ServerTimestamp.date($0) }
        try #require(moments.count == 2, "a play without its moment: \(sent)")
        #expect(moments[0] <= moments[1])
        #expect(moments[0].timeIntervalSince(before) > -0.01 && moments[1].timeIntervalSince(after) < 0.01)
    }

    @Test("a moment for Jellyfin is ISO 8601 in universal time, whatever zone, calendar and clock the device has")
    func aMomentIsUniversal() {
        #expect(JellyfinClient.moment(Date(timeIntervalSince1970: 1_798_145_045.25)) == "2026-12-24T20:44:05.250Z")
        #expect(JellyfinClient.moment(Date(timeIntervalSince1970: 1_782_864_000)) == "2026-07-01T00:00:00.000Z")
    }

    @Test("a count refused for its song is asked again at the next write, one refused at the door waits and is not sent at every write")
    func aRefusedCountIsAskedAgain() async throws {
        let sub = try await SubsonicStand.start(["getAlbum": Self.subsonicAlbum])
        let jf = try await Self.jellyfin()
        defer { sub.stop(); jf.stop() }
        _ = try await sub.provider.fetchItemDetail(itemId: "sub:album:a")
        _ = try await jf.provider.fetchItemDetail(itemId: "jf:album:a")
        for refuses in [true, false, false] {
            sub.refuse("scrobble", refuses)
            jf.block("/Users/u/PlayedItems/s1", refuses)
            await Self.run(sub.provider, "sub:album:a", at: 10)
            await Self.run(jf.provider, "jf:album:a", at: 10)
        }
        #expect(sub.asked("scrobble").map { $0.query("id") } == ["s1", "s1"])
        #expect(Self.played(jf) == ["s1"])
    }

    /// Every visit of Start reads the progress, and that read fetches the
    /// detail of each bookmarked album.
    @Test("a read of the progress does not count the running song again")
    func aProgressReadCountsNothing() async throws {
        let stand = try await SubsonicStand.start([
            "getAlbum": Self.subsonicAlbum,
            "getBookmarks": #""bookmarks": {"bookmark": [{"position": 10000, "comment": "sub:album:a", "changed": "2026-01-01T00:00:00Z", "entry": {"id": "s1", "title": "One"}}]}"#])
        defer { stand.stop() }
        _ = try await stand.provider.fetchItemDetail(itemId: "sub:album:a")
        await Self.run(stand.provider, "sub:album:a", at: 10)
        let read = stand.asked("getAlbum").count
        _ = try await stand.provider.fetchAllProgress()
        #expect(stand.asked("getAlbum").count > read, "the precondition: the read fetched the album")
        await Self.run(stand.provider, "sub:album:a", at: 40)
        #expect(stand.asked("scrobble").map { $0.query("id") } == ["s1"], "one play more on the server per visit of Start")
    }
}
#endif
