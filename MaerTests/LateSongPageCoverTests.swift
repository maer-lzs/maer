// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The page of all songs names the covers of its songs for the server it
/// was asked of.
@MainActor
@Suite(.ownStores)
struct LateSongPageCoverTests {
    @Test("a page of songs that comes after a change of server names no cover for the next server's songs")
    func aLatePageNamesNoCover() async throws {
        let gate = DispatchSemaphore(value: 0)
        let former = try await SubsonicStand.start()
        former.server.reply { request in
            guard SubsonicStand.endpoint(request) == "search3" else {
                return .answer(.json(#"{"subsonic-response": {"status": "ok", "version": "1.16.1"}}"#))
            }
            _ = gate.wait(timeout: .now() + 20)
            // Once open it stays open.
            gate.signal()
            return .answer(.json(#"{"subsonic-response": {"status": "ok", "version": "1.16.1", "searchResult3": {"song": [{"id": "1", "title": "T", "coverArt": "cover-former"}]}}}"#))
        }
        defer { gate.signal(); former.stop() }
        AppStorageKeys.subsonicServerURLValue = former.server.url().absoluteString
        AppStorageKeys.subsonicUsernameValue = "hoerer"
        AppStorageKeys.setSubsonicPassword("geheim-42")
        AppStorageKeys.subsonicEnabledValue = true
        let provider = former.provider

        let late = Task { try await provider.songPage(offset: 0, size: 50, sort: .nameAZ).items.count }
        await eventually("the former server is asked for its songs") { !former.asked("search3").isEmpty }
        AppStorageKeys.subsonicServerURLValue = "https://next.example"
        provider.reloadConfig()
        gate.signal()
        #expect(try await late.value == 1, "the precondition: the former server's page came")
        let cover = try #require(provider.coverURL(forItemId: "sub:song:1"), "the precondition: the next server is set up")
        #expect(SubsonicSignInTests.value("id", in: cover) == "1", "the next server is asked for a cover of the former one")
        await provider.forgetSongCatalog(at: former.server.url(), user: "hoerer")
    }
}
#endif
