// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// What a Jellyfin server answered one account is not kept for the next
/// one, and what was begun for an account ends with it. Both servers name
/// their titles alike, so nothing but the account tells them apart.
@MainActor
@Suite(.ownStores)
struct JellyfinAccountRowsTests {
    nonisolated private static let list = "jf:playlist:p"
    nonisolated private static let book = "jf:book:" + JellyfinBookFold.foldedRawId(parentId: "folder", album: "Book")

    /// A server whose songs and files are called `name1` and `name2`, a
    /// hundred seconds each. An answer to `held` ("GET /path") waits for the
    /// gate.
    private static func answer(_ stand: JellyfinStand, name: String, holding held: String = "", gate: DispatchSemaphore? = nil) {
        stand.server.reply { request in
            if "\(request.method) \(request.path)" == held, let gate {
                _ = gate.wait(timeout: .now() + 20)
                // Once open it stays open.
                gate.signal()
            }
            guard request.method == "GET" else { return .answer(.status(204)) }
            func items(_ entry: (Int) -> String) -> LoopbackServer.Reply {
                .answer(.json(#"{"Items": [\#(entry(1)), \#(entry(2))], "TotalRecordCount": 2}"#))
            }
            switch request.path {
            case "/Playlists/p/Items":
                return items { #"{"Id": "\#(name)\#($0)", "Name": "\#(name)", "AlbumId": "\#(name)\#($0)", "PlaylistItemId": "entry\#($0)", "RunTimeTicks": 1000000000, "UserData": {"PlayCount": 7}}"# }
            case "/Users/u/Items/folder":
                return .answer(.json(#"{"Id": "folder", "Name": "Book", "Type": "Folder"}"#))
            case "/Users/u/Items/p":
                return .answer(.json(#"{"Id": "p", "Name": "\#(name)"}"#))
            case "/Users/u/Items" where request.query("IncludeItemTypes") == "MusicAlbum":
                return items { #"{"Id": "\#(name)-album\#($0)", "Name": "\#(name)", "Type": "MusicAlbum"}"# }
            case "/Users/u/Items":
                return items { #"{"Id": "\#(name)\#($0)", "Name": "Part \#($0)", "Type": "AudioBook", "ParentId": "folder", "Album": "Book", "IndexNumber": \#($0), "RunTimeTicks": 1000000000, "UserData": {"PlaybackPositionTicks": 300000000}}"# }
            default:
                return .answer(.status(404))
            }
        }
    }

    private static func signIn(to stand: JellyfinStand, as user: String) {
        ProviderShowTests.signIn(to: stand)
        AppStorageKeys.jellyfinUsernameValue = user
    }

    /// `asking` begins at the former server, whose answer to `held` comes
    /// only after the next account took its place and `meanwhile` ran.
    private func acrossAChange(holding held: String,
                               before: @MainActor (JellyfinProvider) async throws -> Void = { _ in },
                               asking: @escaping @MainActor (JellyfinProvider) async -> Void,
                               meanwhile: @MainActor (JellyfinProvider) async throws -> Void = { _ in },
                               then: @MainActor (_ provider: JellyfinProvider, _ former: JellyfinStand, _ next: JellyfinStand) async throws -> Void) async throws {
        let gate = DispatchSemaphore(value: 0)
        let former = try await JellyfinStand.start(), next = try await JellyfinStand.start()
        defer { gate.signal(); former.stop(); next.stop() }
        Self.answer(former, name: "former")
        Self.answer(next, name: "next")
        Self.signIn(to: former, as: "hoerer")
        let provider = former.provider
        provider.reloadConfig()
        try #require(provider.isAvailable, "the precondition: the former account is signed in")
        try await before(provider)
        Self.answer(former, name: "former", holding: held, gate: gate)
        let known = former.server.requests.count
        let task = Task { await asking(provider) }
        await eventually("the former server is asked") {
            former.server.requests.dropFirst(known).contains { "\($0.method) \($0.path)" == held }
        }
        Self.signIn(to: next, as: "andere")
        provider.reloadConfig()
        try #require(provider.isAvailable, "the precondition: the next account is signed in")
        try await meanwhile(provider)
        gate.signal()
        await task.value
        try await then(provider, former, next)
    }

    @Test("a playlist whose songs arrive after a change of account is not known to the next one")
    func aLateTitleIsNotKept() async throws {
        try await acrossAChange(holding: "GET /Playlists/p/Items", asking: { _ = try? await $0.fetchItemDetail(itemId: Self.list) }, then: { provider, _, _ in
            #expect(provider.trackPlayCounts(forItemId: Self.list).isEmpty, "the counts of the former account")
            #expect(provider.libraryItem(forId: Self.list) == nil, "the title of the former account")
            #expect(await provider.songIds(forItemId: Self.list) == ["next1", "next2"])
        })
    }

    @Test("pictures of a playlist that arrive after a change of account are not the next one's")
    func latePicturesAreNotKept() async throws {
        try await acrossAChange(holding: "GET /Playlists/p/Items", asking: { _ = await $0.playlistMosaicCoverIDs(forItemId: Self.list) }, then: { provider, _, _ in
            #expect(await provider.playlistMosaicCoverIDs(forItemId: Self.list) == ["next1", "next2"])
        })
    }

    /// The questions at the listing: albums for a shelf, the books.
    @Test("albums and books that arrive after a change of account are not the next one's, nor their places", arguments: [true, false])
    func lateListingsAreNotKept(ofBooks: Bool) async throws {
        try await acrossAChange(holding: "GET /Users/u/Items", asking: {
            if ofBooks {
                _ = try? await $0.fetchLibraryItems(libraryId: JellyfinProvider.libraryId(booksViewId: "v"))
            } else {
                _ = try? await $0.albumShelf(shelf: .newest, size: 5)
            }
        }, then: { provider, _, _ in
            #expect(provider.cachedAlbumItems.isEmpty)
            #expect(provider.libraryItem(forId: Self.book) == nil)
            // No books library is set up here, so only what was kept answers.
            let kept = try await provider.fetchAllProgress()
            #expect(kept[Self.book] == nil, "the place of the former account stands on the next one's shelf")
        })
    }

    @Test("the titles, places and files met at one account go with it")
    func theRowsGoWithTheirAccount() async throws {
        try await acrossAChange(holding: "GET /Playlists/p/Items", before: { provider in
            _ = try await provider.albumShelf(shelf: .newest, size: 5)
            _ = try await provider.fetchLibraryItems(libraryId: JellyfinProvider.libraryId(booksViewId: "v"))
            _ = try await provider.fetchItemDetail(itemId: Self.book)
            try #require(!provider.cachedAlbumItems.isEmpty && provider.libraryItem(forId: Self.book) != nil, "the precondition")
        }, asking: { _ = await $0.playlistArtistNames(forItemId: Self.list) }, then: { provider, _, next in
            #expect(provider.cachedAlbumItems.isEmpty)
            #expect(try await provider.fetchAllProgress()[Self.book] == nil)
            try await provider.updateProgress(itemId: Self.book, currentTime: 30, duration: 200, isFinished: false)
            #expect(next.written().map(\.id) == ["next1", "next2"], "the place goes to a file of the former account")
        })
    }

    /// The account changes while the files of the book are looked up, or
    /// while the running file is written.
    @Test("the place of a book in several files ends with its account, and the next one's place reaches all its own files",
          arguments: ["GET /Users/u/Items/folder", "POST /UserItems/former1/UserData"])
    func aLateBookPlaceEndsWithItsAccount(held: String) async throws {
        try await acrossAChange(holding: held, asking: {
            try? await $0.updateProgress(itemId: Self.book, currentTime: 30, duration: 200, isFinished: false)
        }, meanwhile: {
            // The next account knows its own files before the late answer.
            _ = try await $0.fetchItemDetail(itemId: Self.book)
        }, then: { provider, former, next in
            #expect(former.written().map(\.id) == ["former1", "former2"], "the place of the former account is lost or cut short")
            #expect(next.written().isEmpty, "a place of the former account reached the next one")
            try await provider.updateProgress(itemId: Self.book, currentTime: 30, duration: 200, isFinished: false)
            #expect(next.written().map(\.id) == ["next1", "next2"], "a file of the next account keeps an old place")
        })
    }

    @Test("the same user under another spelling of the name keeps the titles met in this run")
    func anotherSpellingKeepsTheRows() async throws {
        let stand = try await JellyfinStand.start()
        defer { stand.stop() }
        Self.answer(stand, name: "own")
        Self.signIn(to: stand, as: "hoerer")
        let provider = stand.provider
        provider.reloadConfig()
        _ = try await provider.fetchLibraryItems(libraryId: JellyfinProvider.libraryId(booksViewId: "v"))
        _ = try await provider.fetchItemDetail(itemId: Self.book)
        try #require(provider.libraryItem(forId: Self.book) != nil, "the precondition")
        AppStorageKeys.jellyfinUsernameValue = "Hoerer"
        provider.reloadConfig()
        #expect(provider.libraryItem(forId: Self.book) != nil, "the titles of the account went with its spelling")
    }

    @Test("a removal asked for on one account's list takes out that song, and leaves the next one's list alone")
    func aLateRemovalHoldsItsOwnRows() async throws {
        try await acrossAChange(holding: "GET /Playlists/p/Items", before: {
            _ = try await $0.fetchItemDetail(itemId: Self.list)
        }, asking: { try? await $0.removeSongs(at: [0], fromPlaylistItemId: Self.list) }, meanwhile: {
            _ = try await $0.fetchItemDetail(itemId: Self.list)
        }, then: { provider, former, next in
            let removed = former.server.requests.filter { $0.method == "DELETE" }
            #expect(removed.map { $0.query("EntryIds") } == ["entry1"], "the removal was held against the next account's rows")
            #expect(!next.server.requests.contains { $0.method == "DELETE" })
            #expect(provider.trackPlayCounts(forItemId: Self.list) == [7, 7])
            let asked = next.server.requests.count
            #expect(await provider.songIds(forItemId: Self.list) == ["next1", "next2"])
            #expect(next.server.requests.count == asked + 1, "a playlist is asked anew each time, and once")
        })
    }

    @Test("a play the server of a former account refuses takes no count from the next one")
    func aLateRefusalTakesNoCount() async {
        struct Refused: Error {}
        let book = ScrobbleBook()
        let song: ScrobbleTurn.Song = ("s", 0)
        book.take(account: "first")
        var sent = 0
        let refused = await book.count(song, in: "album", send: { _ in
            // The account changes while the count is on its way, and the
            // next one counts the same song.
            book.take(account: "second")
            _ = await book.count(song, in: "album", send: { _ in sent += 1 })
            throw Refused()
        })
        #expect(refused?.song == "s" && sent == 1, "the precondition")
        _ = await book.count(song, offset: 40, in: "album", send: { _ in sent += 1 })
        #expect(sent == 1, "the song of the next account counts twice")
    }
}
#endif
