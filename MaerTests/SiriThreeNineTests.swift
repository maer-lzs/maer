// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Siri and Spotlight in 3.9: a whole show plays its begun
/// episode, else its newest unheard one; a list may start shuffled; a tap
/// on a book in Spotlight opens its page and plays nothing.
struct SiriThreeNineTests {
    static func show(_ guids: [String]) -> PodcastShow {
        PodcastShow(id: "show", title: "Show", author: nil, artworkURL: nil, description: nil,
                    feedURL: "https://feed.example/show",
                    episodes: guids.enumerated().map { index, guid in
                        PodcastEpisode(guid: guid, title: guid, audioURL: "https://media.example/\(index).mp3",
                                       pubDate: Double(index + 1) * 1000, duration: 3000)
                    })
    }

    @Test("a whole show: its begun episode, else its newest unheard one, nothing when all is heard")
    func wholeShow() {
        let show = Self.show(["rss:f:1", "rss:f:2", "rss:f:3", "abspod:x"])
        func start(_ states: [String: EpisodePlayState]) -> String? {
            EpisodeOffer.showStart(show) { states[$0.guid] ?? .unplayed }
        }
        #expect(start([:]) == "rss:f:3", "nothing begun: the newest offered")
        #expect(start(["rss:f:1": .inProgress(fraction: 0.4, remaining: 900)]) == "rss:f:1", "the begun one first")
        #expect(start(["rss:f:3": .played]) == "rss:f:2", "the newest unheard")
        #expect(start(["rss:f:1": .played, "rss:f:2": .played, "rss:f:3": .played]) == nil)
    }

    @Test("a list asked shuffled starts shuffled")
    @available(iOS 27, *)
    @MainActor
    func listShuffled() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let store = MaerPlaylists(database: own.database())
        let list = store.create(name: "Abendrunde")
        var asked: [Bool] = []
        var doors = SiriDoors()
        doors.startList = { _, shuffled in
            asked.append(shuffled)
            return true
        }
        try await SiriDoors.$own.withValue(doors) {
            try await PlaylistStart.run(listId: list.id, shuffled: true, in: store) { true }
            try await PlaylistStart.run(listId: list.id, in: store) { true }
        }
        #expect(asked == [true, false])
    }

    /// The rest of what Siri may play is run in `ShortcutBooksTests`
    /// (`thePlayGoesThroughTheDoor`), the root's take of the page is held by
    /// the fence of the rules' callers.
    @Test("a book tapped in the device's search asks for its page and starts nothing")
    @available(iOS 27, *)
    @MainActor
    func aTapAsksForThePage() async throws {
        let kept = BookPageRequest.pending
        defer { BookPageRequest.pending = kept }
        let intent = OpenAudiobookIntent()
        intent.target = AudiobookEntity(BookEntity(id: "outward", itemId: "li_tapped", title: "Alpha", author: nil,
                                                   narrator: nil, series: nil, genres: []))
        _ = try await intent.perform()
        #expect(BookPageRequest.take() == "li_tapped", "the page is not asked by the book's id of the app")
        #expect(ResumeRequest.pendingItemId != "li_tapped", "the tap starts the book")
    }

    @Test("the start of a list can shuffle", .needsTheSources)
    func theStartCanShuffle() throws {
        let routine = try SourceText.squeezedSource("Sources/Providers/RoutinePlayback.swift")
        #expect(routine.contains("shuffled ? await coordinator.shufflePlay("), "the list's start cannot shuffle")
    }

    @Test("the page request is taken once")
    @MainActor
    func pageRequestOnce() {
        BookPageRequest.pending = "li_book"
        #expect(BookPageRequest.take() == "li_book")
        #expect(BookPageRequest.take() == nil)
    }
}
#endif
