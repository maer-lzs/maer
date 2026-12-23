// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A server song shows the cover its server names for it (`coverArt`),
/// not one asked with its own id, and keeps that address across sessions.
struct SongCoverArtMemoTests {
    @Test("The memory learns a song's cover field and says what changed")
    func learnsTheSongsCoverField() {
        var memo = SongCoverArtMemo(server: "https://gonic.example|sim")
        #expect(memo.coverArt(of: "tr-146") == nil)
        #expect(memo.learn(songId: "tr-146", coverArt: "al-40") == .learned(previous: nil))
        #expect(memo.coverArt(of: "tr-146") == "al-40")
        #expect(memo.learn(songId: "tr-146", coverArt: "al-40") == .same, "the same answer again")
        #expect(memo.learn(songId: "tr-146", coverArt: "al-41") == .learned(previous: "al-40"), "the server changed it")
        #expect(memo.learn(songId: "tr-146", coverArt: nil) == .same, "a song without the field keeps what is known")
        #expect(memo.learn(songId: "tr-146", coverArt: "") == .same)
        #expect(memo.coverArt(of: "tr-146") == "al-41")
    }

    @Test("Over the limit the oldest song goes, a held one stays")
    func theCapDropsTheOldestButKeepsHeldSongs() {
        var memo = SongCoverArtMemo(server: "s")
        for i in 0..<SongCoverArtMemo.cap {
            _ = memo.learn(songId: "tr-\(i)", coverArt: "al-\(i)")
        }
        _ = memo.learn(songId: "tr-new", coverArt: "al-new", keeps: { $0 == "tr-0" })
        #expect(memo.order.count == SongCoverArtMemo.cap)
        #expect(memo.coverArt(of: "tr-0") == "al-0", "a downloaded song stays")
        #expect(memo.coverArt(of: "tr-1") == nil, "the oldest not held goes")
        #expect(memo.coverArt(of: "tr-new") == "al-new")
    }

    @Test("The memory outlasts the session and belongs to its server")
    func theMemoryOutlivesTheSessionForItsServer() throws {
        let defaults = try #require(UserDefaults(suiteName: "SongCoverArtMemoTests"))
        defaults.removePersistentDomain(forName: "SongCoverArtMemoTests")
        defer { defaults.removePersistentDomain(forName: "SongCoverArtMemoTests") }
        #expect(SongCoverArtMemo.load(server: "a", defaults: defaults).order.isEmpty, "nothing kept yet")
        var memo = SongCoverArtMemo(server: "a")
        _ = memo.learn(songId: "tr-146", coverArt: "al-40")
        memo.save(defaults: defaults)
        #expect(SongCoverArtMemo.load(server: "a", defaults: defaults).coverArt(of: "tr-146") == "al-40")
        let other = SongCoverArtMemo.load(server: "b", defaults: defaults)
        #expect(other.coverArt(of: "tr-146") == nil, "another server's ids name other songs")
        #expect(other.server == "b")
        defaults.set(Data("kaputt".utf8), forKey: SongCoverArtMemo.storeKey)
        #expect(SongCoverArtMemo.load(server: "a", defaults: defaults).order.isEmpty, "an unreadable memory starts empty")
    }

