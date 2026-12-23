// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// What a music server is asked for one account is neither kept nor written
/// for the account that takes its place while the answer is on its way.
@MainActor
@Suite(.ownStores)
struct MusicWritesAcrossAccountsTests {
    nonisolated private static let albums = #""starred2": {"album": [{"id": "a1", "name": "A"}]}"#

    /// `server` holds its answers to `endpoint` until the gate opens.
    private func hold(_ endpoint: String, at stand: SubsonicStand, gate: DispatchSemaphore) {
        stand.server.reply { request in
            let asked = SubsonicStand.endpoint(request)
            if asked == endpoint {
                _ = gate.wait(timeout: .now() + 20)
                // Once open it stays open.
                gate.signal()
            }
            let inner = switch asked {
            case "getStarred2": ", " + Self.albums
            case "getAlbum": #", "album": {"id": "a1", "name": "A", "song": [{"id": "1", "title": "T"}]}"#
            case "createPlaylist": #", "playlist": {"id": "p", "name": "P"}"#
            default: ""
            }
            return .answer(.json(#"{"subsonic-response": {"status": "ok", "version": "1.16.1"\#(inner)}}"#))
        }
    }

    private func signIn(to stand: SubsonicStand, as user: String) {
        AppStorageKeys.subsonicServerURLValue = stand.server.url().absoluteString
        AppStorageKeys.subsonicUsernameValue = user
        AppStorageKeys.setSubsonicPassword("geheim-42")
        AppStorageKeys.subsonicEnabledValue = true
    }

    @Test("starred albums that arrive after a change of account are not the next account's")
    func lateStarredAlbumsAreNotKept() async throws {
        let gate = DispatchSemaphore(value: 0)
        let former = try await SubsonicStand.start(), next = try await SubsonicStand.start()
        defer { gate.signal(); former.stop(); next.stop() }
        hold("getStarred2", at: former, gate: gate)
        signIn(to: former, as: "hoerer")
        let provider = former.provider

        let asking = Task { await provider.isStarred(itemId: "sub:album:a1") }
        await eventually("the former server is asked") { !former.asked("getStarred2").isEmpty }
        signIn(to: next, as: "andere")
        provider.reloadConfig()
        gate.signal()
        _ = await asking.value
        #expect(await provider.isStarred(itemId: "sub:album:a1") == false, "the former account's star stands under the next one")
        #expect(!next.asked("getStarred2").isEmpty, "the next account is never asked for its own stars")
    }

    @Test("a star the former server took is not the next account's")
    func aLateStarIsNotKept() async throws {
        let gate = DispatchSemaphore(value: 0)
        let former = try await SubsonicStand.start(), next = try await SubsonicStand.start()
        defer { gate.signal(); former.stop(); next.stop() }
        hold("star", at: former, gate: gate)
        signIn(to: former, as: "hoerer")
        let provider = former.provider

        let starring = Task { try await provider.setAlbumFavourite(itemId: "sub:album:a1", on: true) }
        await eventually("the star is on its way") { !former.asked("star").isEmpty }
        signIn(to: next, as: "andere")
        provider.reloadConfig()
        try #require(await provider.isStarred(itemId: "sub:album:a1") == false, "the precondition: the next account starred nothing")
        gate.signal()
        try await starring.value
        #expect(await provider.isStarred(itemId: "sub:album:a1") == false, "the former account's star stands under the next one")
    }

    @Test("favorite albums of Jellyfin that arrive after a change of account are not the next account's")
    func lateFavoritesAreNotKept() async throws {
        let gate = DispatchSemaphore(value: 0)
        let former = try await JellyfinStand.start()
        let next = try await JellyfinStand.start(["/Users/u/Items": #"{"Items": []}"#])
        defer { gate.signal(); former.stop(); next.stop() }
        former.server.reply { _ in
            _ = gate.wait(timeout: .now() + 20)
            gate.signal()
            return .answer(.json(#"{"Items": [{"Id": "a1", "Name": "A"}]}"#))
        }
        ProviderShowTests.signIn(to: former)
        let provider = former.provider

        let asking = Task { await provider.isStarred(itemId: "jf:album:a1") }
        await eventually("the former server is asked") { !former.server.requests.isEmpty }
        ProviderShowTests.signIn(to: next)
        provider.reloadConfig()
        gate.signal()
        _ = await asking.value
        #expect(await provider.isStarred(itemId: "jf:album:a1") == false, "the former account's favorite stands under the next one")
    }

    /// The account changes while the list is made, or while the songs of the
    /// album are read.
    @Test("songs do not go into a playlist of the next account when the account changes on the way",
          arguments: ["createPlaylist", "getAlbum"])
    func noSongsGoToTheNextAccount(waiting: String) async throws {
        let gate = DispatchSemaphore(value: 0)
        let former = try await SubsonicStand.start(), next = try await SubsonicStand.start()
        defer { gate.signal(); former.stop(); next.stop() }
        hold(waiting, at: former, gate: gate)
        hold("nothing", at: next, gate: gate)
        signIn(to: former, as: "hoerer")
        let provider = former.provider, presenter = PlaylistPresenter()

        let creating = Task {
            await presenter.create(name: "P", place: .server, server: .subsonic,
                                   ids: ["sub:album:a1"], titles: [:], answering: provider)
        }
        await eventually("the former server is asked") { !former.asked(waiting).isEmpty }
        signIn(to: next, as: "andere")
        provider.reloadConfig()
        gate.signal()
        #expect(await creating.value, "the form stays open though the list was made")
        #expect(next.asked("updatePlaylist").isEmpty, "the songs went into a list of the next account")
        #expect(presenter.message == String(localized: "Playlist created, but the title was not added."))
    }

    @Test("without a change of account the songs go into the new playlist")
    func theSameAccountGetsItsSongs() async throws {
        let stand = try await SubsonicStand.start()
        defer { stand.stop() }
        hold("nothing", at: stand, gate: DispatchSemaphore(value: 0))
        signIn(to: stand, as: "hoerer")
        let presenter = PlaylistPresenter()
        #expect(await presenter.create(name: "P", place: .server, server: .subsonic,
                                       ids: ["sub:album:a1"], titles: [:], answering: stand.provider))
        #expect(stand.asked("updatePlaylist").count == 1)
        #expect(presenter.message == nil)
    }
}
#endif
