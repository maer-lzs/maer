// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Combine
@testable import Maer

/// The Podcasts tab fills its sections in `.task(id: recomputeToken)`; the
/// token must move when the subscription list moves, whoever moved it: a
/// subscription adopted from the account in the background takes the same
/// path as one the person subscribed by hand. Without a move the grid stands
/// until the next app start.
struct PodcastsRecomputeScopeTests {
    /// The first part of the token: the shows. The rest follows downloads
    /// and progress of the whole app, which other cases move.
    private static func content(_ token: String) -> Substring? { token.split(separator: "-").first }

    @Test("Adoption from the account moves the recompute token like a manual subscribe; without a change it stays", .ownStores)
    @MainActor
    func adoptionMovesTheToken() async throws {
        try await OwnPodcastStore.run { subs in
            let scope = PodcastsRecomputeScope()
            let feedURL = "https://example.org/recompute/feed.xml"
            subs._testFeedFetcher = { _ in .show(OwnPodcastStore.show(feedURL)) }
            let before = Self.content(scope.token)
            let ran = scope.recomputes
            subs.objectWillChange.send()
            await eventually("the scope recomputes without a change") { scope.recomputes > ran }
            #expect(Self.content(scope.token) == before, "a token without a change must stand")

            subs.adoptCloudSubscriptions(added: [(feedURL: feedURL, t: 1)], removed: [])
            await eventually("the subscription is adopted") { subs.shows.map(\.feedURL) == [feedURL] }
            await eventually("an adopted subscription moves the token") { Self.content(scope.token) != before }

            // And the way back: the show leaves, the token moves again.
            subs.removeMirrored(feedURL: feedURL)
            await eventually("the show that leaves moves the token back") { Self.content(scope.token) == before }
        }
    }

    /// An entry that arrives from outside the podcast store (a local start,
    /// a takeover, a pot adoption) reaches the tab through the listening
    /// revision.
    @Test("A burst of the listening revision moves the token")
    @MainActor
    func revisionBumpMovesTheToken() async throws {
        let scope = PodcastsRecomputeScope()
        let before = scope.token
        ListeningRevision.shared.bump("test entry from outside")
        let revision = "\(ListeningRevision.shared.value)"
        await eventually("a revision bump moves the token") {
            scope.token != before && Int(scope.token.split(separator: "-").last ?? "") ?? 0 >= Int(revision) ?? .max
        }
    }

    /// The pages that filter by downloads key their computation on this
    /// token, so a finished or deleted download must move it, and so must a
    /// download swapped at equal count. Before, two of them keyed on the
    /// number of shows and stayed on yesterday's grid.
    @Test("A download that arrives, leaves or is swapped at the same count moves the token")
    func aChangedDownloadMovesTheToken() {
        let feeds = ["https://example.org/a.xml"]
        let counters = ["1", "2", "3"]
        let token = { (ids: Set<String>) in
            PodcastsRecomputeScope.token(feedURLs: feeds, downloadedIds: ids, counters: counters)
        }
        let base = token(["ep-1", "ep-2"])
        #expect(token(["ep-1", "ep-2"]) == base, "ohne Aenderung steht er")
        #expect(token(["ep-1", "ep-2", "ep-3"]) != base, "ein fertiger Download")
        #expect(token(["ep-1"]) != base, "ein geloeschter Download")
        #expect(token(["ep-1", "ep-9"]) != base, "getauscht bei gleicher Zahl")

        let id = PodcastsRecomputeScope.taskID(token: base, extra: "newest-mitDownloads")
        #expect(PodcastsRecomputeScope.taskID(token: token(["ep-1"]), extra: "newest-mitDownloads") != id)
        #expect(PodcastsRecomputeScope.taskID(token: base, extra: "newest-alle") != id,
                "Sortierung und Filter der Seite gehoeren zur Kennung")
    }
}
#endif
