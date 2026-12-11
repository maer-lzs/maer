// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The silent error paths the October reviews named: each `try?` there
/// says what failed in a line, or carries its reason at the spot
/// ("bearable, because …"), and each fallback that returned without a
/// word says why it falls back. The counts are what stays in each file.
struct SilentErrorPathTests {
    /// Unreasoned `try?` per file once the named spots speak: the count
    /// before, less the spots of the reviews.
    // BESTAND OHNE EINZELGRUENDE: the count each file keeps once the spots of
    // the reviews speak; the reason of a single `try?` belongs at the spot.
    static let after: [String: Int] = [
        "LiveActivityWidget/ContinueListeningWidget.swift": 0,
        "Sources/Models/PocketCastsAPI.swift": 0,
        "Sources/Models/WidgetShared.swift": 9,
        "Sources/Models/SubsonicModels.swift": 4,
        "Sources/Networking/DownloadManager.swift": 15,
        "Sources/Networking/JellyfinClient.swift": 5,
        "Sources/Networking/GPodderSync.swift": 2,
        "Sources/Networking/PodcastRefreshService.swift": 0,
        "Sources/Networking/UserChoiceCloudSync.swift": 3,
        "Sources/Networking/ResolutionCacheStore.swift": 2,
        "Sources/Providers/CatalogShuffle.swift": 0,
        "Sources/Providers/PodcastRecommendationsStore.swift": 4,
        "Sources/Storage/SQLiteConnection.swift": 0,
        "Sources/ViewModels/SearchDoor.swift": 0,
        "Sources/Views/PlayQueueView.swift": 0,
        "Sources/Views/Music/Lyrics.swift": 4,
        "Sources/Views/Radio/RadioStationDetailView.swift": 0,
        "Sources/Views/Radio/RadioComponents.swift": 0,
        "Sources/Providers/RSSProvider.swift": 0,
        "Sources/Providers/LibriVoxImporter.swift": 7,
    ]

    private func source(_ path: String) throws -> String {
        try SourceTree.text(SourceTree.root.appendingPathComponent(path))
    }

    @Test("each named try? says what failed or carries its reason", .needsTheSources)
    func theNamedTriesSpeak() throws {
        var found: [String: Int] = [:]
        for file in Self.after.keys {
            found[file] = HTTPDoorFenceTests.unreasonedTryLines(in: try source(file))
        }
        let drift = found.filter { Self.after[$0.key] != $0.value }.sorted { $0.key < $1.key }
        #expect(found == Self.after, "try? without a word or a reason, against the count that stays: \(drift)")
    }

    /// The stretch of `text` from `start` to the first `end` after it.
    private func stretch(_ text: String, from start: String, to end: String) throws -> Substring {
        let at = try #require(text.range(of: start), "missing: \(start)")
        let stop = try #require(text[at.upperBound...].range(of: end), "missing after \(start): \(end)")
        return text[at.lowerBound..<stop.upperBound]
    }

    @Test("each named fallback says why it falls back", .needsTheSources)
    func theFallbacksSpeak() throws {
        let download = try source("Sources/Networking/DownloadManager.swift")
        #expect(try stretch(download, from: "try FileManager.default.moveItem(at: url, to: target)", to: "return url").contains("Logger."),
                "a rename that failed keeps the old address without a word")
        let api = try source("Sources/Networking/APIClient.swift")
        #expect(try stretch(api, from: "func fetchLibrarySeed(libraryId: String)", to: "return LibrarySeed()").contains("Logger."),
                "the start rows fall back to none without a word")
        #expect(try stretch(api, from: "func fetchFeedEpisodes(rssFeed: String)", to: "return []").contains("Logger."),
                "an answer of another shape gives no episodes without a word")
        let feedAuth = try source("Sources/Networking/FeedAuthSync.swift")
        #expect(try stretch(feedAuth, from: "guard feed != nil || code != nil else {", to: "return").contains("Logger."),
                "the round ends without a feed key and a code without a word")
        let save = try source("Sources/Networking/PodcastServerSave.swift")
        #expect(try stretch(save, from: "for _ in 0..<12 {", to: "\n    }\n").contains("Logger.library.notice(\"PODCAST server save"),
                "the handover ends after twelve tries without a word")
        let radio = try source("Sources/Views/Radio/RadioView.swift")
        #expect(try stretch(radio, from: "RadioCoreResolve.lookupQueries(missName, countryCode: countryCode)", to: "continue").contains("Logger."),
                "the lookup of a missing station swallows its cause")
        let genre = try source("Sources/Views/Radio/RadioGenreView.swift")
        #expect(try stretch(genre, from: "RadioCoreResolve.lookupQueries(missName, countryCode: nil)", to: "continue").contains("Logger."),
                "the lookup of a missing station swallows its cause")
    }
}
#endif
