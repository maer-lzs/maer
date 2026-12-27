// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A folder lists every show it holds and counts all of them: a show that
/// stands in a row of its own (premium, the video mirror), one kept out of
/// the new episodes and one without an episode are in the folder too. The
/// grid of the subscriptions keeps its own choice.
@MainActor
struct PodcastFolderShowsTests {
    private static func feed(_ name: String) -> String { "https://folder.example/\(name).xml" }

    private static func show(_ name: String, dates: [Double], origin: String? = nil) -> PodcastShow {
        var show = PodcastShow(id: name, title: name, author: nil, artworkURL: nil, description: nil,
                               feedURL: feed(name),
                               episodes: dates.map { date in
                                   PodcastEpisode(guid: "\(name)-\(Int(date))", title: "Episode", audioURL: "https://folder.example/a.mp3",
                                                  pubDate: date, duration: 600)
                               })
        show.origin = origin
        return show
    }

    private static let shows = [
        show("free", dates: [100, 200]),
        show("paid", dates: [500]),
        show("mirrored", dates: [300], origin: "pinchflat"),
        show("quiet", dates: [400, 450]),
        show("empty", dates: []),
    ]

    private static func sections() -> PodcastSectionsResult {
        PodcastSections.compute(shows: shows, downloadedIds: [], inboxOff: { $0 == "quiet" },
                                playState: { _ in .unplayed }, lastPlayed: { _ in 0 },
                                isPremium: { $0.id == "paid" })
    }

    private static func entry(_ name: String) -> String {
        PodcastFolder.entry(feedKey: PodcastIdentity.feedKey(feed(name)))
    }

    private static let entries = ["empty", "quiet", "mirrored", "paid", "free"].map { entry($0) }

    @Test("the page of a folder lists each show the folder holds, in the folder's order")
    func thePageListsEveryShow() {
        let listed = PodcastFolderPage.infos(Self.sections(), by: .manual, entries: Self.entries).map(\.show.id)
        #expect(listed == ["empty", "quiet", "mirrored", "paid", "free"])
    }

    @Test("by the newest episode a show without one stands last")
    func aShowWithoutAnEpisodeStandsLast() {
        let listed = PodcastFolderPage.infos(Self.sections(), by: .newestEpisode, entries: Self.entries).map(\.show.id)
        #expect(listed == ["paid", "quiet", "mirrored", "free", "empty"])
    }

    @Test("the numbers of a folder count its paid and mirrored shows; a show kept out of the new episodes adds none")
    func theNumbersCountEveryShow() {
        let counts = PodcastFolderCounts(Self.sections())
        func key(_ name: String) -> String { PodcastIdentity.feedKey(Self.feed(name)) }
        #expect(PodcastFolder.newCount(Self.entries) { counts.new[$0] ?? 0 } == 4, "free 2, paid 1, mirrored 1")
        #expect(counts.new[key("quiet")] == 0, "a show kept out of the new episodes counts none")
        #expect(counts.unplayed[key("quiet")] == 2, "its unplayed episodes still sort the folder")
        #expect(counts.newest[key("paid")] == 500, "the newest episode of a paid show sorts the folder")
    }

    @Test("the grid of the subscriptions still leaves out what has a row of its own, is kept out or holds nothing")
    func theGridKeepsItsChoice() {
        #expect(Self.sections().recentShows.map(\.show.id) == ["free"])
    }

    @Test("a page whose task was cancelled gets no sections, one that goes on does")
    func aCancelledPageGetsNothing() async {
        let snapshot = PodcastSections.StateSnapshot(positions: [:], serverProgress: [:], equivalents: [:],
                                                     downloadedIds: [], inboxOff: [])
        let shows = Self.shows
        let cancelled = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await PodcastSections.forTask(shows: shows, snapshot: snapshot) == nil
        }.value
        #expect(cancelled, "the late answer of a cancelled task reaches its page")
        #expect(await PodcastSections.forTask(shows: shows, snapshot: snapshot)?.recentShows.count == 3)
    }
}
#endif
