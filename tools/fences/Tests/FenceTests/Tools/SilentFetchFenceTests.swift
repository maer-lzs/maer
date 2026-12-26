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
            "JellyfinProvider.swift": (1, "the folder names are the fallback of a title"),
            "MusicBrowseViews.swift": (1, "which similar artists the library holds; the row stays away without them"),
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

        // MARK: The failure as a missing value

        /// `guard let x = try? await fetch()`, `if let`, and the plain
        /// binding: the failure is nil, and what follows reads it as nothing
        /// found. The group is what was called.
        private static let bound = Pattern(#"\b(?:let|var) \w+(?:: [^=(]{1,60})? = try\? await ([\w.]+)"#)

        /// Each place by its file and what it calls. An entry that begins
        /// with "Open" shows a failure as nothing found today.
        static let bindings: [String: (count: Int, reason: String)] = [
            "AddToPlaylistSheet.swift music.createPlaylist": (1, "the sheet says that the playlist could not be created"),
            "AddToPlaylistSheet.swift source.fetchItemDetail": (1, "Open: an album whose tracks did not arrive goes into the list as one entry"),
            "JellyfinProvider.swift client.views": (1, "the last known answer about the libraries stands"),
            "LibraryViewModel.swift withRetry": (1, "the check of the stored library beside its load; without an answer the load decides"),
            "LocalLibrary.swift asset.load": (2, "a file on the device whose length or tags do not read"),
            "LocalLibrary.swift asset.loadChapterMetadataGroups": (1, "a file on the device whose chapters do not read"),
            "LocalLibrary.swift item.load": (3, "one tag of a file on the device"),
            "LocalLibrary.swift titleItem.load": (1, "the title of a chapter, which is numbered then"),
            "MaerPlaylists.swift LookupOccasion.automatic": (1, "a title in a list is learned at the next occasion"),
            "MaerSyncClient.swift line.unseal": (1, "a missed notice only costs speed, the next round brings its content"),
            "PlayerViewModel+Sync.swift provider.serverProgress": (3, "the moment known before stays, and a line says so"),
            "PlayerViewModel.swift item.load": (1, "one title a station sends along its stream"),
            "PodcastDirectory.swift topPodcasts": (1, "one country of several; all failing throws"),
            "PodcastRecommendationsStore.swift it.topPodcasts": (1, "counted as a failed question, with a line"),
            "PodcastRecommendationsStore.swift pi.trending": (1, "counted as a failed question, with a line"),
        ]

        @Test("a fetch whose failure becomes a missing value stands in the stock by its name, with what the failure costs")
        func everyBoundFetchIsNamed() throws {
            #expect(Self.bindings.values.allSatisfy { !$0.reason.isEmpty })
            try Fence.stock(Tree.shared.sources(), keyed: Self.bindings.mapValues(\.count), offenders: [
                .planted("guard let hits = try? await directory.search(term) else { return [] }"),
                .planted("guard let client,\n      let hits = try? await\n          client.search(term)\nelse { return [] }"),
                .planted("if let page = try? await source.albumsPage(offset: 0) { show(page) }", at: "Sources/ViewModels/Planted.swift"),
                .planted("let shows: [Show]? = try? await directory.search(term)\nrows = shows ?? []"),
            ]) { file in
                Self.bound.matches(in: file.squeezed).reduce(into: [:]) { $0["\(file.name) \($1[1])", default: 0] += 1 }
            }
        }
    }
}
