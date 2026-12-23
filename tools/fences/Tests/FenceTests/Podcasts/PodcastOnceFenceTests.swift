// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// What stands once for all podcasts: the mapping of an episode, the set
    /// of the followed feeds, the retired limit, the marks of an import.
    @Suite struct PodcastOnceFenceTests {
        /// Every function that maps a show and an episode to an entry,
        /// counted by its shape, not by its name.
        private static let mapping = Pattern(#"func\s+\w+\s*\([^)]*:\s*PodcastShow\s*,[^)]*:\s*(?:PodcastEpisode|FeedEpisode)\s*\)\s*->\s*LibraryItem\b"#)

        static func mappings(in file: TreeFile) -> Int { mapping.count(in: file.squeezed) }

        @Test("the counter knows a mapping by its shape")
        func theCounterKnowsAMappingByItsShape() {
            func count(_ text: String) -> Int { Self.mappings(in: TreeFile(path: "Sources/X.swift", text: text)) }
            #expect(count("private func libraryItem(show: PodcastShow, episode: PodcastEpisode) -> LibraryItem {") == 1)
            #expect(count("static func entry(_ s: PodcastShow,\n    _ e: PodcastEpisode) -> LibraryItem {") == 1)
            #expect(count("func play(show: PodcastShow, feed: FeedEpisode) -> LibraryItem {") == 1)
            #expect(count("func detail(show: PodcastShow, episode: PodcastEpisode) -> LibraryItemDetail {") == 0, "a detail is no entry")
            #expect(count("// func old(show: PodcastShow, episode: PodcastEpisode) -> LibraryItem") == 0)
        }

        @Test("one mapping from an episode to its entry, below the views")
        func exactlyOneMappingBelowTheViews() throws {
            try Fence.wholeSet(Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/Views/Planted.swift", text: "func row(_ s: PodcastShow,\n _ e: PodcastEpisode) -> LibraryItem {"),
                TreeFile(path: "Sources/Models/PodcastEpisodeItem.swift", text: ""),
            ]) { files in
                let found = files.flatMap { Array(repeating: $0.path, count: Self.mappings(in: $0)) }
                return found == ["Sources/Models/PodcastEpisodeItem.swift"] ? [] : ["mappings of an episode: \(found)"]
            }
        }

        @Test("every page that lists the shows listened along hears when they change")
        func everySurfaceListens() throws {
            let views = try Tree.shared.files(in: ["Sources/Views"])
            #expect(views.contains { $0.code.contains("CoListenedShows.shows()") }, "no page lists them: the fence has no subject")
            Fence.eachFile(views, offenders: [
                TreeFile(path: "Sources/Views/Planted.swift", text: "let shows = CoListenedShows.shows()"),
            ]) { file in
                guard file.code.contains("CoListenedShows.shows()"), !file.code.contains("publisher(for: .coListenedChanged)") else { return [] }
                return ["lists the shows listened along and never hears the change"]
            }
        }

        @Test("the set of the followed feeds and the door that keeps them out stand in one file")
        func theOwnedFeedsHaveOneName() throws {
            let sources = "Sources/ViewModels/PodcastShowSources.swift"
            try Fence.wholeSet(Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/Planted.swift", text: "let shows = all()\nlet feeds = PodcastShowMerge.normalizedFeeds(shows)"),
                TreeFile(path: "Sources/Planted.swift", text: "PodcastRecommendationsStore.excludingSubscribed(list, feeds: feeds)"),
                TreeFile(path: sources, text: ""),
            ]) { files in
                ["normalizedFeeds", "excludingSubscribed"].flatMap { name -> [String] in
                    var counts: [String: Int] = [:]
                    for file in files {
                        let calls = file.codeLines.filter { $0.contains("\(name)(") && !$0.contains("func \(name)(") }.count
                        if calls > 0 { counts[file.path] = calls }
                    }
                    return StockDrift.findings(counts: counts, stock: [sources: 1]).map { "\(name), \($0)" }
                }
            }
        }

        @Test("nothing cuts the episodes of a show; the keys of the retired limit stand only in the catalog")
        func nothingTrimsAnyMore() throws {
            let catalog = "Sources/Models/UserChoiceSync.swift"
            try Fence.eachFile(Tree.shared.sources(), offenders: [
                "show.applyLimit(50)", "trimEpisodes(of: show)", "let kept = keepLatest(20)", "static let key = \"podcastEpisodeLimit.\"",
            ].map { TreeFile(path: "Sources/Planted.swift", text: $0) }) { file in
                ["applyLimit", "trimEpisodes", "keepLatest", "podcastEpisodeLimit"].filter {
                    file.code.contains($0) && !(file.path == catalog && $0 == "podcastEpisodeLimit")
                }
            }
        }

        /// The marks an import leaves are held in memory, and removing a
        /// whole domain of settings does not reach their observation.
        @Test("the app removes no whole domain of settings, which the held marks would not hear")
        func theAppRemovesNoDomain() throws {
            let forms = ["removePersistentDomain", "setPersistentDomain", "resetStandardUserDefaults"]
            try Fence.eachFile(Tree.shared.sources(), offenders: forms.map {
                TreeFile(path: "Sources/Planted.swift", text: "UserDefaults.\($0)()")
            }) { file in forms.filter { file.code.contains($0) } }
        }
    }
}
