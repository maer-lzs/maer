// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// What a surface shows says what is true. Which lock a feed carries is asked
    /// in one place (`PodcastSubscriptions.lock(feedURL:)`), and a surface that
    /// writes a lock by hand is counted.
    @Suite struct DisplayStateFenceTests {
        /// Who asks the lock of a feed. A tile takes the lock it is handed.
        static let lock = OneDecision(".lock(feedURL:", in: "Sources/Providers/PodcastSubscriptions.swift", askedIn: [
            "Sources/Providers/ProviderSearch.swift": [".lock(feedURL: $0)"],
            "Sources/ViewModels/SearchDoor.swift": [".lock(feedURL: $0.feedURL)"],
            "Sources/Views/HomeView.swift": [
                #".lock(feedURL: PodcastShowSources.show(forEpisodeId: item.id)?.feedURL ?? "")"#,
                ".lock(feedURL: feedURL)",
            ],
            "Sources/Views/MixedMediaPage.swift": [#".lock(feedURL: PodcastShowSources.show(forEpisodeId: id)?.feedURL ?? "")"#],
            "Sources/Views/Podcasts/LatestEpisodesGrid.swift": [".lock(feedURL: $0)"],
            "Sources/Views/Podcasts/PodcastComponents.swift": [
                ".lock(feedURL: feed)",
                ".lock(feedURL: result.feedURL)",
            ],
            "Sources/Views/Podcasts/PodcastFolderViews.swift": [".lock(feedURL: info.show.feedURL)"],
            "Sources/Views/PodcastsView.swift": [
                #".lock(feedURL: PodcastShowSources.show(forEpisodeId: item.id)?.feedURL ?? "")"#,
                ".lock(feedURL: info.show.feedURL)",
                ".lock(feedURL: info.show.feedURL)",
                ".lock(feedURL: info.show.feedURL)",
                ".lock(feedURL: info.show.feedURL)",
                ".lock(feedURL: show.feedURL)",
                ".lock(feedURL: show.feedURL)",
            ],
        ])

        @Test("the lock of a feed is asked in one place")
        func everyLockAsksTheOneQuestion() throws { try Fence.decision(Self.lock, in: Tree.shared.sources()) }

        private static let written = Pattern(#"\b(?:lock: |premiumLock\(|FeedLock)\.(?:premium|refused)\b|\bFeedLock\.of\("#)
        private static let flag = Pattern(#"\b(?:refused|isRefused|isPremium): Bool\b"#)

        /// The badge draws what it is handed and names each lock, the type
        /// decides it, and the subscriptions ask it.
        private static let lockHomes: Set = ["PremiumBadge.swift", "FeedLock.swift", "PodcastSubscriptions.swift"]

        @Test("no surface decides a lock, writes one by hand or takes premium and refusal as flags of their own")
        func noSurfaceMakesALock() throws {
            let files = try Tree.shared.sources().filter { !Self.lockHomes.contains($0.name) }
            Fence.eachFile(files, offenders: ["Tile(lock: .premium)", "Tile(lock: FeedLock.refused)", ".premiumLock(.refused)",
                                              "let lock = FeedLock.of(isPremium: true, isRefused: false)"].map { TreeFile.planted($0) }
                + [TreeFile.planted("hit.lock = FeedLock.of(isPremium: true, isRefused: false)", at: "Sources/Providers/Planted.swift")]) { file in
                Self.written.matches(in: file.squeezed).map { "makes a lock: \($0[0])" }
            }
            // A banner and a rule of the settings ask premium alone, and the pages of
            // gpodder and Subsonic say that the keychain refused a password; no tile does.
            try Fence.stock(Tree.shared.files(in: ["Sources/Views"]),
                            ["ShowAccessRefusedBanner.swift": 1, "PodcastSections.swift": 1, "GPodderSettingsView.swift": 1,
                             "SubsonicSourceView.swift": 1],
                            offenders: [.planted("struct Tile { let isRefused: Bool }"), .planted("func tile(isPremium: Bool)")]) {
                Self.flag.count(in: $0.squeezed)
            }
        }

        /// Tiles that name no lock by hand, per file.
        static let noLockStock: [String: (count: Int, reason: String)] = [
            "FeedArtwork.swift": (1, "catalog titles, no feed"),
            "HomeView.swift": (1, "a book pick of Rediscover, no feed"),
            "MixedMediaPage.swift": (1, "a book, no feed"),
            "MediaRowContent.swift": (2, "the row's two initialisers: a row of a book, a song or a station has no feed; the search hands in the one answer"),
            "SearchModels.swift": (1, "a hit before the provider asks; only a followed show is asked (SearchHitLock)"),
        ]

        /// Every spelling of a no-lock written by hand: short, as an argument,
        /// through the modifier or as a typed value, and the long one wherever
        /// it stands. The fallback of the one answer (`locks[id] ?? .none`) asks
        /// first and is none.
        private static let none = Pattern(#"lock:\.none|premiumLock\(\.none|:FeedLock=\.none|FeedLock\.none"#)

        @Test("a tile that sets the lock to none by hand is counted, written short or long")
        func everyHandWrittenNoLockIsCounted() throws {
            try Fence.stock(Tree.shared.sources(), Self.noLockStock.mapValues(\.count), offenders: [
                "Tile(lock: .none, x: 1)", "Tile(lock: FeedLock.none)", "x.premiumLock(.none)", "x.premiumLock(FeedLock.none)",
                "let x = FeedLock.none", "let x: FeedLock = .none",
            ].map { TreeFile.planted($0) }) { Self.none.count(in: $0.dense) }
            #expect(Self.none.count(in: TreeFile.planted("lock: locks[item.id] ?? .none").dense) == 0)
        }

        /// The two entries of the favourite, which say in words what they do,
        /// each in its own state.
        private static let favourite = "if starred { Label(\"Remove Favorite\", systemImage: \"heart.slash\") } "
            + "else { Label(\"Add Favorite\", systemImage: \"heart\") }"

        @Test("the entry of a favourite names each state in words")
        func theFavouriteIsNamed() throws {
            let heart = Pattern(#"(\w+)\((?:"([^"]*)", )?(?:systemImage|systemName): "heart(\.slash|\.fill)?""#)
            let album = try Tree.shared.file("Sources/Views/Music/MusicAlbumView.swift")
            Fence.eachFile([album], offenders: [
                album.replacing("Label(\"Remove Favorite\", systemImage: \"heart.slash\")", with: "Image(systemName: \"heart.fill\")"),
                album.replacing("\"Add Favorite\"", with: "\"Favorite\""),
                album.replacing("Label(\"Remove Favorite\", systemImage: \"heart.slash\")", with: "Label(\"x\")")
                    .replacing("Label(\"Add Favorite\", systemImage: \"heart\")", with: "Label(\"Remove Favorite\", systemImage: \"heart.slash\")")
                    .replacing("Label(\"x\")", with: "Label(\"Add Favorite\", systemImage: \"heart\")"),
            ]) { file in
                let entries = Set(heart.matches(in: file.squeezed).map { "\($0[1]) \($0[2])\($0[3])" })
                return entries == ["Label Remove Favorite.slash", "Label Add Favorite"] && file.squeezed.contains(Self.favourite)
                    ? [] : ["the entries are \(entries.sorted()), or stand in the wrong state"]
            }
        }
    }
}
