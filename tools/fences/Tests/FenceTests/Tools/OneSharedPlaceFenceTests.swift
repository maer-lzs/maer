// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Testing
import TreeReader

extension SourceFences {
    /// Code that stood twice or more stands in one place. A copy is known by its
    /// spelling: each row names the spellings, where they stand and how often.
    /// An empty stock means that nobody spells it out. What the one place does is
    /// shown by the cases of its rule in `MaerTests`.
    @Suite struct OneSharedPlaceFenceTests {
        struct Place: Sendable, CustomTestStringConvertible {
            let testDescription: String
            let spellings: [String]
            var folders = ["Sources"]
            /// Files outside the rule.
            var beside: [String] = []
            var stock: [String: Int] = [:]
        }

        static let places: [Place] = [
            Place(testDescription: "a playlist of a server becomes an entry", spellings: ["playlist: MusicPlaylist) -> LibraryItem"],
                  stock: ["MusicNavigation.swift": 1]),
            Place(testDescription: "the key of a playback rate", spellings: ["\"playbackRate."], stock: ["AppStorageKeys.swift": 1]),
            Place(testDescription: "the question for a cancellation", spellings: ["var isCancellation", "func isCancellation("],
                  stock: ["CancellationIsNotFailure.swift": 1]),
            Place(testDescription: "the columns of a cover grid", spellings: ["GridItem(.adaptive(minimum: 108), spacing: 16)"],
                  stock: ["CoverGrid.swift": 1]),
            Place(testDescription: "a context that reads pixels", spellings: ["CGContext("], folders: ["Sources/Views"],
                  stock: ["CoverColorLoader.swift": 1, "RadioTileGround.swift": 1]),
            Place(testDescription: "the words of the gpodder report", spellings: ["positions received"],
                  stock: ["GPodderSync.swift": 1, "SyncHistoryView.swift": 1]),
            Place(testDescription: "the split of a line of user and password", spellings: ["firstIndex(of: \"\\n\")"],
                  stock: ["CredentialLine.swift": 1]),
            Place(testDescription: "the making of a line of user and password",
                  spellings: ["\"\\(user)\\n\\(password)\"", "user + \"\\n\" + password"], stock: ["CredentialLine.swift": 1]),
            Place(testDescription: "values ranked, a tie by key",
                  spellings: ["$0.value == $1.value ? $0.key < $1.key : $0.value > $1.value",
                              "$0.value != $1.value ? $0.value > $1.value : $0.key < $1.key",
                              "lhs.value != rhs.value ? lhs.value > rhs.value : lhs.key < rhs.key"], folders: ["Sources/Models"]),
            Place(testDescription: "the check for rotation twins", spellings: ["maskedSeen"]),
            Place(testDescription: "the status line of a book", spellings: ["listened\"))"]),
            Place(testDescription: "the share heard of an episode", spellings: ["if case .inProgress(let"], folders: ["Sources/Views"]),
            Place(testDescription: "the badge of a show on a cover", spellings: ["\"YouTube\"", "func showBadgeURL"],
                  stock: ["PodcastComponents.swift": 1]),
            Place(testDescription: "the LIVE badge", spellings: ["Text(verbatim: \"LIVE\")"], stock: ["RadioComponents.swift": 1]),
            Place(testDescription: "a curated feed as a search result", spellings: ["artworkURL: entry.artworkURL"],
                  stock: ["PodcastDirectory.swift": 1]),
            Place(testDescription: "a kept episode as an entry", spellings: ["title: kept.episodeTitle"]),
            // The widget compiles its snapshot on its own.
            Place(testDescription: "the prime of the stable hash",
                  spellings: ["0x0000_0100_0000_01b3", "0x0000_0100_0000_01B3", "0x100000001b3", "1_099_511_628_211", "1099511628211"],
                  beside: ["WidgetShared.swift"], stock: ["StableHash.swift": 1]),
            Place(testDescription: "the seeded shuffle", spellings: ["stride(from: array.count - 1, through: 1, by: -1)"],
                  stock: ["StableHash.swift": 1]),
            Place(testDescription: "the threshold between seconds and milliseconds", spellings: ["> 4_000_000_000", "> 4e9"]),
            Place(testDescription: "the catalog asked without a language", spellings: ["audiobooks([], 1)"],
                  stock: ["CatalogClients.swift": 1]),
            // Only what writes a moment, or reads one of the app's own; a stamp
            // of a server goes through `ServerTimestamp`.
            Place(testDescription: "a formatter for a moment as text", spellings: ["ISO8601DateFormatter()"],
                  stock: ["CatalogStockFetch.swift": 1, "CatalogStockService.swift": 1, "GPodderSync.swift": 2, "JellyfinClient.swift": 1,
                          "MetricGate.swift": 1, "OPMLExport.swift": 2, "PodcastSubscriptions.swift": 1]),
            Place(testDescription: "a Jellyfin request that signs in again", spellings: ["for attempt in 0..<2"], stock: ["JellyfinClient.swift": 1]),
            Place(testDescription: "the share of a progress entry of Audiobookshelf", spellings: ["fraction = c / d"]),
            Place(testDescription: "an answer of Audiobookshelf that does not decode", spellings: ["catch APIError.decoding"],
                  stock: ["APIClient.swift": 1]),
            Place(testDescription: "the address of a picture of Audiobookshelf", spellings: ["if !items.isEmpty { components.setQuery(items) }"],
                  stock: ["APIClient.swift": 1]),
            Place(testDescription: "the favourites among the albums", spellings: ["albums not read, asked again next time"],
                  stock: ["AlbumFavourites.swift": 1]),
            Place(testDescription: "the core of a station resolved", spellings: ["RadioCoreResolve.lookupQueries("], folders: ["Sources/Views"]),
            Place(testDescription: "the newest stand across the ids of a title", spellings: ["bestTs = arr[1]"]),
            Place(testDescription: "the door to the shared store", spellings: ["MAER_LIVE_KVS"], stock: ["CloudKeyValue.swift": 2]),
            Place(testDescription: "the reason of a change of the shared store", spellings: ["NSUbiquitousKeyValueStoreChangeReasonKey"],
                  stock: ["CloudQuotaWatch.swift": 1]),
            Place(testDescription: "the pauses and the errors of a repeated request", spellings: ["isTransientURLError", "0.4 * pow(2"]),
        ]

