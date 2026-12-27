// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A played mark on an episode of the server reaches the server also when it
/// was set before the shows were read.
@Suite(.ownStores)
@MainActor
struct PodcastMarkOnServerTests {
    private static let episode = PodcastServerStandIn.episode(1, of: "one")

    /// The episode as a row that outlived the start holds it.
    private static var item: LibraryItem {
        podcastLibraryItem(
            show: PodcastShow(id: "abspod:one", title: "one", author: nil, artworkURL: nil, description: nil, feedURL: "", episodes: []),
            episode: PodcastEpisode(guid: episode, title: "Episode 1", audioURL: "", pubDate: 0, duration: 600,
                                    description: nil, imageURL: nil))
    }

    private static var queued: [String: Bool] {
        AppStorageKeys.dictionary(AppStorageKeys.absPendingPlayedWrites) as? [String: Bool] ?? [:]
    }

    /// A router over what the provider has read.
    private static func router(_ provider: ABSPodcastProvider) -> ItemRouter {
        var router = ItemRouter.empty
        router.item = { provider.libraryItem(forEpisodeId: $0) }
        return router
    }

    /// Hands the marks of one act over and waits until they are through.
    private static func hand(_ items: [LibraryItem], _ played: Bool, to provider: ABSPodcastProvider) async {
        let marks = podcastMarkOnServer(items, played, router: router(provider), server: provider)
        #expect(marks != nil, "the mark was handed to no server")
        // may be nil: the line above says it.
        await marks?.value
    }

    private struct Write: Equatable {
        var position: Double?
        var finished: Bool?
    }

    /// The writes of the episode's progress, in their order.
    private static func writes(_ server: PodcastServerStandIn) -> [Write] {
        server.bodies("PATCH", "/api/me/progress/one/ep1").map {
            Write(position: $0["currentTime"] as? Double, finished: $0["isFinished"] as? Bool)
        }
    }

    @Test("a mark set before the shows are read goes to the server at once", .timeLimit(.minutes(1)), arguments: [true, false])
    func aMarkBeforeTheReadIsSent(played: Bool) async throws {
        let server = try await PodcastServerStandIn.start(shows: ["one"])
        defer { server.stop() }
        let provider = server.provider()
        await Self.hand([Self.item], played, to: provider)
        #expect(Self.writes(server) == [Write(position: played ? 600 : 0, finished: played)], "the mark was dropped")
        #expect(Self.queued.isEmpty)
    }

    @Test("a mark set before the shows are read waits while the server does not answer, then goes out", .timeLimit(.minutes(1)))
    func aMarkBeforeTheReadIsQueued() async throws {
        let server = try await PodcastServerStandIn.start(shows: ["one"])
        defer { server.stop() }
        server.change { $0.failing = [.write]; $0.refusal = 403 }
        let provider = server.provider()
        await Self.hand([Self.item], true, to: provider)
        #expect(Self.queued == [Self.episode: true], "the mark was dropped")
        server.change { $0.failing = [] }
        await provider.refresh()
        #expect(Self.writes(server).last == Write(position: 600, finished: true) && Self.queued.isEmpty)
    }

    @Test("a mark on an episode of a show the read missed is sent too, also when the list of the library names the show",
          .timeLimit(.minutes(1)), arguments: [false, true])
    func aMarkOnAMissedShowIsSent(listed: Bool) async throws {
        let server = try await PodcastServerStandIn.start(shows: ["one", "two"])
        defer { server.stop() }
        server.change { $0.failingShows = ["one"]; $0.listNamesFeeds = listed }
        let provider = server.provider()
        await provider.refresh()
        try #require(provider.shows.map(\.id) == ["abspod:two"], "the precondition: one show did not read")
        await Self.hand([Self.item], true, to: provider)
        #expect(Self.writes(server).count == 1, "the mark was dropped")
    }

