// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Music comes from Subsonic OR Jellyfin, and WHICH one it is is answered by
/// `AppSession.musicProvider`: Jellyfin as soon as it is the only active
/// music source, otherwise Subsonic.
///
/// A general music surface must therefore not name a concrete server.
/// `MusicAlbumView` did so at THREE of eighteen places (both album downloads
/// and the random playback asked Subsonic outright), while the remaining
/// fifteen asked the configured provider. With a Jellyfin source
/// exactly these three bypassed the provider: the download was handed the
/// wrong provider, and the random playback asked Subsonic
/// for the titles of a `jf:` identifier.
///
/// The stock names the exceptions with a reason. They are exactly the two
/// SETTINGS PAGES, and there the concrete server is the subject itself.
struct MusicProviderDoorFenceTests {
    private func codeOf(_ relative: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    /// Cross-check, so that the stock above is not empty merely because the
    /// door has vanished: it really chooses between both, and the
    /// condition is the one the stock relies on.
    @Test("The door really chooses between both servers", .ownStores)
    @MainActor func theDoorReallyChooses() {
        let session = AppSession.shared
        func set(subsonic: Bool, jellyfin: Bool) {
            AppStorageKeys.subsonicEnabledValue = subsonic
            AppStorageKeys.jellyfinEnabledValue = jellyfin
        }
        set(subsonic: false, jellyfin: false)
        #expect(session.musicProvider === SubsonicProvider.shared, "without a source the answer is Subsonic, which has no client")
        #expect(session.activeMusicServers.isEmpty)
        set(subsonic: true, jellyfin: false)
        #expect(session.musicProvider === SubsonicProvider.shared)
        #expect(session.activeMusicServers == [.subsonic])
        set(subsonic: false, jellyfin: true)
        #expect(session.musicProvider === JellyfinProvider.shared, "Jellyfin alone is not asked")
        #expect(session.activeMusicServers == [.jellyfin])
        set(subsonic: true, jellyfin: true)
        #expect((session.musicProvider as? MusicUnion)?.sources.map(\.providerId) == ["sub", "jf"], "one of two servers is left out")
        #expect(session.activeMusicServers == [.subsonic, .jellyfin])
        AppStorageKeys.musicTabEnabledValue = false
        #expect(session.activeMusicServers.isEmpty, "a music tab switched off still asks its servers")
    }

    /// Every question to the DEVICE's music source, counted at its
    /// SIGNATURE whoever the receiver is: `AppSession.shared`, a `session`,
    /// or a name bound to either. Counting the spelling
    /// `AppSession.shared.musicProvider` let `session.musicProvider` through
    /// (the search result in the library). The door per item, which is called
    /// with `(for:`, does not count.
    nonisolated static func deviceQuestions(in code: String) -> Int {
        code.split(separator: "\n", omittingEmptySubsequences: false)
            .map { String(IdQuestionDoorFenceTests.withoutComment($0)).replacing(#/"(?:[^"\\]|\\.)*"/#, with: "\"\"") }
            .joined(separator: "\n")
            // No `\b` after the name: under Unicode word rules
            // `musicProvider.genres` is ONE word, so the common form slipped by.
            .matches(of: #/\.\s*musicProvider(?![A-Za-z0-9_])(?!\s*\()/#).count
    }

    /// And the question on which the finding hangs, at the protocol: both providers
    /// can answer it, so there was never a reason to name one of them.
    @Test("both servers hand out the songs of an album through the one protocol")
    @MainActor func whatTheThreeSitesNeededIsInTheProtocol() async throws {
        let subsonic = try await SubsonicStand.start([
            "getAlbum": #""album": {"id": "a", "name": "A", "song": [{"id": "s1", "title": "One"}, {"id": "s2", "title": "Two"}]}"#])
        defer { subsonic.stop() }
        let jellyfin = try await JellyfinStand.start([
            "/Users/u/Items?ParentId=a": #"{"Items":[{"Id":"j1","Name":"One","Type":"Audio"},{"Id":"j2","Name":"Two","Type":"Audio"}],"TotalRecordCount":2}"#])
        defer { jellyfin.stop() }
        let servers: [(any MusicProvider, String, [String])] = [
            (subsonic.provider, "sub:album:a", ["sub:song:s1", "sub:song:s2"]),
            (jellyfin.provider, "jf:album:a", ["jf:song:j1", "jf:song:j2"]),
        ]
        for (server, album, songs) in servers {
            #expect(await server.songItems(forItemId: album).map(\.id) == songs)
        }
    }
}
#endif
