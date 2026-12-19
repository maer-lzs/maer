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
@Suite(.serialized)
struct ContinueFollowsListeningTests {
    /// A source that cannot be asked: the library of a device without a server.
    private func serverless() -> MockProvider {
        let provider = MockProvider()
        provider.available = false
        return provider
    }

    /// Waits until the stamp passes `stamp`, at most two seconds.
    private func builds(after stamp: Int, in model: LibraryViewModel) async throws -> Bool {
        for _ in 0..<40 {
            if model.entriesStamp > stamp { return true }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        return false
    }

    @Test("without a server, a listening event after the first build rebuilds the rows")
    func withoutAServerTheRowsFollow() async throws {
        let model = LibraryViewModel(provider: serverless(), database: OwnDatabase.make())
        await model.loadLibrary()
        let built = model.entriesStamp
        #expect(built >= 1, "the first build did not run")
        ListeningRevision.shared.bump("witness: heard without a server")
        #expect(try await builds(after: built, in: model),
                "the event was only kept: the row waits for the next start")
    }

    @Test("without a server, an event before the first build is caught up once after it")
    func withoutAServerAnEarlyEventIsCaughtUp() async throws {
        let model = LibraryViewModel(provider: serverless(), database: OwnDatabase.make())
        ListeningRevision.shared.bump("witness: heard before the first build")
        // The event reaches the model through the main run loop and a
        // main-actor task; polled with a bound until the model kept it, then
        // the stamp is read after the decision that would have rebuilt.
        for _ in 0..<100 where !model.keepsRevision { try await Task.sleep(nanoseconds: 10_000_000) }
        try #require(model.keepsRevision, "the precondition: the model heard the event and kept it")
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
        #expect(try await stands(id, in: model), "the server's book is missing after its load")
        let loaded = model.entriesStamp
        ListeningRevision.shared.bump("witness: heard after the server library came")
        #expect(try await builds(after: loaded, in: model))
        #expect(model.entries.contains { $0.id == id }, "a listening event blanked the server's book")
    }

    /// Waits until the entries hold `id`, at most two seconds.
    private func stands(_ id: String, in model: LibraryViewModel) async throws -> Bool {
        for _ in 0..<40 {
            if model.entries.contains(where: { $0.id == id }) { return true }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        return false
    }

    @Test("the sink asks whether the rows were built, not whether a server answered", .needsTheSources)
    func theSinkAsksTheBuild() throws {
        let model = try FetchAnswerTests.squeezedSource("Sources/ViewModels/LibraryViewModel.swift")
        #expect(model.contains("guard let self, self.catchUp.bump(loaded: self.rebuiltOnce) else { return }"))
        #expect(model.contains("if catchUp.loaded() { await refreshContinueRows() }"),
                "the catch up after a build still asks the server library")
        #expect(!model.contains("catchUp.bump(loaded: !self.cachedItems.isEmpty)"))
        #expect(model.contains("private func apply(_ output: RebuildOutput) { rebuiltOnce = true"),
                "the first build does not mark itself")
        #expect(!model.contains("rebuildsOnListening"), "a second rule beside RevisionCatchUp")
    }

    @Test("an episode whose feed is unknown stands in no row: this device cannot name it")
    func anEpisodeOfUnknownFeedStandsNowhere() {
        let id = "rss:unknown-feed-\(UUID().uuidString)"
        ListeningStore.store(id, entry: [120, Date().timeIntervalSince1970 * 1000, 1800])
        defer { ListeningStore.forgetUserDeleted(id) }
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