    @Test("the marks of one act reach the server together, each once", .timeLimit(.minutes(1)))
    func manyMarksGoTogether() async throws {
        let server = try await PodcastServerStandIn.start(shows: ["one", "two"])
        defer { server.stop() }
        let provider = server.provider()
        await provider.refresh()
        let items = ["one", "two"].flatMap { show in
            (1...2).compactMap { provider.libraryItem(forEpisodeId: PodcastServerStandIn.episode($0, of: show)) }
        }
        try #require(items.count == 4, "the precondition: the shows were read")
        func reads() -> Int { server.server.requests.filter { $0.method == "GET" && $0.path == "/api/me" }.count }
        let before = reads()
        await Self.hand(items, true, to: provider)
        let paths = server.server.requests.filter { $0.method == "PATCH" }.map(\.path)
        #expect(paths.count == 4 && Set(paths).count == 4 && Self.queued.isEmpty, "\(paths)")
        #expect(reads() - before == 2, "the progress was read once for each mark")
    }

    @Test("the marks of one act wait together while the server's progress does not read", .timeLimit(.minutes(1)))
    func manyMarksWaitTogether() async throws {
        let server = try await PodcastServerStandIn.start(shows: ["one", "two"])
        defer { server.stop() }
        let provider = server.provider()
        await provider.refresh()
        let ids = ["one", "two"].flatMap { show in (1...2).map { PodcastServerStandIn.episode($0, of: show) } }
        let items = ids.compactMap { provider.libraryItem(forEpisodeId: $0) }
        try #require(items.count == 4, "the precondition: the shows were read")
        server.change { $0.failing = [.progress] }
        await Self.hand(items, true, to: provider)
        let sent = server.server.requests.filter { $0.method == "PATCH" }.map(\.path)
        #expect(sent.isEmpty, "the marks went one by one, past the server's own stand: \(sent)")
        #expect(Self.queued == Dictionary(uniqueKeysWithValues: ids.map { ($0, true) }))
    }

    @Test("signed out, a mark is handed to no server and does not wait for the next one")
    func signedOutNothingIsOwed() async throws {
        let server = try await PodcastServerStandIn.start(shows: ["one"])
        defer { server.stop() }
        let provider = ABSPodcastProvider.witness(client: APIClient(baseURL: server.server.url()))
        #expect(podcastMarkOnServer([Self.item], true, router: Self.router(provider), server: provider) == nil)
        #expect(Self.queued.isEmpty && server.server.requests.isEmpty)
    }

    /// The provider itself, not only the way to it: without a noted account
    /// and without an access there is nobody a mark could wait for. An access
    /// that cannot be read now is no sign-out, its mark waits.
    @Test("without an account and an access no mark waits, a place in the queue stays; an access that cannot be read lets it wait",
          .timeLimit(.minutes(1)), arguments: [1, 2], [false, true])
    func nobodyIsOwedAMark(count: Int, unread: Bool) async throws {
        let server = try await PodcastServerStandIn.start(shows: ["one"])
        defer { server.stop() }
        server.change { $0.failing = [.write]; $0.refusal = 403 }
        AppStorageKeys.set(nil, for: AppStorageKeys.absSignedInServer)
        let client = APIClient(baseURL: server.server.url())
        client.accessUnknown = unread
        let provider = ABSPodcastProvider.witness(client: client)
        let queue = SyncQueue(storage: RewindStartTests.Waiting(), defaults: AppStorageKeys.store)
        provider.standQueue = { queue }
        await queue.enqueue(itemId: Self.episode, currentTime: 200, duration: 600, isFinished: false)
        let ids = [Self.episode, PodcastServerStandIn.episode(2, of: "one")].prefix(count)
        let items = ids.map { LibraryItem(id: $0, media: nil, addedAt: nil) }
        if count == 1 { await provider.setPlayed(items[0], true) } else { await provider.setPlayed(items, true) }
        #expect(Self.queued == (unread ? Dictionary(uniqueKeysWithValues: ids.map { ($0, true) }) : [:]), "a mark of nobody waits for the next sign-in")
        #expect((queue.pendingUpdate(itemId: Self.episode) == nil) == unread, "a mark of nobody took a waiting place")
        #expect(unread || !server.server.requests.contains { $0.method == "PATCH" }, "it was sent to a server nobody is signed in to")
    }
}
#endif
