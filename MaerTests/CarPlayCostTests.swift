// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import CoreGraphics
@testable import Maer

/// What the car costs: the server is asked again only when the sources or
/// the playing title change, a picture goes to a row in the size the car
/// asks, and the player's speed has one subscription per player.
struct CarPlayCostTests {
    private func car() throws -> String {
        try FetchAnswerTests.squeezedSource("Sources/CarPlay/CarPlaySceneDelegate.swift")
    }

    // MARK: The server's answers across rebuilds

    @Test("play and pause rebuild from the device; a new source, a new title or a failure ask the server")
    func theServerIsAskedOnlyOnAChange() {
        let key = CarPlayRebuild.FetchKey(sources: 3, playing: "li_a")
        #expect(!CarPlayRebuild.refetches(last: key, now: key, lastFailed: false),
                "every play and pause asks the server again")
        #expect(CarPlayRebuild.refetches(last: key, now: .init(sources: 4, playing: "li_a"), lastFailed: false))
        #expect(CarPlayRebuild.refetches(last: key, now: .init(sources: 3, playing: "li_b"), lastFailed: false))
        #expect(CarPlayRebuild.refetches(last: key, now: key, lastFailed: true), "a failed answer stands until the title changes")
        #expect(CarPlayRebuild.refetches(last: nil, now: key, lastFailed: false))
    }

    @Test("the rebuild keeps the server's answers by the rule, the page a person opens asks anew", .needsTheSources)
    func theRebuildAsksTheRule() throws {
        let code = try car()
        let rebuild = code.components(separatedBy: "private func rebuild() async {").dropFirst().first?
            .components(separatedBy: "private func tabLayout").first ?? ""
        #expect(rebuild.contains("CarPlayRebuild.refetches(last:"), "the rebuild clears the server's answers every time")
        #expect(!rebuild.contains("recentAnswer = nil coversAsked"), "the recent albums are asked again on every rebuild")
        #expect(code.contains("playlistsAnswer"), "the server's playlists are asked again on every rebuild")
    }

    // MARK: The size of a row's picture

    @Test("a row's picture fits the car's size in proportion and is never enlarged")
    func aPictureFitsTheRow() {
        let maximum = CGSize(width: 44, height: 44)
        #expect(CarPlayRebuild.fitted(CGSize(width: 400, height: 400), within: maximum) == CGSize(width: 44, height: 44),
                "a picture goes to the car in its own size")
        #expect(CarPlayRebuild.fitted(CGSize(width: 100, height: 50), within: maximum) == CGSize(width: 44, height: 22))
        #expect(CarPlayRebuild.fitted(CGSize(width: 20, height: 30), within: maximum) == CGSize(width: 20, height: 30))
        #expect(CarPlayRebuild.fitted(.zero, within: maximum) == .zero)
    }

    @Test("every row's picture goes through the car's size", .needsTheSources)
    func everyRowAsksTheSize() throws {
        let code = try car()
        #expect(code.contains("CPListItem.maximumImageSize"), "nobody asks the size a row's picture may have")
        let rows = code.components(separatedBy: "CPListItem(").dropFirst()
        let withPicture = rows.filter { $0.prefix(200).contains("image: ") }
        let fitted = withPicture.filter { $0.prefix(200).contains("image: Self.rowImage(") || $0.prefix(200).contains("image: rowImage(") }
        #expect(withPicture.count == fitted.count, "\(withPicture.count - fitted.count) rows hand their picture over in its own size")
    }

    // MARK: The player's speed

    @Test("the speed is subscribed anew only for another player")
    func oneSubscriptionPerPlayer() {
        let a = NSObject()
        let b = NSObject()
        #expect(!CarPlayRebuild.resubscribes(current: ObjectIdentifier(a), new: ObjectIdentifier(a)),
                "every change of the title or the orders subscribes the speed anew")
        #expect(CarPlayRebuild.resubscribes(current: ObjectIdentifier(a), new: ObjectIdentifier(b)))
        #expect(CarPlayRebuild.resubscribes(current: ObjectIdentifier(a), new: nil))
        #expect(CarPlayRebuild.resubscribes(current: nil, new: ObjectIdentifier(b)))
        withExtendedLifetime((a, b)) {}
    }

    @Test("the player's extras update once per signal", .needsTheSources)
    func theExtrasUpdateOnce() throws {
        let code = try car()
        #expect(code.contains("CarPlayRebuild.resubscribes(current:"), "the speed is subscribed anew on every signal")
        #expect(code.contains(".dropFirst()"), "a new subscription fires at once beside the signal's own update")
    }
}

