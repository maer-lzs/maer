// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The libraries of a Jellyfin server: a question it does not answer is no
/// server without audiobooks.
@MainActor
struct JellyfinLibrariesTests {
    private static let books = #"{"Items": [{"Id": "v", "Name": "Books", "CollectionType": "books"}]}"#

    @Test("libraries that cannot be read are a failure, not a server without audiobooks")
    func aFailureIsNoMissingLibrary() async throws {
        let stand = try await JellyfinStand.start(["/Users/u/Views": Self.books])
        defer { stand.stop() }
        #expect(try await stand.provider.fetchLibraries().map(\.id) == ["jf", "jf:books:v"])
        stand.block("/Users/u/Views")
        await #expect(throws: (any Error).self) { _ = try await stand.provider.fetchLibraries() }
        let union = MusicUnion(sources: [InMemoryMusicServer(), stand.provider])
        #expect(try await union.fetchLibraries().isEmpty)
        #expect(union.failedSources == ["jf"], "the page does not learn who did not answer")
    }

    @Test("a server without a books library has the music alone")
    func withoutBooksTheMusic() async throws {
        let stand = try await JellyfinStand.start(["/Users/u/Views": #"{"Items": [{"Id": "m", "Name": "Music", "CollectionType": "music"}]}"#])
        defer { stand.stop() }
        #expect(try await stand.provider.fetchLibraries().map(\.id) == ["jf"])
    }
}
#endif
