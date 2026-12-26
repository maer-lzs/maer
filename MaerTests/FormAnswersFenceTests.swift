// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Security
import Testing
@testable import Maer

/// The surfaces answer the form questions by their one rule.
@MainActor
struct FormAnswersFenceTests {
    private static func code(_ path: String) throws -> String {
        try FetchAnswerTests.squeezedSource(path)
    }

    /// The text of `name` in `path`, from its declaration to the next one.
    private static func type(_ name: String, in path: String, until next: String) throws -> String {
        let text = try code(path)
        let start = try #require(text.range(of: name))
        let end = text.range(of: next, range: start.upperBound..<text.endIndex)?.lowerBound ?? text.endIndex
        return String(text[start.lowerBound..<end])
    }

    @Test("a new bookmark is named by the chapter the player names at that time, in a gap by the time")
    func bookmarkTitleByTheRule() {
        let player = PlayerViewModel(provider: MockProvider(), stats: OwnStats.make())
        player.chapters = [ABSChapter(id: 0, start: 0, end: 100, title: "One"), ABSChapter(id: 1, start: 200, end: 300, title: "Two")]
        let sheet = BookmarksSheet(viewModel: player)
        #expect(sheet.defaultTitle(for: 50) == "One")
        #expect(sheet.defaultTitle(for: 250) == "Two")
        #expect(sheet.defaultTitle(for: 150) == ClockText.position(150))
    }

    /// The server of a song, answering what it is told to.
    private final class LyricsHost {
        var lyrics: SongLyrics?
        var online = false
        var asked: [String] = []
    }

    @Test("a lyrics round offline keeps nothing, an answered one is not asked again", .ownStores)
    func lyricsMemoryByTheRule() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let host = LyricsHost()
        let service = LyricsService(askServer: { _, songId in host.asked.append(songId); return host.lyrics },
                                    isConnected: { host.online }, folder: folder.url)
        func ask() async -> SongLyrics? {
            await service.lyrics(songId: "s1", itemId: "sub:song:s1", artist: nil, title: nil, duration: 60)
        }
        #expect(await ask() == nil)
        host.lyrics = SongLyrics(synced: false, lines: [LyricsLine(start: nil, text: "One line")])
        #expect(await ask()?.lines.map(\.text) == ["One line"], "the round offline was kept as a no")
        host.lyrics = nil
        #expect(await ask()?.lines.map(\.text) == ["One line"], "the lyrics found were not kept")
        #expect(host.asked == ["s1", "s1"], "a kept answer was asked again: \(host.asked)")
    }

    @Test("an entry of the history is headed with the source its run reached, else with its service")
    func progressPassNamesItsSource() {
        func entry(_ source: String?) -> SyncHistoryEntry {
            SyncHistory.entry(service: .absProgress, direction: .up, counters: [], duration: 1, source: source, deviceId: "d")
        }
        #expect(SyncHistory.heading(of: entry("Jellyfin"), service: "Audiobookshelf") == "Jellyfin")
        #expect(SyncHistory.heading(of: entry(nil), service: "Audiobookshelf") == "Audiobookshelf")
    }

    @Test("pulling to refresh renews the covers of every shelf, Recently Played too")
    func refreshRenewsRecentCovers() async {
        func title(_ id: String) -> LibraryItem { LibraryItem(id: id, media: nil, addedAt: nil) }
        let album = title("sub:album:a"), newest = title("sub:album:n"), recent = title("sub:album:r")
        let model = MusicViewModel(source: MusicSource(
            albumsPage: { _, _, _ in [album] },
            shelf: { shelf, _ in [shelf == .newest ? newest : recent] },
            artists: { [] }, playlists: { [] }))
        await model.reload()
        await eventually("the shelves stand") { model.coversToRenew().count == 3 }
        #expect(Set(model.coversToRenew().map(\.id)) == ["sub:album:a", "sub:album:n", "sub:album:r"])
    }

    @Test("the playlists of the music place are the server's and Mär's in one list, newest change first, a Mär list with its capsule")
    func playlistsPageIsMixed() {
        func server(_ id: String, changedMs: Double) -> PlaylistCardSource {
            .server(MusicPlaylist(id: id, itemId: "sub:playlist:\(id)", name: id, songCount: 2, duration: nil, changedAt: changedMs))
        }
        // The store of the lists keeps seconds, a server list milliseconds.
        let own = PlaylistCardSource.device(MaerPlaylists.Playlist(id: "maerpl:own", name: "Own", updatedAt: 2_000, itemIds: []))
        let row = SharedRows.musicPlaylists(of: [server("old", changedMs: 1_000_000), server("new", changedMs: 3_000_000)], and: [own])
        #expect(row.map(\.title) == ["new", "Own", "old"])
        #expect(row.map { $0.placeCapsule != nil } == [false, true, false])
    }

    @Test("an export that cannot be written gives the sentence and no file")
    func exportSaysItFailed() throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        // A file stands where the folder of exports would be made.
        let taken = try folder.write(Data("x".utf8), to: "exports")
        let export = LocalAddress.export("<opml/>", folder: taken)
        #expect(export.file == nil)
        #expect(export.sentence?.hasPrefix(String(localized: "Export failed.")) == true, "\(export)")
    }

    @Test("a sign-in of a premium feed the keychain does not take gives the sentence with its code, a landed one none", .ownStores)
    func premiumSheetSaysNotStored() throws {
        let own = try #require(OwnStores.current)
        let feed = "feed-1"
        own.keychain.refuseWrites(errSecInteractionNotAllowed)
        #expect(PodcastFeedAuth.refusal(storing: feed, user: "u", password: "p")
                == ErrorSentence.notStored(status: errSecInteractionNotAllowed))
        own.keychain.refuseWrites(errSecSuccess)
        #expect(PodcastFeedAuth.refusal(storing: feed, user: "u", password: "p") == nil)
        #expect(PodcastFeedAuth.signInHeld(feedKey: feed) == true)
    }

}
#endif
