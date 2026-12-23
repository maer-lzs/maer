// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The Continue rows follow every listening event once they were built,
/// with a server or without one. A catalogue book heard on a device without
/// a server stands in the row at once, not after the next start. Before the
/// first build an event is kept and caught up once after it, so a rebuild
/// from nothing never blanks seeded rows. Every build assigns the entries,
/// so `entriesStamp` counts the builds.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles)
struct ContinueFollowsListeningTests {
    /// A source that cannot be asked: the library of a device without a server.
    private func serverless() -> MockProvider {
        let provider = MockProvider()
        provider.available = false
        return provider
    }

    @Test("without a server, a listening event after the first build rebuilds the rows")
    func withoutAServerTheRowsFollow() async throws {
        let model = LibraryViewModel(provider: serverless(), database: OwnDatabase.make())
        await model.loadLibrary()
        let built = model.entriesStamp
        #expect(built >= 1, "the first build did not run")
        ListeningRevision.shared.bump("witness: heard without a server")
        await eventually("the event rebuilt the rows, it was not only kept") { model.entriesStamp > built }
    }

    @Test("without a server, an event before the first build is caught up once after it")
    func withoutAServerAnEarlyEventIsCaughtUp() async throws {
        let model = LibraryViewModel(provider: serverless(), database: OwnDatabase.make())
        ListeningRevision.shared.bump("witness: heard before the first build")
        // The stamp is read after the decision that would have rebuilt.
        let kept = await eventually("the model heard the event and kept it") { model.keepsRevision }
        try #require(kept)
        #expect(model.entriesStamp == 0, "an event before the first build rebuilt from nothing")
        await model.loadLibrary()
        #expect(model.entriesStamp >= 2, "the kept event was not caught up after the first build")
    }

    @Test("with a server whose first build came empty, nothing is lost")
    func anEmptyFirstBuildLosesNothing() async throws {
        let provider = MockProvider()
        let model = LibraryViewModel(provider: provider, database: OwnDatabase.make())
        await model.loadLibrary()
        #expect(model.entries.isEmpty)
        let id = "follow-\(UUID().uuidString)"
        provider.items = [ABSServerSwitchTests.Server.book(id)]
        ListeningRevision.shared.bump("witness: heard while the server library came")
        await model.loadLibrary()
        // The event's build from the empty library may still run; the load's
        // build waits behind it as the pending one and comes after it.
        await eventually("the server's book stands after its load") { model.entries.contains { $0.id == id } }
        let loaded = model.entriesStamp
        ListeningRevision.shared.bump("witness: heard after the server library came")
        await eventually("the event rebuilt the rows") { model.entriesStamp > loaded }
        #expect(model.entries.contains { $0.id == id }, "a listening event blanked the server's book")
    }

    @Test("an episode whose feed is unknown stands in no row: this device cannot name it")
    func anEpisodeOfUnknownFeedStandsNowhere() {
        let id = "rss:unknown-feed-\(UUID().uuidString)"
        ListeningStore.store(id, entry: [120, Date().timeIntervalSince1970 * 1000, 1800])
        #expect(ListeningStore.positions()[id] != nil, "the precondition: the position stands")
        #expect(PodcastSubscriptions.shared.feedURL(forEpisodeId: id) == nil)
        #expect(SharedRows.episodeIsFollowed(id, feeds: PodcastSubscriptions.shared.episodeFeeds(),
                                             owned: PodcastShowSources.ownedFeedKeys()))
        #expect(AppSession.shared.playableItem(forId: id) == nil, "the device names an episode it has no feed for")
        #expect(!SharedRows.browsedEpisodes().contains { $0.id == id })
    }

    @Test("the comment of the unknown feed gives the reason that holds", .needsTheSources)
    func theUnknownFeedSaysWhy() throws {
        let rows = try String(contentsOf: SourceTree.root.appendingPathComponent("Sources/ViewModels/SharedRows.swift"),
                              encoding: .utf8)
        let squeezed = rows.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        #expect(!squeezed.contains("so it never stands twice"), "the comment names a double that cannot arise")
        #expect(squeezed.contains("this device cannot name it"), "the comment does not say why the episode stays out")
    }
}
#endif