        @Test("what has one place is spelled in no other", arguments: places)
        func onePlace(place: Place) throws {
            try Fence.stock(Tree.shared.files(in: place.folders).filter { !place.beside.contains($0.name) }, place.stock,
                            offenders: place.spellings.map { TreeFile.planted("x \($0) y", at: "\(place.folders[0])/Planted.swift") }) { file in
                place.spellings.reduce(0) { $0 + file.count(of: $1) }
            }
        }

        /// Rules that several places ask, each in its one function.
        static let decisions = [
            OneDecision("RoundRobin.merge(", in: "Sources/Models/RoundRobin.swift", askedIn: [
                "Sources/Models/BrowseMix.swift": [
                    "RoundRobin.merge(shares, limit: limit)",
                    #"RoundRobin.merge(shares, limit: limit, key: \.id)"#,
                ],
                "Sources/Models/FreeCatalog.swift": ["RoundRobin.merge(lists, limit: limit, key: key)"],
                "Sources/Models/HomeSections.swift": ["RoundRobin.merge(sources, limit: limit)"],
            ]),
            OneDecision("PodcastSearchResult(curated:", in: "Sources/Providers/PodcastDirectory.swift", askedIn: [
                "Sources/Views/BrowseRow.swift": ["PodcastSearchResult(curated: entry)"],
                "Sources/Views/CatalogMixRow.swift": ["PodcastSearchResult(curated: entry)"],
                "Sources/Views/CatalogSourcePage.swift": ["PodcastSearchResult(curated: entry)"],
                "Sources/Views/FreeAudiobooksPage.swift": [
                    "PodcastSearchResult(curated: entry)",
                    "PodcastSearchResult(curated: entry)",
                ],
            ]),
            OneDecision("bookStatusText(", in: "Sources/Views/BookGridComponents.swift", askedIn: [
                "Sources/Views/BookDetailScreen.swift": ["bookStatusText(currentProgress, duration: entry.item.media?.duration, finished: isFinished)"],
            ]),
            OneDecision("episodeShowBadgeURL(", in: "Sources/Views/Podcasts/PodcastHelpers.swift", askedIn: [
                "Sources/Views/Podcasts/LatestEpisodesGrid.swift": ["episodeShowBadgeURL(showArtwork: PodcastShowSources.show(forEpisodeId: item.id)?.artworkURL, tileCover: router.coverURL(item.id))"],
                "Sources/Views/Podcasts/PodcastComponents.swift": ["episodeShowBadgeURL(showArtwork: PodcastShowSources.show(forEpisodeId: item.id)?.artworkURL, tileCover: coverURL)"],
            ]),
        ]

        @Test("a shared rule falls in its one function and is asked by its places")
        func oneFunction() throws {
            for decision in Self.decisions { try Fence.decision(decision, in: Tree.shared.sources()) }
        }
    }
}
