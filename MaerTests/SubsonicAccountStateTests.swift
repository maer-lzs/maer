// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// What a Subsonic server answered one account stands with that account.
/// Both servers name their titles alike, as two Navidromes with the same
/// music do, so nothing but the account tells them apart.
@MainActor
@Suite(.ownStores)
struct SubsonicAccountStateTests {
    private static let album = "sub:album:a", list = "sub:playlist:p"

    /// Answers with songs called `song1` and `song2`, a hundred seconds
    /// each, and holds its answers to `held` until the gate opens.
    private static func answer(_ stand: SubsonicStand, song: String, holding held: String = "", gate: DispatchSemaphore? = nil) {
        stand.server.reply { request in
            let endpoint = SubsonicStand.endpoint(request)
            if endpoint == held, let gate {
                _ = gate.wait(timeout: .now() + 20)
                // Once open it stays open.
                gate.signal()
            }
            let songs = (1...2).map {
                #"{"id": "\#(song)\#($0)", "title": "\#(song)\#($0)", "artist": "\#(song)", "coverArt": "\#(song)\#($0)", "albumId": "\#(song)\#($0)", "duration": 100, "playCount": 7}"#
            }.joined(separator: ", ")
            let inner = switch endpoint {
            case "getAlbum": #", "album": {"id": "a", "name": "\#(song)", "song": [\#(songs)]}"#
            case "getPlaylist": #", "playlist": {"id": "p", "name": "\#(song)", "entry": [\#(songs)]}"#
            case "getAlbumList2": #", "albumList2": {"album": [{"id": "\#(song)-album", "name": "\#(song)"}]}"#
            case "getRandomSongs": #", "randomSongs": {"song": [\#(songs)]}"#
            default: ""
            }
            return .answer(.json(#"{"subsonic-response": {"status": "ok", "version": "1.16.1"\#(inner)}}"#))
        }
    }

    private static func signIn(to stand: SubsonicStand, as user: String) {
        AppStorageKeys.subsonicServerURLValue = stand.server.url().absoluteString
        AppStorageKeys.subsonicUsernameValue = user
        AppStorageKeys.setSubsonicPassword("geheim-42")
        AppStorageKeys.subsonicEnabledValue = true
    }

    /// `asking` begins at the former server, whose answer to `held` comes
    /// only after the next account took its place.
    private func acrossAChange(holding held: String, asking: @escaping @MainActor (SubsonicProvider) async -> Void,
                               then: @MainActor (_ provider: SubsonicProvider, _ former: SubsonicStand, _ next: SubsonicStand) async throws -> Void) async throws {
        let gate = DispatchSemaphore(value: 0)
        let former = try await SubsonicStand.start(), next = try await SubsonicStand.start()
        defer { gate.signal(); former.stop(); next.stop() }
        Self.answer(former, song: "former", holding: held, gate: gate)
        Self.answer(next, song: "next")
        Self.signIn(to: former, as: "hoerer")
        let provider = former.provider
        let task = Task { await asking(provider) }
        await eventually("the former server is asked") { !former.asked(held).isEmpty }
        Self.signIn(to: next, as: "andere")
        provider.reloadConfig()
        try #require(provider.isAvailable, "the precondition: the next account is signed in")
        gate.signal()
        await task.value
        try await then(provider, former, next)
    }

    @Test("a title whose songs arrive after a change of account is not known to the next one, and its place names the next one's song")
    func aLateTitleStaysWithItsAccount() async throws {
        try await acrossAChange(holding: "getAlbum") { _ = try? await $0.fetchItemDetail(itemId: Self.album) } then: { provider, _, next in
            #expect(provider.trackPlayCounts(forItemId: Self.album).isEmpty, "the counts of the former account")
            #expect(provider.libraryItem(forId: Self.album) == nil, "the title of the former account")
            // A place out of the queue, for the next account.
            try await provider.updateProgress(itemId: Self.album, currentTime: 150, duration: 200, isFinished: false)
            #expect(next.asked("createBookmark").map { $0.query("id") } == ["next2"], "the place names a song of the former account")
            #expect(await provider.songIds(forItemId: Self.album) == ["next1", "next2"])
        }
    }

    @Test("a place on its way ends with the account it began with, and teaches the next one no songs")
    func aLateWriteStaysWithItsAccount() async throws {
        try await acrossAChange(holding: "getAlbum") {
            try? await $0.updateProgress(itemId: Self.album, currentTime: 50, duration: 200, isFinished: false)
        } then: { provider, former, next in
            #expect(former.asked("createBookmark").map { $0.query("id") } == ["former1"], "the place of the former account is lost")
            #expect(next.asked("createBookmark").isEmpty && next.asked("scrobble").isEmpty,
                    "a place of the former account reached the next one")
            try await provider.updateProgress(itemId: Self.album, currentTime: 150, duration: 200, isFinished: false)
            #expect(next.asked("createBookmark").map { $0.query("id") } == ["next2"], "the player's songs are those of the former account")
            #expect(next.asked("deleteBookmark").isEmpty)
        }
    }

    /// The questions whose answers are kept beside the songs of a title.
    nonisolated enum Kept: String, CaseIterable, Sendable {
        case albums = "getAlbumList2", pool = "getRandomSongs", pictures = "getPlaylist"

        @MainActor func ask(_ provider: SubsonicProvider) async {
            switch self {
            case .albums: _ = try? await provider.albumShelf(shelf: .newest, size: 5)
            case .pool: _ = await provider.shuffleLibrarySongItems(limit: 5)
            case .pictures: _ = await provider.playlistMosaicCoverIDs(forItemId: "sub:playlist:p")
            }
        }
    }

    @Test("albums, songs and pictures that arrive after a change of account are not the next one's", arguments: Kept.allCases)
    func lateRowsStayWithTheirAccount(_ kept: Kept) async throws {
        try await acrossAChange(holding: kept.rawValue) { await kept.ask($0) } then: { provider, _, _ in
            #expect(provider.cachedAlbumItems.isEmpty)
            #expect(provider.libraryItem(forId: "sub:song:former1") == nil)
            #expect(await provider.playlistMosaicCoverIDs(forItemId: Self.list) == ["next1", "next2"])
        }
    }

    @Test("a reload of the settings for the same account keeps the titles met in this run, and an answer on its way still counts")
    func aReloadKeepsTheAccountsTitles() async throws {
        let gate = DispatchSemaphore(value: 0)
        let stand = try await SubsonicStand.start()
        defer { gate.signal(); stand.stop() }
        Self.answer(stand, song: "own", holding: "getAlbum", gate: gate)
        Self.signIn(to: stand, as: "hoerer")
        let provider = stand.provider
        _ = try await provider.albumShelf(shelf: .newest, size: 5)
        let asking = Task { try await provider.fetchItemDetail(itemId: Self.album).id }
        await eventually("the title is asked for") { !stand.asked("getAlbum").isEmpty }
        provider.reloadConfig()
        gate.signal()
        #expect(try await asking.value == Self.album)
        #expect(provider.trackPlayCounts(forItemId: Self.album) == [7, 7], "the answer of the same account is lost")
        #expect(Set(provider.cachedAlbumItems.map(\.id)) == ["sub:album:own-album", Self.album], "the titles of the account went with a reload")
    }

    @Test("the same account under another scheme or spelling keeps the titles met in this run; another user, port or folder of the address does not",
          arguments: [("http://music.example/sub", "hoerer", true), ("https://Music.example:443/Sub/", " Hoerer", true),
                      ("https://music.example/sub", "andere", false), ("https://music.example:8443/sub", "hoerer", false),
                      ("https://music.example/other", "hoerer", false)])
    func anotherSpellingIsTheSameAccount(address: String, user: String, isSame: Bool) throws {
        let client = try #require(SubsonicClient(serverURL: "https://music.example/sub", username: "hoerer", password: "geheim-42"))
        let provider = SubsonicProvider(client: client)
        provider._seedForUITest([LibraryItem(id: Self.album, media: nil, addedAt: nil)])
        provider.takeAccount(server: address, user: user)
        #expect((provider.libraryItem(forId: Self.album) != nil) == isSame)
    }
}
#endif
