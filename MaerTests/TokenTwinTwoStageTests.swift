// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Two token twins of one show in the rows. The start reads the heads first,
/// where both carry no episodes, and the full rows after. Only the full stage
/// has the ground to fold ("the fuller survives"); after it the rows hold the
/// survivor alone, so the next start finds nothing left to fold.
@MainActor
struct TokenTwinTwoStageTests {
    private static func show(_ url: String, episodes: Int, tag: String) -> PodcastShow {
        let key = PodcastIdentity.feedKey(url)
        return PodcastShow(id: "feed:\(key)", title: "Zwilling", author: nil, artworkURL: nil,
                           description: nil, feedURL: url,
                           episodes: (0..<episodes).map {
                               PodcastEpisode(guid: "rss:\(key):\(tag)-\($0)", title: "Folge \($0)",
                                              audioURL: "https://premium.example/\(tag)/\($0).mp3",
                                              pubDate: Double($0 + 1) * 1000, duration: 600)
                           })
    }

    @Test("Two token twins: after the first start only the fuller one stands in the rows, the second start folds nothing more")
    func theRowsHoldTheSurvivorAloneAfterOneStart() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("twin-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let suite = "twin-two-stage-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let run = UUID().uuidString.prefix(8)
        let oldURL = "https://premium.example/feed.xml?token=alt\(run)"
        let newURL = "https://premium.example/feed.xml?token=neu\(run)"
        // The precondition: one masked identity, two keys, so they ARE twins.
        #expect(PodcastIdentity.collapseKey(oldURL) == PodcastIdentity.collapseKey(newURL))
        #expect(PodcastIdentity.feedKey(oldURL) != PodcastIdentity.feedKey(newURL))

        let database = MaerDatabase(path: folder.appendingPathComponent("maer.sqlite").path)
        // The OLD token first and thinner: on order alone it would win.
        try await PodcastRowStore(connection: try database.connection())
            .replaceAll([Self.show(oldURL, episodes: 2, tag: "alt\(run)"),
                         Self.show(newURL, episodes: 5, tag: "neu\(run)")])

        for start in 1...2 {
            let subs = PodcastSubscriptions(fileURL: folder.appendingPathComponent("podcast_subscriptions.json"),
                                            database: database, defaults: defaults, isTheApp: false)
            await subs.ensureLoaded()
            await subs.awaitPendingWrites()
            #expect(subs.shows.map(\.feedURL) == [newURL], "start \(start): memory holds the fuller twin")
            #expect(subs.shows.first?.episodes.count == 7, "start \(start): \(subs.shows.first?.episodes.count ?? -1)")
            let rows = try await PodcastRowStore(connection: try database.connection()).loadAll()
            #expect(rows.map(\.feedURL) == [newURL],
                    "start \(start): rows \(rows.map { $0.feedURL == oldURL ? "old" : "new" })")
            #expect(rows.first?.episodes.count == 7, "start \(start): \(rows.first?.episodes.count ?? -1)")
        }
    }

    @Test("The head stage does not fold: between the heads and the full rows both twins stand")
    func theHeadStageDoesNotFold() async throws {
        let place = try OwnFolder(), own = OwnDefaults()
        defer { place.remove(); own.remove() }
        let old = Self.show("https://premium.example/feed.xml?token=alt", episodes: 2, tag: "alt")
        let new = Self.show("https://premium.example/feed.xml?token=neu", episodes: 5, tag: "neu")
        let database = place.database()
        try await PodcastRowStore(connection: try database.connection()).replaceAll([old, new])
        let subs = PodcastSubscriptions(fileURL: place.file("podcast_subscriptions.json"),
                                        database: database, defaults: own.defaults, isTheApp: false)
        var between: [String]?
        subs._testBetweenStages = { [weak subs] in between = subs?.shows.map(\.feedURL) }
        await subs.ensureLoaded()
        #expect(between == [old.feedURL, new.feedURL], "the head stage folded, on order alone")
        #expect(subs.shows.map(\.feedURL) == [new.feedURL], "the fuller twin does not survive")
    }
}
#endif
