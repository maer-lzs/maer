// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Every foreign import says in one line what it read and what it took,
/// as numbers without an address, at every way out: a device's log tells
/// an import that took nothing from one that did.
struct ImportSummaryLineTests {
    @Test("the line names what was read, followed, already held, on the server, not reached, paid, the states and what landed")
    func theLineNamesTheNumbers() {
        var result = PodcastSubscriptions.ImportResult()
        result.subscribed = 3
        result.alreadySubscribed = 2
        result.onServer = 1
        result.failed = 4
        result.paidSkipped = 5
        result.progressApplied = 7
        result.serverUnread = true
        result.showsInSource = 20
        let line = result.summary(read: 15, states: 9)
        #expect(line == "read=15 followed=3 already=2 onServer=1 notReached=4 paid=5 states=9 applied=7 serverUnread=true inSource=20")
        #expect(!line.contains("http"))
    }

    @Test("the import writes one line at every way out: Audiobookshelf unread, no states, and a whole run")
    @MainActor
    func theImportWritesTheLine() async throws {
        let (subs, cleanup) = try await OwnSubscriptions.store()
        defer { cleanup() }
        subs.serverShows = { [] }
        subs.readServerShows = {}
        let feed = "https://summary.example/feed.xml"
        subs._testFeedFetcher = { _ in .show(OwnPodcastStore.show(feed)) }
        var lines: [String] = []
        subs._testImportSummary = { lines.append($0) }

        subs.serverShowsRead = { false }
        subs.serverShowsWhole = { true }
        _ = await subs.importForeignLibrary(ForeignLibrary(feedURLs: [feed], states: []))
        subs.serverShowsRead = { true }
        _ = await subs.importForeignLibrary(ForeignLibrary(feedURLs: [feed], states: []))
        let state = ForeignListeningState(feedURL: "https://elsewhere.example/feed.xml", episodeTitle: "Heard elsewhere",
                                          position: 90, finished: false)
        _ = await subs.importForeignLibrary(ForeignLibrary(feedURLs: [], states: [state]))
        #expect(lines == [
            "read=1 followed=0 already=0 onServer=0 notReached=0 paid=0 states=0 applied=0 serverUnread=true inSource=-",
            "read=1 followed=1 already=0 onServer=0 notReached=0 paid=0 states=0 applied=0 serverUnread=false inSource=-",
            "read=0 followed=0 already=0 onServer=0 notReached=0 paid=0 states=1 applied=0 serverUnread=false inSource=-",
        ])
    }

    @Test("an import goes on while a show of the server is missing that nothing names, and notes what it follows for the next read",
          .timeLimit(.minutes(1)))
    @MainActor
    func aPartialAnswerHoldsNoImport() async throws {
        let (subs, cleanup) = try await OwnSubscriptions.store()
        defer { cleanup() }
        subs.serverShows = { [] }
        subs.serverShowsRead = { true }
        var isWhole = false
        subs.serverShowsWhole = { isWhole }
        var asked = 0
        subs.readServerShows = { asked += 1 }
        let feed = "https://summary.example/partial.xml", key = PodcastIdentity.feedKey(feed)
        subs._testFeedFetcher = { _ in .show(OwnPodcastStore.show(feed)) }
        let result = await subs.importForeignLibrary(ForeignLibrary(feedURLs: [feed], states: []))
        #expect(asked == 1, "the server is not asked again")
        #expect(!result.serverUnread && result.subscribed == 1, "one broken show on the server holds every import")
        #expect(subs.uncheckedFeedKeys() == [key], "the next read does not settle it")
        isWhole = true
        await subs.settleUnchecked()
        #expect(subs.uncheckedFeedKeys().isEmpty && subs.shows.count == 1)
    }

    @Test("an import leaves out the one feed whose show on the server did not read, says so, and follows the others",
          .timeLimit(.minutes(1)))
    @MainActor
    func aNamedShowIsLeftOut() async throws {
        let (subs, cleanup) = try await OwnSubscriptions.store()
        defer { cleanup() }
        let broken = "https://summary.example/broken.xml", other = "https://summary.example/other.xml"
        subs.serverShows = { [] }
        subs.serverShowsRead = { true }
        subs.serverShowsWhole = { true }
        subs.serverUnreadFeedKeys = { [PodcastIdentity.feedKey(broken)] }
        subs.readServerShows = {}
        subs._testFeedFetcher = { url in .show(OwnPodcastStore.show(url.absoluteString)) }
        let result = await subs.importForeignLibrary(ForeignLibrary(feedURLs: [broken, other], states: []))
        #expect(subs.shows.map(\.feedURL) == [other], "\(subs.shows.map(\.feedURL))")
        #expect(result.serverUnread && result.subscribed == 1, "the summary does not say why one is missing")
        #expect(subs.uncheckedFeedKeys().isEmpty)
    }
}
#endif
