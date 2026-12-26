// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// One refresh of the server's podcast shows: an empty answer after the
/// last show was deleted replaces the list; an empty answer because a fetch
/// failed keeps it.
struct ABSPodcastRefreshTests {
    nonisolated private struct Down: Error {}

    nonisolated private static func detail(_ id: String) -> LibraryItemDetail {
        LibraryItemDetail(id: id, media: LibraryItemMedia(metadata: nil, duration: nil, chapters: nil, tracks: nil),
                          userMediaProgress: nil)
    }

    nonisolated private static func listed(_ ids: String...) -> [ABSPodcastProvider.ListedShow] {
        ids.map { ABSPodcastProvider.ListedShow(id: $0) }
    }

    /// What the provider decides from one run.
    private func adopts(_ fetched: ABSPodcastProvider.FetchedShows) -> Bool {
        ABSPodcastRefreshRule.adopts(everyFetchAnswered: fetched.failures == 0,
                                     loadedAny: !fetched.details.isEmpty)
    }

    @Test("the last show deleted: every fetch answers empty, the list becomes empty")
    func theLastShowDeletedEmptiesTheList() async {
        let fetched = await ABSPodcastProvider.fetchShows(
            libraryIds: ["lib"], items: { _ in [] }, detail: { _ in throw Down() })
        #expect(fetched.failures == 0 && fetched.details.isEmpty, "the precondition: every fetch answered, nothing left")
        #expect(adopts(fetched), "a deleted last show stays visible")
    }

    @Test("the list of shows fails: the state stays")
    func aFailedItemListKeepsTheShows() async {
        let fetched = await ABSPodcastProvider.fetchShows(
            libraryIds: ["lib"], items: { _ in throw Down() }, detail: { Self.detail($0) })
        #expect(fetched.failures == 1 && fetched.details.isEmpty)
        #expect(!adopts(fetched), "a failed fetch emptied the shows")
    }

    @Test("all details fail: the state stays")
    func failedDetailsKeepTheShows() async {
        let fetched = await ABSPodcastProvider.fetchShows(
            libraryIds: ["lib"], items: { _ in Self.listed("a", "b", "c") }, detail: { _ in throw Down() })
        #expect(fetched.failures == 3 && fetched.details.isEmpty)
        #expect(!adopts(fetched), "failed details emptied the shows")
    }

    @Test("something loaded, one fetch failed: what loaded counts as before")
    func aPartialRunTakesWhatCame() async {
        let fetched = await ABSPodcastProvider.fetchShows(
            libraryIds: ["one", "two"],
            items: { library in if library == "two" { throw Down() }; return Self.listed("a", "b") },
            detail: { id in if id == "b" { throw Down() }; return Self.detail(id) })
        #expect(fetched.failures == 2 && fetched.details.map(\.id) == ["a"])
        #expect(adopts(fetched))
    }

