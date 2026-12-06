// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The start shows the list of shows first (heads) and reads the episodes
/// after. A show the person unsubscribed in between left only the heads,
/// its save was skipped because the store was not loaded yet, and the full
/// stage put it back from the rows.
@MainActor
struct UnsubscribeWhileLoadingTests {
    private static func show(_ name: String) -> PodcastShow {
        let url = "https://feeds.example.org/\(name).xml"
        let key = PodcastIdentity.feedKey(url)
        return PodcastShow(id: "feed:\(key)", title: name, author: nil, artworkURL: nil,
                           description: nil, feedURL: url,
                           episodes: [PodcastEpisode(guid: "rss:\(key):1", title: "Folge", audioURL: "https://feeds.example.org/\(name)/1.mp3",
                                                     pubDate: 1000, duration: 600)])
    }

    @Test("a show unsubscribed between the stages is gone after the full stage and from the rows; the other stays")
    func anUnsubscribeBetweenTheStagesHolds() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("unsub-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let suite = "unsub-while-loading-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let gone = Self.show("gone"), kept = Self.show("kept")
        let database = MaerDatabase(path: folder.appendingPathComponent("maer.sqlite").path)
        try await PodcastRowStore(connection: try database.connection()).replaceAll([gone, kept])

        let subs = PodcastSubscriptions(fileURL: folder.appendingPathComponent("podcast_subscriptions.json"),
                                        database: database, defaults: defaults, isTheApp: false)
        var heads: [String] = []
        subs._testBetweenStages = {
            heads = subs.shows.map(\.id)
            subs.unsubscribe(id: gone.id, notesCloud: false)
        }
        await subs.ensureLoaded()
        await subs.awaitPendingWrites()
        #expect(heads.sorted() == [gone.id, kept.id].sorted(), "the precondition: both heads stood when the person acted")
        #expect(subs.shows.map(\.id) == [kept.id], "the full stage put the unsubscribed show back")
        let rows = try await PodcastRowStore(connection: try database.connection()).loadAll()
        #expect(rows.map(\.id) == [kept.id], "the rows still hold the unsubscribed show")
    }

    @Test("the unsubscribe between the stages tells the account once, a removal")
    func theTombstoneGoesOnce() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("unsub-once-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let suite = "unsub-once-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let gone = Self.show("gone-once"), kept = Self.show("kept-once")
        let database = MaerDatabase(path: folder.appendingPathComponent("maer.sqlite").path)
        try await PodcastRowStore(connection: try database.connection()).replaceAll([gone, kept])

        let subs = PodcastSubscriptions(fileURL: folder.appendingPathComponent("podcast_subscriptions.json"),
                                        database: database, defaults: defaults, isTheApp: false)
        var notes: [(String, Bool)] = []
        subs.notesSubscription = { notes.append(($0, $1)) }
        subs._testBetweenStages = { subs.unsubscribe(id: gone.id) }
        await subs.ensureLoaded()
        await subs.awaitPendingWrites()
        #expect(notes.count == 1, "the account was told \(notes.count) times")
        #expect(notes.first?.0 == gone.feedURL && notes.first?.1 == false)
    }
}
#endif