/// A measurement, not a change: what a rebuild of every tab computes from
/// the rows the car shares with the app, at a large library (500 shows with
/// 40 episodes each, 2,000 books; 22,000 titles). The car itself is not here
/// (Xcode 27 shows no CarPlay in the simulator); the templates, the covers
/// and the system's own drawing are not measured. The numbers stand in the
/// test log (`CARPLAYMESS`); the case holds only that the measure ran.
@MainActor
@Suite(.serialized)
struct CarPlayRebuildMeasureTests {
    static let shows = 500
    static let episodesPerShow = 40
    static let books = 2_000

    /// The median and the longest of ten calls, in milliseconds.
    static func timed(_ body: (Int) -> Void) -> (median: Double, max: Double) {
        var durations: [Double] = []
        for round in 0..<10 {
            let started = Date()
            body(round)
            durations.append(Date().timeIntervalSince(started) * 1000)
        }
        let sorted = durations.sorted()
        return (sorted[sorted.count / 2], sorted.last ?? 0)
    }

    static func showSet(_ salt: Int) -> [PodcastShow] {
        (0..<shows).map { show in
            let feed = "https://feeds.example.org/\(salt)/\(show).xml"
            let key = PodcastIdentity.feedKey(feed)
            return PodcastShow(id: "feed:\(key)", title: "Show \(show)", author: nil, artworkURL: nil,
                               description: nil, feedURL: feed,
                               episodes: (0..<episodesPerShow).map { episode in
                                   PodcastEpisode(guid: "rss:\(key):\(episode)", title: "Episode \(episode)",
                                                  audioURL: "https://feeds.example.org/\(salt)/\(show)/\(episode).mp3",
                                                  pubDate: Double(1_700_000_000 - episode * 86_400), duration: 1_800)
                               })
        }
    }

    @Test("Measurement: the shared rows a rebuild of every tab computes, at 22,000 titles")
    func theRowsOfARebuild() {
        let shows = Self.showSet(0)
        let fresh = (0..<10).map { Self.showSet($0 + 1) }
        let episodes = shows.flatMap(\.episodes).map { LibraryItem(id: $0.guid, media: nil, addedAt: nil) }
        let books = (0..<Self.books).map { LibraryEntry(item: LibraryItem(id: "li_book-\($0)", media: nil, addedAt: nil), progress: nil) }
        let newestBuilt = Self.timed { round in _ = PodcastSections.newestPerShow(shows: fresh[round], limit: 500) }
        _ = SharedRows.newEpisodeIds(shows: shows, limit: 500)
        let newestKept = Self.timed { _ in _ = SharedRows.newEpisodeIds(shows: shows, limit: 500) }
        let continued = Self.timed { _ in
            _ = SharedRows.continueStreams(books: books, episodes: episodes, hidden: [:], browsed: [])
        }
        for (name, time) in [("newestPerShow_built", newestBuilt), ("newEpisodeIds_kept", newestKept),
                             ("continueStreams", continued)] {
            print(String(format: "CARPLAYMESS shows=%d episodes=%d books=%d step=%@ ms_median=%.1f ms_max=%.1f",
                         Self.shows, episodes.count, Self.books, name, time.median, time.max))
        }
        #expect(episodes.count == Self.shows * Self.episodesPerShow)
    }