    /// A run whose failures are all absences ends as an answer: the server
    /// said which shows and libraries are gone, so the device that holds
    /// them adopts it and stamps the throttle. Before, such a run adopted
    /// nothing and held nothing back, so every mount asked again after
    /// five minutes and the gone shows stood for the session.
    @Test("a round of nothing but absences is an answer: the state is adopted, never neither adopted nor blocked")
    func aRunOfAbsencesAloneIsAnAnswer() async {
        let detailsGone = await ABSPodcastProvider.fetchShows(
            libraryIds: ["lib"], items: { _ in Self.listed("a", "b") }, detail: { _ in throw APIError.http(404, "") })
        #expect(detailsGone.failures == 0 && detailsGone.gone == 2 && detailsGone.details.isEmpty,
                "the precondition: every detail answered gone")
        #expect(adopts(detailsGone), "a run of gone shows was not adopted")
        let libraryGone = await ABSPodcastProvider.fetchShows(
            libraryIds: ["lib"], items: { _ in throw APIError.http(410, "") }, detail: { Self.detail($0) })
        #expect(libraryGone.failures == 0 && libraryGone.gone == 1, "the precondition: the list answered gone")
        #expect(adopts(libraryGone), "a run with its library gone was not adopted")
        // Gone beside a real failure: the failure holds back, as before.
        let mixed = await ABSPodcastProvider.fetchShows(
            libraryIds: ["lib"], items: { _ in Self.listed("gone", "down") },
            detail: { id in throw id == "gone" ? APIError.http(404, "") : APIError.http(503, "") })
        #expect(mixed.failures == 1 && mixed.gone == 1 && mixed.holdsBack)
        #expect(!adopts(mixed), "a real failure beside an absence emptied the shows")
        // Every class of a run with shows held ends as an answer or a holdback.
        for fetched in [detailsGone, libraryGone, mixed] {
            #expect(adopts(fetched) || fetched.holdsBack, "a run ended in neither: \(fetched.failures) failed, \(fetched.gone) gone")
        }
    }

    @Test("a refresh whose details fail keeps the shows, one the server answers empty empties them", .ownStores, .timeLimit(.minutes(1)))
    func theRefreshAsksTheRule() async throws {
        let server = try await PodcastServerStandIn.start(shows: ["one", "two"])
        defer { server.stop() }
        let provider = server.provider()
        await provider.refresh()
        try #require(provider.shows.map(\.id).sorted() == ["abspod:one", "abspod:two"], "the precondition: the shows were read")
        #expect(provider.lastRefreshMissed == 0 && provider.hasPodcasts)

        server.change { $0.failing = [.detail] }
        await provider.refresh()
        #expect(provider.shows.count == 2, "failed details emptied the shows")
        #expect(provider.lastRefreshMissed == 0, "shows known by their ids count as missing: \(provider.lastRefreshMissed)")

        server.change { $0.failing = []; $0.shows = [] }
        await provider.refresh()
        #expect(provider.shows.isEmpty, "a deleted last show stays visible")
    }

    @Test("a first refresh whose shows did not come is no answer, one that missed a show answers for the shows it named",
          .ownStores, .timeLimit(.minutes(1)))
    func aFailedFirstReadIsNoAnswer() async throws {
        let server = try await PodcastServerStandIn.start(shows: ["one", "two"])
        defer { server.stop() }
        let provider = server.provider()
        server.change { $0.failing = [.detail] }
        await provider.refresh()
        #expect(!provider.showsRead, "nothing came, and the server counts as read")
        server.change { $0.failing = [] }
        await provider.refresh()
        #expect(provider.showsRead && provider.shows.count == 2)
        server.change { $0.failing = [.libraries] }
        await provider.refresh()
        #expect(provider.lastRefreshMissed > 0, "a refresh without the list of libraries reads as whole: the mirror would create a show twice")
    }

    @Test("a show that never reads keeps its held version and stops nothing; one this device does not know leaves the answer open",
          .ownStores, .timeLimit(.minutes(1)))
    func aKnownShowThatFailsIsStillNamed() async throws {
        let server = try await PodcastServerStandIn.start(shows: ["one", "two"])
        defer { server.stop() }
        let provider = server.provider()
        await provider.refresh()
        let read = provider.shows.first { $0.id == "abspod:two" }
        let held = try #require(read, "the precondition: the show was read")
        let episode = PodcastServerStandIn.episode(1, of: "two"), twin = PodcastServerStandIn.feedEpisode(1, of: "two")

        server.change { $0.failingShows = ["two"] }
        await provider.refresh()
        #expect(provider.shows.first { $0.id == held.id } == held, "the show left with its failed read")
        #expect(provider.showsReadWhole, "one show that fails stops every following by a mechanism")
        #expect(provider.equivalentIds(episode) == [episode, twin] && provider.equivalentIds(twin) == [twin, episode]
                && provider.episodeHandles[episode] != nil, "its episodes lost their feed")

        server.change { $0.shows = ["one", "two", "three"]; $0.failingShows = ["two", "three"] }
        await provider.refresh()
        #expect(provider.lastRefreshMissed == 1 && !provider.showsReadWhole, "a show nobody here knows was passed over")

        server.change { $0.shows = ["one"]; $0.failingShows = [] }
        await provider.refresh()
        #expect(provider.shows.map(\.id) == ["abspod:one"], "a show deleted on the server stays")
    }

    private static func feedKey(_ show: String) -> String { PodcastIdentity.feedKey("\(PodcastServerStandIn.feed)?show=\(show)") }

    @Test("after a start a show that does not read is told apart by the feed its list names; without one the answer stays open",
          .ownStores, .timeLimit(.minutes(1)), arguments: [true, false])
    func anUnknownShowThatFailsIsNamedByItsList(named: Bool) async throws {
        let server = try await PodcastServerStandIn.start(shows: ["one", "two"])
        defer { server.stop() }
        server.change { $0.failingShows = ["two"]; $0.listNamesFeeds = named }
        let provider = server.provider()
        await provider.refresh()
        try #require(provider.shows.map(\.id) == ["abspod:one"], "the precondition: one show did not read")
        #expect(provider.showsReadWhole == named, "one broken show stops every following in each session")
        #expect(provider.unreadFeedKeys == (named ? [Self.feedKey("two")] : []))
        server.change { $0.failingShows = [] }
        await provider.refresh()
        #expect(provider.unreadFeedKeys.isEmpty && provider.showsReadWhole && provider.shows.count == 2)
    }

    @Test("a library whose list does not read keeps its shows; one the server says is gone goes", .ownStores, .timeLimit(.minutes(1)))
    func aFailedListTakesNoShowsAlong() async throws {
        let server = try await PodcastServerStandIn.start(shows: ["one", "deleted"])
        defer { server.stop() }
        server.change { $0.otherShows = ["far"] }
        let provider = server.provider()
        await provider.refresh()
        try #require(Set(provider.shows.map(\.id)) == ["abspod:one", "abspod:deleted", "abspod:far"], "the precondition: both libraries were read")
        // The list of the first library names a show the server lost since.
        server.change { $0.otherListFails = true; $0.failingShows = ["deleted"]; $0.refusal = 404 }
        await provider.refresh()
        #expect(Set(provider.shows.map(\.id)) == ["abspod:one", "abspod:far"],
                "a library that did not read took its shows along, or a show that is gone stays: \(provider.shows.map(\.id))")
        #expect(!provider.showsReadWhole, "a list that did not come counts as an answer")
        server.change { $0.otherListFails = false; $0.otherShows = [] }
        await provider.refresh()
        #expect(provider.shows.map(\.id) == ["abspod:one"], "a show no list names any more stays")
    }

    @Test("a refresh left while a list is on its way says nothing about the server", .ownStores, .timeLimit(.minutes(1)))
    func aRefreshLeftAtTheListIsNoFailure() async throws {
        let server = try await PodcastServerStandIn.start(shows: ["one"])
        defer { server.stop() }
        let provider = server.provider()
        await provider.refresh()
        try #require(provider.showsReadWhole, "the precondition: the server was read whole")
        server.change { $0.silent = [.items] }
        let asked = server.server.requests.filter { $0.path.hasSuffix("/items") }.count
        let left = Task { await provider.refresh() }
        await eventually("the list is asked") { server.server.requests.filter { $0.path.hasSuffix("/items") }.count > asked }
        left.cancel()
        await left.value
        #expect(provider.showsReadWhole, "a cancelled read counts as a missed show")
        #expect(provider.shows.count == 1)
    }

    @Test("a refresh the person left says nothing about the server", .ownStores, .timeLimit(.minutes(1)))
    func aLeftRefreshIsNoFailure() async throws {
        let server = try await PodcastServerStandIn.start(shows: ["one"])
        defer { server.stop() }
        let provider = server.provider()
        await provider.refresh()
        try #require(provider.showsReadWhole, "the precondition: the server was read whole")
        let left = Task { await provider.refresh() }
        left.cancel()
        await left.value
        #expect(provider.showsReadWhole, "a cancelled read counts as a missed show")
        #expect(provider.shows.count == 1)
    }

    @Test("a server that did not name all its shows says nothing about one it did not name", .ownStores)
    func aPartialAnswerIsNoAbsence() async throws {
        try await OwnPodcastStore.run { own in
            own.serverShows = { [PodcastShow(id: "abspod:one", title: "One", author: nil, artworkURL: nil, description: nil,
                                             feedURL: "https://feeds.example/one.xml", episodes: [])] }
            let one = PodcastIdentity.feedKey("https://feeds.example/one.xml"), two = PodcastIdentity.feedKey("https://feeds.example/two.xml")
            own.serverShowsWhole = { false }
            #expect(own.serverHolding(feedKey: one) == .held(title: "One") && own.serverHolding(feedKey: two) == .unread)
            own.serverShowsWhole = { true }
            #expect(own.serverHolding(feedKey: two) == .notThere)
            own.serverUnreadFeedKeys = { [two] }
            #expect(own.serverHolding(feedKey: two) == .unread, "a show that is only named reads as absent, or as held with nothing to bridge to")
            #expect(own.serverHolding(feedKey: PodcastIdentity.feedKey("https://feeds.example/three.xml")) == .notThere)
        }
    }

    /// The token is what the surfaces read their caches by, and the throttle
    /// may only hold back after an answer that was taken.
    @Test("every change of the shows counts the token up, and the throttle holds only after an adoption", .ownStores, .timeLimit(.minutes(1)))
    func everyChangeCountsTheTokenAndOnlyAnAdoptionStampsTheThrottle() async throws {
        let server = try await PodcastServerStandIn.start(shows: ["one"])
        defer { server.stop() }
        let provider = server.provider()
        func refreshed() async -> Int {
            let before = provider.changeToken
            await provider.refresh()
            return provider.changeToken - before
        }
        server.change { $0.failing = [.libraries] }
        #expect(await refreshed() == 0, "a failed refresh counted the token")
        #expect(!provider.showsRead, "a failed refresh counts as an answer")

        server.change { $0.failing = [] }
        #expect(await refreshed() > 0, "the shows changed without counting the token")
        #expect(provider.showsRead)
        let asked = server.server.requests.count
        await provider.refreshIfStale()
        #expect(server.server.requests.count == asked, "a fresh answer is asked again")

        server.change { $0.failing = [.detail] }
        #expect(await refreshed() == 0, "a refresh that kept the shows counted the token")

        server.change { $0.failing = [] }
        AppStorageKeys.absPodcastsEnabledValue = false
        #expect(await refreshed() > 0, "the source switched off without counting the token")
        #expect(provider.shows.isEmpty && !provider.hasPodcasts, "shows of a source switched off stay")
        AppStorageKeys.absPodcastsEnabledValue = true
        await provider.refresh()
        try #require(provider.shows.count == 1, "the precondition: the show is back")

        server.change { $0.hasLibrary = false }
        #expect(await refreshed() > 0, "the library left without counting the token")
        #expect(provider.shows.isEmpty && !provider.hasPodcasts)
    }

    /// A refresh that failed holds the implicit callers for the holdback:
    /// the loops of gpodder, Pinchflat and the cloud adoption ask per feed,
    /// and an unread server was asked again for every one of them. Which
    /// failures earn the holdback is one question at one place
    /// (`FetchHoldback.starts`), asked by both stamps: a show deleted on the
    /// server (404) is a finding, a cancellation is no failure.
    @Test("after a failed run no implicit caller asks before the block period ends; a rule says which errors block")
    func aFailedRunHoldsTheImplicitCallers() async {
        // The classes, through the fetch itself: a deleted show holds
        // nothing, a failing server holds, a cancellation holds nothing.
        func run(_ error: Error) async -> ABSPodcastProvider.FetchedShows {
            await ABSPodcastProvider.fetchShows(libraryIds: ["lib"], items: { _ in Self.listed("gone") },
                                                detail: { _ in throw error })
        }
        let deleted = await run(APIError.http(404, ""))
        #expect(deleted.failures == 0 && deleted.gone == 1 && !deleted.holdsBack,
                "a show deleted on the server counted as a failure or started a holdback")
        let failing = await run(APIError.http(503, ""))
        #expect(failing.failures == 1 && failing.holdsBack, "a failing server started no holdback")
        let cancelled = await run(CancellationError())
        #expect(!cancelled.holdsBack, "a cancellation started a holdback")
        let listDown = await ABSPodcastProvider.fetchShows(libraryIds: ["lib"], items: { _ in throw Down() },
                                                           detail: { _ in Self.detail("x") })
        #expect(listDown.holdsBack, "a failed item list started no holdback")
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(ABSPodcastRefreshRule.mayRefresh(lastRefreshAt: nil, failedAt: nil, now: now, maxAge: 300))
        #expect(!ABSPodcastRefreshRule.mayRefresh(lastRefreshAt: nil, failedAt: now.addingTimeInterval(-60), now: now, maxAge: 300),
                "a run that failed a minute ago is asked again")
        #expect(ABSPodcastRefreshRule.mayRefresh(lastRefreshAt: nil, failedAt: now.addingTimeInterval(-FetchHoldback.seconds), now: now, maxAge: 300))
        #expect(!ABSPodcastRefreshRule.mayRefresh(lastRefreshAt: now.addingTimeInterval(-60), failedAt: nil, now: now, maxAge: 300))
    }

    /// `maxAge: 0` leaves the throttle of an answered run out, so only the
    /// holdback of a failed one can keep the server unasked.
    @Test("a refresh that failed holds the implicit callers back until one is adopted; a show that is gone does not",
          .ownStores, .timeLimit(.minutes(1)), arguments: [PodcastServerStandIn.Endpoint.libraries, .detail])
    func theRefreshHoldsTheImplicitCallers(failing: PodcastServerStandIn.Endpoint) async throws {
        let server = try await PodcastServerStandIn.start(shows: ["one"])
        defer { server.stop() }
        let provider = server.provider()
        func isAsked() async -> Bool {
            let before = server.server.requests.count
            await provider.refreshIfStale(maxAge: 0)
            return server.server.requests.count > before
        }
        await provider.refresh()
        try #require(provider.shows.count == 1, "the precondition: the show was read")
        server.change { $0.failing = [failing] }
        await provider.refresh()
        #expect(await !isAsked(), "a run that failed just now is asked again")

        server.change { $0.failing = [] }
        await provider.refresh()
        #expect(await isAsked(), "an adoption keeps the holdback of the run before")

        server.change { $0.failing = [failing]; $0.refusal = 404 }
        await provider.refresh()
        #expect(await isAsked(), "an absence started a holdback")
    }

    /// A refusal that can pass keeps a played mark queued; one that answers
    /// the same every time drops it (the mark stays on the device).
    @Test("the queue of played marks keeps what passes by and drops what always answers the same")
    func theQueueKeepsWhatCanPass() {
        for status in [nil, 401, 403, 429, 500, 503] as [Int?] {
            #expect(ABSPlayedWriteRetry.keeps(status: status), "\(String(describing: status)) dropped a mark that can pass")
        }
        for status in [400, 404, 410, 422] {
            #expect(!ABSPlayedWriteRetry.keeps(status: status), "\(status) is retried for ever")
        }
        #expect(ABSPodcastProvider.refusalStatus(APIError.http(404, "")) == 404)
        #expect(ABSPodcastProvider.refusalStatus(URLError(.notConnectedToInternet)) == nil)
    }

    /// What a person or another part of the app sets off at the server, the
    /// endpoint that refuses it and the line it leaves.
    nonisolated enum Call: CaseIterable, Sendable {
        case availability, libraries, items, detail, progressOfTheRefresh, progress
        case mark, queuedMark, history, newShowLibraries, newShowFeed, newShowFolders, newShow, coverOfTheNewShow, cover, episodes, download, delete

        var failing: PodcastServerStandIn.Endpoint {
            switch self {
            case .availability, .libraries, .newShowLibraries: .libraries
            case .items: .items
            case .detail: .detail
            case .progressOfTheRefresh, .progress: .progress
            case .mark, .queuedMark, .history: .write
            case .newShowFeed, .episodes: .feed
            case .newShowFolders: .library
            case .newShow: .create
            case .coverOfTheNewShow, .cover: .cover
            case .download: .download
            case .delete: .delete
            }
        }

        var line: String {
            switch self {
            case .availability: "ABSPOD availability failed, kept:"
            case .libraries: "ABSPOD libraries failed, shows kept:"
            case .items: "ABSPOD items failed library=lib:"
            case .detail: "ABSPOD detail failed item=line-detail:"
            case .progressOfTheRefresh: "ABSPOD progress failed, kept:"
            case .progress: "ABSPOD progress refresh failed, kept:"
            case .mark: "ABSPOD mark played failed item=abspod:line-mark:ep1 queued=false:"
            case .queuedMark: "ABSPOD played write failed item=abspod:line-queuedMark:ep1 kept=false:"
            case .history: "ABSPOD history push failed item=abspod:line-history:ep1:"
            case .newShowLibraries: "ABSPOD new show step=libraries failed:"
            case .newShowFeed: "ABSPOD new show step=podcasts/feed failed:"
            case .newShowFolders: "ABSPOD new show step=libraries/id failed:"
            case .newShow: "ABSPOD new show step=POST podcasts failed:"
            case .coverOfTheNewShow: "ABSPOD cover not pushed show=new:"
            case .cover: "ABSPOD cover not lifted show=line-cover:"
            case .episodes: "ABSPOD feed episodes failed:"
            case .download: "ABSPOD episode download failed:"
            case .delete: "ABSPOD show delete failed:"
            }
        }
    }

    @Test("a call the server refuses leaves its line, and none of them counts the progress as read",
          .ownStores, .timeLimit(.minutes(1)), arguments: Call.allCases)
    func noCallOfTheFileEndsWithoutALine(call: Call) async throws {
        let show = call == .coverOfTheNewShow ? "new" : "line-\(call)"
        let server = try await PodcastServerStandIn.start(shows: [show])
        defer { server.stop() }
        let provider = server.provider()
        await provider.refresh()
        let held = try #require(provider.shows.first, "the precondition: the show was read")
        let episode = PodcastServerStandIn.episode(1, of: show)
        let item = try #require(provider.libraryItem(forEpisodeId: episode))
        if call == .queuedMark { AppStorageKeys.set([episode: true], for: AppStorageKeys.absPendingPlayedWrites) }
        if call == .history {
            ListeningStore.store(PodcastServerStandIn.feedEpisode(1, of: show), entry: [120, 5000], epoch: nil)
        }
        // The library is asked by itself only when its list names no folder.
        server.change { $0.failing = [call.failing]; $0.listNamesFolders = call != .newShowFolders }
        let token = provider.changeToken
        let since = Date()
        switch call {
        case .availability: await provider.refreshAvailability()
        case .libraries, .items, .detail, .progressOfTheRefresh: await provider.refresh()
        case .progress:
            #expect(await provider.freshEpisodeProgress() == nil, "a failed read is handed on as the server's progress")
            #expect(provider.changeToken == token, "a failed read counted the token")
        case .mark: await provider.setPlayed(item, true)
        case .queuedMark: await provider.flushPendingPlayedWrites()
        case .history: await provider.pushLocalHistoryToServer()
        case .newShowLibraries, .newShowFeed, .newShowFolders, .newShow:
            #expect(await provider.subscribeOnServer(feedURL: PodcastServerStandIn.feed) != nil, "a refused show is told as subscribed")
        case .coverOfTheNewShow: _ = await provider.subscribeOnServer(feedURL: "\(PodcastServerStandIn.feed)?show=new")
        case .cover: await provider.updateShowCover(showId: held.id, coverURL: "https://pictures.example.com/large.jpg")
        case .episodes: #expect(await provider.availableEpisodes(for: held).failed, "a feed that did not read is told as all on the server")
        case .download:
            let one = FeedEpisode(id: "g", title: "t", publishedAt: 1, duration: 1, enclosureUrl: "u", raw: ["title": "t"])
            #expect(await provider.downloadEpisode(showId: held.id, episode: one) != nil, "a refused download is told as done")
        case .delete: #expect(await provider.deleteShowOnServer(showId: held.id) != nil, "a refused delete is told as done")
        }
        #expect(try !AppLogLines.library(since: since, prefix: call.line).isEmpty, "no line: \(call.line)")
    }

    @Test("the history goes to the server with its position and whether it is finished, and the handles come and go with the shows",
          .ownStores, .timeLimit(.minutes(1)))
    func oneFormOfAWriteAndShowsWithTheirHandles() async throws {
        let server = try await PodcastServerStandIn.start(shows: ["push"])
        defer { server.stop() }
        let provider = server.provider()
        await provider.refresh()
        let first = PodcastServerStandIn.episode(1, of: "push")
        #expect(provider.episodeHandles[first] == ServerEpisodeHandle(guid: "guid-push-1", enclosure: "https://media.example.com/push-1.mp3"))
        #expect(provider.episodeHandles.count == 2)
        #expect(provider.bridgedABSId(forRSS: PodcastServerStandIn.feedEpisode(1, of: "push")) == first)

        ListeningStore.store(PodcastServerStandIn.feedEpisode(1, of: "push"), entry: [120, 5000], epoch: nil)
        ListeningStore.store(PodcastServerStandIn.feedEpisode(2, of: "push"), entry: [ProgressMark.playedSentinel, 5000], epoch: nil)
        await provider.pushLocalHistoryToServer()
        let begun = try #require(server.bodies("PATCH", "/api/me/progress/push/ep1").first)
        #expect(begun["currentTime"] as? Double == 120 && begun["isFinished"] == nil, "\(begun)")
        let finished = try #require(server.bodies("PATCH", "/api/me/progress/push/ep2").first)
        #expect(finished["isFinished"] as? Bool == true, "a finished episode went out as begun: \(finished)")

        server.change { $0.hasLibrary = false }
        await provider.refresh()
        #expect(provider.shows.isEmpty && provider.episodeHandles.isEmpty, "handles stay without their shows")
        #expect(provider.bridgedABSId(forRSS: PodcastServerStandIn.feedEpisode(1, of: "push")) == nil)
    }
}
#endif
