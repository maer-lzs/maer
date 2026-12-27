// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// How an automatic run ends for a show: a failure is kept with its reason
/// for the show's settings, a cancelled run is no failure and says nothing
/// about an earlier one, a run a page started outlives the page's task, and
/// it stops where the Wi-Fi, the switch or the subscription went.
@MainActor
struct AutoDownloadEndTests {
    private typealias Disk = AutoDownloadByHandTests.Disk

    /// A source whose details are the answer of the case.
    private final class Answering: AudioProvider {
        let answer: @MainActor @Sendable (String) throws -> LibraryItemDetail
        init(_ answer: @escaping @MainActor @Sendable (String) throws -> LibraryItemDetail) { self.answer = answer }
        var providerId: String { "auto-end" }
        var keepsMarksOnDevice: Bool { true }
        var capabilities: ProviderCapabilities { [] }
        var streamAuthHeaders: [String: String] { [:] }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail { try answer(itemId) }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { nil }
        func fetchAllProgress() async throws -> [String: BookProgress] { [:] }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {}
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    /// What the run saw of its own task.
    private final class Seen { var cancelled: Bool? }

    private func error(_ s: AutoDownloadByHandTests.Show) -> String? {
        PodcastAutoDownload.lastError(s.show.id, defaults: s.settings.defaults)
    }

    @Test("a download that ends without the file keeps its reason", arguments: [true, false])
    func aFailedDownloadKeepsItsReason(begins: Bool) async {
        let s = AutoDownloadByHandTests.Show(keep: 1)
        defer { s.end() }
        let disk = Disk()
        disk.begins = { _ in begins }
        disk.lands = { _ in false }
        // A start without room begins nothing and leaves its reason.
        if !begins { disk.onAsk = { disk.phases[$0] = .failed("no room") } }
        await s.run(disk)
        #expect(disk.asked == [s.e[0]], "the precondition: the run asked for the newest")
        #expect(error(s)?.contains(begins ? "torn" : "no room") == true, "the show says nothing: \(error(s) ?? "nil")")
    }

    @Test("a run whose downloads landed clears the reason of an earlier one")
    func aGoodRunClearsTheReason() async {
        let s = AutoDownloadByHandTests.Show(keep: 1)
        defer { s.end() }
        s.settings.defaults.set("earlier", forKey: PodcastAutoDownload.errorKey(s.show.id))
        await s.run(Disk())
        #expect(error(s) == nil)
    }

    @Test("a cancelled question is no failure and leaves the reason that stood", arguments: [nil, "earlier"] as [String?])
    func aCancelIsNoFailure(stood: String?) async {
        let s = AutoDownloadByHandTests.Show(keep: 2)
        defer { s.end() }
        s.settings.defaults.set(stood, forKey: PodcastAutoDownload.errorKey(s.show.id))
        await s.run(Disk(), source: { Answering { _ in throw URLError(.cancelled) } })
        #expect(error(s) == stood, "the show says: \(error(s) ?? "nil")")
    }

    @Test("a question that failed is still said")
    func aFailedQuestionIsSaid() async {
        let s = AutoDownloadByHandTests.Show(keep: 1)
        defer { s.end() }
        await s.run(Disk(), source: { Answering { _ in throw URLError(.badServerResponse) } })
        #expect(error(s) != nil)
    }

    /// What can end a run before its plan is done.
    enum Leaving: CaseIterable, Sendable { case wifi, switchedOff, unsubscribed, cancelled }

    /// The network and the subscriptions around a run.
    @MainActor
    private final class World {
        var online = true
        var followed: Set<String>
        /// How often the run asked for the shows the person has.
        var asksForTheShows = 0
        /// The episodes whose details the source was asked for.
        var fetched: [String] = []
        init(_ s: AutoDownloadByHandTests.Show) { followed = [s.show.id] }

        func leave(_ way: Leaving, _ s: AutoDownloadByHandTests.Show) {
            switch way {
            case .wifi: online = false
            case .switchedOff: s.settings.defaults.set(false, forKey: PodcastAutoDownload.flagKey(s.show.id))
            case .unsubscribed:
                followed = []
                PodcastAutoDownload.forgetLocal(s.show.id, defaults: s.settings.defaults)
            // The run's own task, as the system ends a background run.
            case .cancelled: withUnsafeCurrentTask { $0?.cancel() }
            }
        }

