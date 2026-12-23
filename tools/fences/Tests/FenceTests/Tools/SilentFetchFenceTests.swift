// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import TreeReader

extension SourceFences {
    /// A failed fetch is not an empty answer (`FetchAnswer`): the form
    /// `(try? await fetch()) ?? []` shows a failure as an empty list. Where it
    /// stands, the stock says what the empty answer costs.
    @Suite struct SilentFetchFenceTests {
        private static let silent = Pattern(#"\(try\? await [^?]*?\) \?\? \["#)

        static let stock: [String: (count: Int, reason: String)] = [
            "AddToPlaylistSheet.swift": (1, "which server is chosen beforehand; one that fails is not preferred, and the lists themselves are asked through `FetchAnswer`"),
            "JellyfinProvider.swift": (3, "the book library stays away until the next read; the folder names are the fallback of a title; the stands of the playlists come from this device"),
            "MusicBrowseViews.swift": (1, "which similar artists the library holds; the row stays away without them"),
            "SubsonicProvider.swift": (3, "the lyrics of a song; the stands of the playlists come from this device; the playlists beside the hits of a search"),
        ]

        @Test("a fetch shows its failure as an empty list only where the stock names it")
        func theSilentFetchesStayInTheStock() throws {
            #expect(Self.stock.values.allSatisfy { !$0.reason.isEmpty })
            try Fence.stock(Tree.shared.sources(), Self.stock.mapValues(\.count), offenders: [
                .planted("let x = (try? await directory.search(term)) ?? []"),
                .planted("let x = (try? await\n    directory.search(term))\n    ?? []"),
                .planted("for item in (try? await source.albumsPage(offset: 0)) ?? [] {}", at: "Sources/ViewModels/Planted.swift"),
            ]) { Self.silent.count(in: $0.squeezed) }
        }
    }
}
