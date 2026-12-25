// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A row of the listening history opens its target: a book row the book, a
/// song row the song's album. A row that cannot open says why.
struct ListenHistoryTargetTests {
    private func entry(_ id: String, _ family: ListenHistory.Family) -> ListenHistory.Entry {
        ListenHistory.Entry(id: id, family: family, title: "T", subtitle: "S", heardAt: 1_800_000_000_000, unheardAt: nil)
    }

    @Test("Row target: book on the shelf, catalog album, server song, and a reason instead of silence")
    func everyRowHasATargetOrAReason() {
        let T = ListenHistory.self
        // A book: on the shelf it opens, gone from it says so.
        #expect(T.target(of: entry("li_book1", .book), onShelf: true, sourceConfigured: true) == .book(itemId: "li_book1"))
        #expect(T.target(of: entry("li_book1", .book), onShelf: false, sourceConfigured: true) == .unavailable(.notInLibrary))
        // A catalog book opens its detail page from its id: it never stands
        // in the shelf's entries, so the shelf is not asked.
        for id in ["lv:123", "lva:radioplay", "gut:84"] {
            for onShelf in [true, false] {
                #expect(T.target(of: entry(id, .book), onShelf: onShelf, sourceConfigured: false) == .catalogBook(itemId: id))
            }
        }
        // A catalog song opens its release; a title of one song is its own.
        let track = CatalogSongID.make(album: "lva:release", index: 3)
        #expect(T.target(of: entry(track, .music), onShelf: false, sourceConfigured: false) == .catalogAlbum(itemId: "lva:release"))
        #expect(T.target(of: entry("jam:991", .music), onShelf: false, sourceConfigured: false) == .catalogAlbum(itemId: "jam:991"))
        // A server song asks its server for the album, once it is set up here.
        #expect(T.target(of: entry("sub:song:s1", .music), onShelf: false, sourceConfigured: true) == .serverSong(itemId: "sub:song:s1"))
        #expect(T.target(of: entry("jf:song:j1", .music), onShelf: false, sourceConfigured: true) == .serverSong(itemId: "jf:song:j1"))
        #expect(T.target(of: entry("sub:song:s1", .music), onShelf: false, sourceConfigured: false)
                == .unavailable(.sourceNotConfigured(source: "sub:")))
        // Nobody knows the id: a reason, not silence.
        #expect(T.target(of: entry("zzz:1", .music), onShelf: false, sourceConfigured: true) == .unavailable(.unknownSource))
    }

    /// The opener over a router of its own: which page each row opens, and
    /// what the page says when none does.
    @MainActor
    private func open(_ entry: ListenHistory.Entry, onShelf: Bool = false, isConfigured: Bool = false,
                      album: @escaping (String) throws -> LibraryItem? = { _ in nil })
        async -> (outcome: ListenHistoryOpen.Outcome, routed: [String]) {
        let router = PlayerSourceRouter()
        var routed: [String] = []
        router.handler = { routed.append($0.logged) }
        let outcome = await ListenHistoryOpen.open(entry, router: router, onShelf: { _ in onShelf },
                                                   isConfigured: { _ in isConfigured }, albumOfSong: { try album($0) })
        return (outcome, routed)
    }

    @MainActor
    @Test("a played catalog audiobook opens its page, a book on the shelf its own, a server book off the shelf says the reason")
    func theOpenerOpensACatalogBook() async {
        for id in ["lv:1", "lva:2"] {
            let catalog = await open(entry(id, .book))
            #expect(catalog.outcome == .opened && catalog.routed == [PlayerSourceTarget.catalogBook(itemId: id).logged], "\(catalog)")
        }
        let onShelf = await open(entry("li_1", .book), onShelf: true)
        #expect(onShelf.outcome == .opened && onShelf.routed == [PlayerSourceTarget.book(itemId: "li_1").logged], "\(onShelf)")
        let gone = await open(entry("li_1", .book))
        #expect(gone.outcome == .unavailable(.notInLibrary) && gone.routed.isEmpty, "\(gone)")
        let song = await open(entry(CatalogSongID.make(album: "lva:release", index: 3), .music))
        #expect(song.outcome == .opened && song.routed == [PlayerSourceTarget.catalogAlbum(itemId: "lva:release").logged], "\(song)")
        // As the page calls it: the app's own shelf holds no such book.
        let asThePage = await ListenHistoryOpen.open(entry("li_gone_\(UUID().uuidString)", .book), router: PlayerSourceRouter())
        #expect(asThePage == .unavailable(.notInLibrary), "the opener does not ask the app's shelf: \(asThePage)")
    }

    @MainActor
    @Test("a server song opens the album its server names; without one, after a failed question and after a cancelled tap nothing opens")
    func aServerSongOpensItsAlbum() async {
        let row = entry("sub:song:s1", .music)
        let found = await open(row, isConfigured: true) { LibraryItem(id: "sub:album:of-\($0)", media: nil, addedAt: nil) }
        #expect(found.outcome == .opened && found.routed == [PlayerSourceTarget.musicAlbum(LibraryItem(id: "sub:album:of-sub:song:s1", media: nil, addedAt: nil)).logged],
                "\(found)")
        let none = await open(row, isConfigured: true)
        #expect(none.outcome == .unavailable(.notInLibrary) && none.routed.isEmpty, "a song without an album is silent")
        let failed = await open(row, isConfigured: true) { _ in throw URLError(.timedOut) }
        #expect(failed.outcome == .failed(ErrorSentence.of(URLError(.timedOut))) && failed.routed.isEmpty, "a failed question is silent")
        let left = await open(row, isConfigured: true) { _ in throw CancellationError() }
        #expect(left.outcome == .cancelled && left.routed.isEmpty)
    }

    /// The answer came after the page was left: it closed the player and
    /// changed the tab under the person.
    @MainActor
    @Test("a server that answers after the tap ended opens nothing")
    func aLateAnswerOpensNothing() async {
        let row = entry("sub:song:s1", .music)
        let tap = Task {
            await self.open(row, isConfigured: true) {
                withUnsafeCurrentTask { $0?.cancel() }
                return LibraryItem(id: "sub:album:of-\($0)", media: nil, addedAt: nil)
            }
        }
        let late = await tap.value
        #expect(late.outcome == .cancelled && late.routed.isEmpty, "\(late)")
    }

    /// The stack finds a page by the type of the value pushed, so the type
    /// is part of the answer.
    @MainActor
    @Test("a catalog book pushes the one detail page, in the audiobooks tab; a library book pushes its id")
    func theHandlerPushesTheCatalogBookPage() {
        let catalog = PlayerSourceTarget.catalogBook(itemId: "lv:1")
        #expect(catalog.route as? FreeAudiobooksRoute == .catalogBook(itemId: "lv:1"))
        #expect(catalog.tab == .audiobooks)
        #expect(PlayerSourceTarget.book(itemId: "li_1").route as? String == "li_1")
        #expect(PlayerSourceTarget.podcastShow(feedURL: "f").route as? PodcastRoute == .show(feedURL: "f"))
        #expect(PlayerSourceTarget.podcastEpisode(itemId: "e").route as? PodcastRoute == .episode(itemId: "e"))
        #expect(PlayerSourceTarget.podcastLatest.route as? PodcastRoute == .latestAll)
        #expect(PlayerSourceTarget.catalogAlbum(itemId: "lva:2").route as? MusicRoute == .catalogAlbum("lva:2"))
    }

    @MainActor
    @Test("the page says a sentence for a row that leads nowhere and for a failed question, and none after an opened page or a cancelled tap")
    func thePageOpensEveryRow() {
        #expect(ListenHistoryOpen.sentence(for: .unavailable(.notInLibrary)) == MaerPlaylistPage.reasonText(.notInLibrary))
        #expect(ListenHistoryOpen.sentence(for: .failed("The server did not answer")) == "The server did not answer")
        #expect(ListenHistoryOpen.sentence(for: .opened) == nil)
        #expect(ListenHistoryOpen.sentence(for: .cancelled) == nil)
    }

    /// Both servers answer the album of a song from the song itself. That the
    /// union asks the server the id names is held by
    /// `MusicUnionTests.idsGoToTheirServer`.
    @MainActor
    @Test("both servers name the album of a song from the song; a song without one has none")
    func bothServersNameTheAlbum() throws {
        let read = JSONDecoder()
        let ofSubsonic = try read.decode(SubsonicSong.self, from: Data(#"{"id":"s1","album":"Seed","albumId":"a1","artist":"X"}"#.utf8))
        let subsonic = try #require(SubsonicProvider.album(naming: ofSubsonic))
        #expect(subsonic.id == "sub:album:a1" && subsonic.media?.metadata?.title == "Seed" && subsonic.media?.metadata?.authorName == "X")
        let ofJellyfin = try read.decode(JFItem.self, from: Data(#"{"Id":"s2","Album":"Leaf","AlbumId":"a2","AlbumArtist":"Y"}"#.utf8))
        let jellyfin = try #require(JellyfinProvider.album(naming: ofJellyfin))
        #expect(jellyfin.id == "jf:album:a2" && jellyfin.media?.metadata?.title == "Leaf" && jellyfin.media?.metadata?.authorName == "Y")
        let loose = try read.decode(SubsonicSong.self, from: Data(#"{"id":"s3"}"#.utf8))
        #expect(SubsonicProvider.album(naming: loose) == nil)
        // Not a song: nothing to ask.
        #expect(SubsonicProvider.id("sub:album:a1", kind: "song") == nil)
        #expect(JellyfinProvider.id("jf:album:a1", kind: "song") == nil)
    }

    @Test("a Subsonic server is asked for the song by its id, and the album its answer names comes back")
    @MainActor func subsonicNamesTheAlbumOfASong() async throws {
        let stand = try await SubsonicStand.start(["getSong": #""song": {"id": "s1", "title": "One", "album": "Seed", "albumId": "a1", "artist": "X"}"#])
        defer { stand.stop() }
        let album = try #require(await stand.provider.album(ofSong: "sub:song:s1"))
        #expect(album.id == "sub:album:a1" && album.media?.metadata?.title == "Seed")
        #expect(stand.asked("getSong").map { $0.query("id") } == ["s1"])
        stand.refuse("getSong")
        await #expect(throws: (any Error).self, "a refusal reads like a song without an album") {
            _ = try await stand.provider.album(ofSong: "sub:song:s1")
        }
    }

    @Test("a Jellyfin server is asked for the song by its id, and the album its answer names comes back")
    @MainActor func jellyfinNamesTheAlbumOfASong() async throws {
        let stand = try await JellyfinStand.start(["/Users/u/Items/s2": #"{"Id": "s2", "Name": "Two", "Album": "Leaf", "AlbumId": "a2", "AlbumArtist": "Y"}"#])
        defer { stand.stop() }
        let album = try #require(await stand.provider.album(ofSong: "jf:song:s2"))
        #expect(album.id == "jf:album:a2" && album.media?.metadata?.title == "Leaf")
        #expect(stand.server.requests.map(\.path).contains("/Users/u/Items/s2"))
        stand.block("/Users/u/Items/s2")
        await #expect(throws: (any Error).self, "a refusal reads like a song without an album") {
            _ = try await stand.provider.album(ofSong: "jf:song:s2")
        }
    }
}
#endif