        func run(_ s: AutoDownloadByHandTests.Show, _ disk: Disk, whileAsked: @escaping @MainActor @Sendable () -> Void = {}) async {
            // For all shows it stays on: only the show itself can leave.
            s.settings.defaults.set(true, forKey: PodcastAutoDownload.generalOnKey)
            var router = ItemRouter.empty
            router.provider = { _ in
                Answering { id in
                    self.fetched.append(id)
                    whileAsked()
                    return AutoDownloadByHandTests.detail(id, tracks: [
                        ABSAudioTrack(index: 0, startOffset: 0, duration: 60, contentUrl: "/nowhere/0.mp3", metadata: nil),
                    ])
                }
            }
            await Task {
                await PodcastAutoDownload.run(shows: [s.show], router: router, disk: disk, wifi: { self.online }, followed: {
                    self.asksForTheShows += 1
                    return self.followed
                }, place: s.place, playState: { _ in .unplayed })
            }.value
        }
    }

    @Test("the Wi-Fi, the switch or the subscription gone or a cancel during a download ends the run after it", arguments: Leaving.allCases)
    func theRunStopsWhereItsReasonWent(way: Leaving) async {
        let s = AutoDownloadByHandTests.Show(keep: 3)
        defer { s.end() }
        let disk = Disk(), world = World(s)
        disk.onAsk = { _ in world.leave(way, s) }
        // A failure in a show the person left is not written back.
        disk.lands = { _ in way != .unsubscribed }
        s.settings.defaults.set("earlier", forKey: PodcastAutoDownload.errorKey(s.show.id))
        await world.run(s, disk)
        #expect(disk.asked == [s.e[0]], "the run went on without its reason: \(disk.asked)")
        #expect(world.fetched == [s.e[0]], "the source was still asked: \(world.fetched)")
        #expect(error(s) == (way == .unsubscribed ? nil : "earlier"), "the show says: \(error(s) ?? "nil")")
    }

    @Test("gone while the source answers, not even the first episode is loaded", arguments: Leaving.allCases)
    func theRunAsksAgainAfterTheDetails(way: Leaving) async {
        let s = AutoDownloadByHandTests.Show(keep: 3)
        defer { s.end() }
        let disk = Disk(), world = World(s)
        s.settings.defaults.set("earlier", forKey: PodcastAutoDownload.errorKey(s.show.id))
        await world.run(s, disk) { world.leave(way, s) }
        #expect(disk.asked.isEmpty, "the run loads without its reason: \(disk.asked)")
        #expect(error(s) == (way == .unsubscribed ? nil : "earlier"), "the show says: \(error(s) ?? "nil")")
    }

    @Test("a run with nothing to fetch reads the subscriptions once, not once more per show")
    func nothingToFetchAsksOnce() async {
        let s = AutoDownloadByHandTests.Show(keep: 3)
        defer { s.end() }
        let disk = Disk(), world = World(s)
        disk.downloaded = Set(s.e.prefix(3))
        s.own(disk.downloaded)
        await world.run(s, disk)
        #expect(disk.asked.isEmpty, "the precondition: nothing was missing")
        #expect(world.asksForTheShows == 1)
    }

    @Test("with the Wi-Fi, the switch and the subscription in place the whole plan is loaded")
    func theWholePlanIsLoaded() async {
        let s = AutoDownloadByHandTests.Show(keep: 3)
        defer { s.end() }
        let disk = Disk()
        await World(s).run(s, disk)
        #expect(disk.asked == Array(s.e.prefix(3)))
    }

    @Test("a run a page started goes on when the page's task is cancelled")
    func theRunOutlivesThePage() async {
        let seen = Seen()
        let page = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            await PodcastAutoDownload.apart { seen.cancelled = Task.isCancelled }
        }
        await page.value
        #expect(seen.cancelled == false, "the run was cancelled with the page")
    }
}
#endif