    /// The rest of a rebuild, each step with the thread it runs on in the
    /// car (`SharedRows` and the scene delegate are on the main actor; only
    /// the sections before Continue are computed detached). Continue takes
    /// the titles under way, so it is measured at that size too; the first
    /// case fed it every episode, an upper bound.
    @Test("Measurement: the other steps of a rebuild, with their thread")
    func theOtherStepsOfARebuild() throws {
        let suite = "carplay-measure-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let shows = Self.showSet(0)
        let episodes = shows.flatMap(\.episodes).map { LibraryItem(id: $0.guid, media: nil, addedAt: nil) }
        let underWay = Array(episodes.prefix(200))
        let booksUnderWay = (0..<50).map { LibraryEntry(item: LibraryItem(id: "li_book-\($0)", media: nil, addedAt: nil), progress: nil) }
        func titled(_ count: Int) -> [LibraryEntry] {
            (0..<count).map { LibraryEntry(item: CatalogDatabaseTests.item("li_book-\($0)", title: "Book \(($0 * 7_919) % count)"), progress: nil) }
        }
        let books = titled(Self.books)
        let library = titled(22_000)
        var positions: [String: [Double]] = [:]
        for (index, item) in episodes.enumerated() { positions[item.id] = [Double(index % 1_800), 1_700_000_000_000 + Double(index)] }
        for index in 0..<Self.books { positions["li_book-\(index)"] = [600, 1_700_000_000_000 + Double(index)] }
        let lists = (0..<200).map { Double($0 * 31 % 200) }

        let steps: [(String, String, (Int) -> Void)] = [
            ("continueStreams_underWay", "main", { _ in
                _ = SharedRows.continueStreams(books: booksUnderWay, episodes: underWay, hidden: [:], browsed: []) }),
            ("listenAgain_positionless", "main", { _ in
                _ = ContinueSources.positionless(positions: positions, serverKnows: [], deadStore: defaults) }),
            ("allBooks_sorted_2000", "main", { _ in
                _ = LibraryViewModel.sortedFiltered(entries: books, sort: .titel, ascending: true, filter: .alle, downloadedIds: []) }),
            ("allBooks_sorted_22000", "main", { _ in
                _ = LibraryViewModel.sortedFiltered(entries: library, sort: .titel, ascending: true, filter: .alle, downloadedIds: []) }),
            ("podcastDownloads_ordered", "main", { _ in _ = DownloadKind.podcasts.ordered(episodes) }),
            ("playlists_sortedByChanged_200", "main", { _ in
                _ = PlaylistPresentation.sortedByChanged(lists) { Date(timeIntervalSince1970: $0) } }),
        ]
        for (name, thread, body) in steps {
            let time = Self.timed(body)
            print(String(format: "CARPLAYMESS step=%@ thread=%@ ms_median=%.1f ms_max=%.1f",
                         name, thread, time.median, time.max))
        }
        #expect(library.count == 22_000)
    }

    /// Counts the main thread's steps, one each millisecond, and keeps the
    /// longest gap between two: how long the main thread stood still.
    @MainActor final class Stall {
        var last = Date()
        var longest = 0.0
        var running = true
    }

    /// The longest stall of the main thread while `work` runs.
    static func stall(_ work: @MainActor () async -> Void) async -> Double {
        let stall = Stall()
        // One element per step of the counter, none kept: the next element
        // is a step taken after the wait for it began.
        let (steps, step) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(0))
        var nextStep = steps.makeAsyncIterator()
        let counter = Task { @MainActor in
            while stall.running {
                let now = Date()
                stall.longest = max(stall.longest, now.timeIntervalSince(stall.last) * 1000)
                stall.last = now
                step.yield(())
                try? await Task.sleep(for: .milliseconds(1))
            }
            step.finish()
        }
        // The counter runs before the work begins, and takes one step after
        // it ends, so a stall at the work's end is counted.
        _ = await nextStep.next()
        stall.longest = 0
        await work()
        _ = await nextStep.next()
        stall.running = false
        await counter.value
        return stall.longest
    }

    @Test("Measurement: the longest stall of the main thread while All Books sorts 22,000 books, before and after")
    func theLongestStallOfAllBooks() async {
        let books = (0..<22_000).map {
            LibraryEntry(item: CatalogDatabaseTests.item("li_book-\($0)", title: "Book \(($0 * 7_919) % 22_000)"), progress: nil)
        }
        let model = LibraryViewModel(provider: LocalProvider.shared, database: OwnDatabase.make())
        model.entries = books
        let before = await Self.stall {
            _ = LibraryViewModel.sortedFiltered(entries: books, sort: model.sortOption, ascending: model.sortAscending,
                                                filter: .alle, downloadedIds: [])
        }
        let after = await Self.stall { _ = await model.sortedEntriesOffMain() }
        print(String(format: "CARPLAYMESS step=allBooks_stall books=%d before_ms=%.1f after_ms=%.1f", books.count, before, after))
        #expect(books.count == 22_000)
    }
}
#endif