    @Test("A held memory in another form reads: missing fields empty, the sequence without a gap")
    func aKeptMemoryOfAnotherFormReads() throws {
        func read(_ json: String) throws -> SongCoverArtMemo {
            try JSONDecoder().decode(SongCoverArtMemo.self, from: Data(json.utf8))
        }
        let bare = try read(#"{"server":"a"}"#)
        #expect(bare.server == "a" && bare.order.isEmpty && bare.coverArt(of: "tr-1") == nil)
        let noOrder = try read(#"{"server":"a","coverArt":{"tr-2":"al-2","tr-1":"al-1"}}"#)
        #expect(noOrder.order == ["tr-1", "tr-2"], "songs the order lacks join at its end")
        let messy = try read(#"{"server":"a","order":["tr-1","tr-9","tr-1"],"coverArt":{"tr-1":"al-1"},"later":1}"#)
        #expect(messy.order == ["tr-1"], "each held song once, none without a cover id")
        #expect(messy.coverArt(of: "tr-1") == "al-1")
        var memo = SongCoverArtMemo(server: "a")
        _ = memo.learn(songId: "tr-1", coverArt: "al-1")
        #expect(try JSONDecoder().decode(SongCoverArtMemo.self, from: JSONEncoder().encode(memo)) == memo)
    }

    /// Each answer that hands songs to a surface names a cover of its own
    /// for its song, and the address of the song's cover carries it.
    @Test("the provider asks for a song's cover field and learns it from every answer with songs", .ownStores)
    @MainActor
    func theProviderAsksTheSongsCoverField() async throws {
        func songs(_ id: String) -> String { #"[{"id": "\#(id)", "title": "T", "coverArt": "cover-\#(id)"}]"# }
        let stand = try await SubsonicStand.start([
            "getAlbum": #""album": {"id": "a", "name": "A", "song": \#(songs("album"))}"#,
            "getSongsByGenre": #""songsByGenre": {"song": \#(songs("genre"))}"#,
            "getTopSongs": #""topSongs": {"song": \#(songs("top"))}"#,
            "getRandomSongs": #""randomSongs": {"song": \#(songs("random"))}"#,
            "getPlaylist": #""playlist": {"id": "p", "name": "P", "entry": \#(songs("pool"))}"#,
            "getSong": #""song": {"id": "list", "title": "T", "coverArt": "cover-list"}"#,
            "getScanStatus": #""scanStatus": {"count": 1}"#,
            "search3": #""searchResult3": {"song": \#(songs("search"))}"#])
        defer { stand.stop() }
        let provider = stand.provider
        func cover(_ id: String) -> String? { SubsonicSignInTests.value("id", in: provider.coverURL(forItemId: "sub:song:\(id)")) }
        #expect(cover("album") == "album", "its own id while the server named none")

        _ = try await provider.fetchItemDetail(itemId: "sub:album:a")
        _ = try await provider.genreSongs(genre: "Jazz", offset: 0, size: 10)
        provider.cacheSearchedArtist(MusicArtist(id: "ar", itemId: "sub:artist:ar", name: "Anna", albumCount: 1))
        _ = await provider.topSongs(artistId: "ar", count: 5)
        _ = await provider.shuffleLibrarySongItems(limit: 5)
        _ = await provider.songItems(forItemId: "sub:playlist:p")
        _ = try await provider.search(query: "t")
        #expect(await provider.learnSongCovers(itemIds: ["sub:song:list"]))
        for id in ["album", "genre", "top", "random", "pool", "search", "list"] { #expect(cover(id) == "cover-\(id)", "\(id)") }

        stand.answer("search3", #""searchResult3": {"song": \#(songs("page"))}"#)
        _ = try await provider.songPage(offset: 0, size: 50, sort: .nameAZ)
        #expect(cover("page") == "cover-page", "the song list's page learned no cover")
        _ = await provider.forgetSongCatalog(at: stand.server.url(), user: "hoerer")
    }

    @Test("a pass asks each song once, at most sixty; the server's no is not asked again on this server, a refusal at the door is", .ownStores)
    @MainActor
    func aPassAsksWhatIsUnknown() async throws {
        let stand = try await SubsonicStand.start()
        defer { stand.stop() }
        let provider = stand.provider
        // A door before the server says nothing about the song.
        stand.block("getSong")
        #expect(await !provider.learnSongCovers(itemIds: ["sub:song:1", "sub:song:2"]))
        #expect(stand.asked("getSong").count == 1, "the pass goes on after a failure that is no answer")
        stand.block("getSong", false)
        // The server knows no such song.
        stand.refuse("getSong")
        #expect(await !provider.learnSongCovers(itemIds: ["sub:song:1", "sub:song:1", "sub:song:2"]))
        #expect(stand.asked("getSong").count == 3, "a song is asked once, and again after a refusal at the door")
        #expect(await !provider.learnSongCovers(itemIds: ["sub:song:1", "sub:song:2"]))
        #expect(stand.asked("getSong").count == 3, "a song without an answer is asked at every look")
        // The settings name another server: what this one did not know says
        // nothing about it.
        AppStorageKeys.subsonicServerURLValue = "https://next.example"
        #expect(await !provider.learnSongCovers(itemIds: ["sub:song:1"]))
        #expect(stand.asked("getSong").count == 4, "the next server inherits the answers of this one")
        #expect(await !provider.learnSongCovers(itemIds: (100..<180).map { "sub:song:\($0)" }))
        #expect(stand.asked("getSong").count == 4 + SubsonicProvider.songCoverPassLimit)
    }

    /// A song the server did not answer for is skipped by the next passes
    /// of the same server; another server, or none after signing out,
    /// inherits nothing.
    @Test("The next pass does not ask for a song without an answer, another server does not inherit it")
    func anUnansweredSongIsNotAskedAgain() {
        var silent = UnansweredSongs(server: "https://a.example|sim")
        silent.note(["tr-2"])
        let ask = { (set: UnansweredSongs) in
            UnansweredSongs.toAsk(["tr-1", "tr-2", "tr-3", "tr-1", "tr-4"], known: { $0 == "tr-3" },
                                  asking: [], unanswered: set, limit: 60)
        }
        #expect(ask(silent) == ["tr-1", "tr-4"], "each once, without the learned and the unanswered")
        #expect(ask(silent.belonging(to: "https://a.example|sim")) == ["tr-1", "tr-4"], "the same server keeps the set")
        let other = silent.belonging(to: "https://b.example|sim")
        #expect(!other.contains("tr-2") && other.server == "https://b.example|sim", "another server starts empty")
        #expect(ask(other) == ["tr-1", "tr-2", "tr-4"])
        #expect(silent.belonging(to: "|").ids.isEmpty, "signed out, no server inherits it")
        #expect(UnansweredSongs.toAsk(["tr-1", "tr-2"], known: { _ in false }, asking: ["tr-1"],
                                      unanswered: UnansweredSongs(server: "s"), limit: 60) == ["tr-2"],
                "a song a running pass asks is not asked twice")
        #expect(UnansweredSongs.toAsk((1...80).map { "tr-\($0)" }, known: { _ in false }, asking: [],
                                      unanswered: UnansweredSongs(server: "s"), limit: 60).count == 60)
        var full = UnansweredSongs(server: "s")
        full.note((0...UnansweredSongs.cap).map { "tr-\($0)" })
        #expect(full.ids.count == UnansweredSongs.cap, "the set stays within its cap")
    }

    /// The set notes what the server answered and nothing else: leaving a
    /// page cancels the pass, and a network that does not carry the question
    /// says nothing about the song.
    @Test("No answer means: the server says the song does not exist; cancellation, network and an overloaded server note nothing")
    func onlyTheServersReplyNotesASong() {
        typealias Failure = SubsonicClient.SubsonicError
        let table: [(Error, Bool)] = [
            (Failure.http(404), true),
            (Failure.http(410), true),
            (Failure.api(code: 70, message: "not found"), true),
            (Failure.decoding, true),
            // A busy or failing server, or another code of its own, says
            // nothing about the song.
            (Failure.http(429), false),
            (Failure.http(500), false),
            (Failure.http(503), false),
            (Failure.http(401), false),
            (Failure.api(code: 0, message: "generic"), false),
            (Failure.api(code: 50, message: "not authorized"), false),
            (Failure.network, false),
            (Failure.blockedHere, false),
            (Failure.badURL, false),
            (Failure.keySignInNeedsEncryption, false),
            (CancellationError(), false),
            (URLError(.cancelled), false),
            (URLError(.notConnectedToInternet), false),
        ]
        for (error, noted) in table {
            #expect(SubsonicClient.isServersAnswer(error) == noted, "\(error)")
        }
    }

    /// The line that ends a pass names the failure by its case and number,
    /// never by the server's message.
    @Test("the line at the end of a pass names the case and number, never the server's text")
    func theEndOfAPassNamesItsReason() {
        typealias Failure = SubsonicClient.SubsonicError
        let table: [(Error, String)] = [
            (Failure.http(503), "http=503"),
            (Failure.api(code: 0, message: "secret at host"), "api=0"),
            (Failure.network, "network"),
            (Failure.decoding, "decoding"),
            (URLError(.timedOut), "urlError=-1001"),
        ]
        for (error, name) in table {
            #expect(SubsonicClient.logName(error) == name, "\(error)")
        }
    }

    @Test("A held song list without a cover field still reads, with a field it carries it")
    func aKeptSongListWithoutTheCoverFieldReads() throws {
        let old = #"{"entries":[{"id":"tr-146","title":"Lied","albumId":"al-40","duration":200,"playCount":3}],"wholeAt":1000,"serverCount":1}"#
        let kept = try JSONDecoder().decode(SongCatalog.self, from: Data(old.utf8))
        #expect(kept.entries.map(\.id) == ["tr-146"])
        #expect(kept.entries.first?.coverArt == nil, "an old list shows without a cover until it is loaded again")
        #expect(kept.entries.first?.playCount == 3)
        var entry = try #require(kept.entries.first)
        entry.coverArt = "al-40"
        let next = SongCatalog(entries: [entry], wholeAt: 2000, serverCount: 1, serverLastScan: nil)
        let read = try JSONDecoder().decode(SongCatalog.self, from: JSONEncoder().encode(next))
        #expect(read == next)
        #expect(read.entries.first?.coverArt == "al-40")
    }

    @Test("An entry of the song list with a cover field shows that cover, without a field the known one stays")
    func aSongListEntryWithTheFieldShowsItsCover() throws {
        let entry = SongCatalog.Entry(id: "tr-146", title: "Lied", artist: nil, album: nil, albumId: "al-40",
                                      duration: nil, created: nil, played: nil, playCount: nil, coverArt: "al-40")
        let bare = SongCatalog.Entry(id: "tr-7", title: "Alt", artist: nil, album: nil, albumId: nil,
                                     duration: nil, created: nil, played: nil, playCount: nil)
        let page = [entry, bare].map(SubsonicProvider.topSong(from:))
        #expect(page.map(\.id) == ["sub:song:tr-146", "sub:song:tr-7"])
        let named = SubsonicProvider.pageCoverArt(page)
        #expect(named.map(\.songId) == ["tr-146", "tr-7"])
        var memo = SongCoverArtMemo(server: "https://gonic.example|sim")
        _ = memo.learn(songId: "tr-7", coverArt: "al-9")
        for song in named { _ = memo.learn(songId: song.songId, coverArt: song.coverArt) }
        #expect(memo.coverArt(of: "tr-146") == "al-40", "the cover the server named, not the song id")
        #expect(memo.coverArt(of: "tr-7") == "al-9", "an entry kept without the field keeps what is known")
        #expect(memo.order == ["tr-7", "tr-146"])
    }
}
#endif
