// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Providers that show what is not so or say nothing, and the access and
/// cost of what a feed names.
@Suite(.ownStores)
struct ProviderShowTests {
    @Test("a change of server or account empties the music sources' memories")
    @MainActor
    func aChangeOfServerEmptiesTheMemories() async throws {
        let sub = try await SubsonicStand.start([
            "getPlaylist": #""playlist": {"id": "p", "name": "P", "entry": [{"id": "s1", "title": "One", "artist": "Anna", "albumId": "a1", "coverArt": "c1", "playCount": 4}]}"#,
            "getStarred2": #""starred2": {"album": [{"id": "a1", "name": "A"}]}"#])
        defer { sub.stop() }
        let list = "sub:playlist:p"
        _ = try await sub.provider.fetchItemDetail(itemId: list)
        #expect(await sub.provider.albumIsFavourite(itemId: "sub:album:a1") == true)
        #expect(sub.provider.trackPlayCounts(forItemId: list) == [4])
        #expect(await sub.provider.songIds(forItemId: list) == ["s1"])
        #expect(await sub.provider.playlistMosaicCoverIDs(forItemId: list) == ["c1"])
        #expect(await sub.provider.playlistArtistNames(forItemId: list) == ["Anna"])
        // The settings of this case name no server, so nothing is asked
        // afterwards and only what was kept could answer.
        sub.provider.reloadConfig()
        #expect(sub.provider.albumFavouriteSet == nil, "the starred albums survive a change of server")
        #expect(sub.provider.trackPlayCounts(forItemId: list).isEmpty)
        #expect(await sub.provider.songIds(forItemId: list).isEmpty)
        #expect(await sub.provider.playlistMosaicCoverIDs(forItemId: list).isEmpty)
        #expect(await sub.provider.playlistArtistNames(forItemId: list).isEmpty)

        let jf = try await JellyfinStand.start([
            "/Playlists/p/Items": #"{"Items": [{"Id": "s1", "Name": "One", "AlbumId": "a1", "UserData": {"PlayCount": 4}}]}"#,
            "/Users/u/Items": #"{"Items": [{"Id": "a1", "Name": "A"}]}"#])
        defer { jf.stop() }
        let other = "jf:playlist:p"
        _ = try await jf.provider.fetchItemDetail(itemId: other)
        #expect(await jf.provider.albumIsFavourite(itemId: "jf:album:a1") == true)
        #expect(jf.provider.trackPlayCounts(forItemId: other) == [4])
        #expect(await jf.provider.songIds(forItemId: other) == ["s1"])
        jf.provider.reloadConfig()
        #expect(jf.provider.albumFavouriteSet == nil, "the favorite albums survive a change of server")
        #expect(jf.provider.trackPlayCounts(forItemId: other).isEmpty)
        #expect(await jf.provider.songIds(forItemId: other).isEmpty)
    }

    /// The pictures of the playlists on Jellyfin answer only over a client:
    /// the settings then name a second server, whose list has another cover.
    @Test("a playlist of the next Jellyfin server shows its own pictures")
    @MainActor
    func theNextJellyfinServerShowsItsOwnPictures() async throws {
        let before = try await JellyfinStand.start(["/Playlists/p/Items": #"{"Items": [{"Id": "s1", "AlbumId": "a1"}]}"#])
        let next = try await JellyfinStand.start(["/Playlists/p/Items": #"{"Items": [{"Id": "s2", "AlbumId": "a2"}]}"#])
        defer { before.stop(); next.stop() }
        #expect(await before.provider.playlistMosaicCoverIDs(forItemId: "jf:playlist:p") == ["a1"])
        Self.signIn(to: next)
        before.provider.reloadConfig()
        #expect(await before.provider.playlistMosaicCoverIDs(forItemId: "jf:playlist:p") == ["a2"],
                "the pictures of the former server stand on the next one's list")
    }

    /// The settings of this case name the Jellyfin server of `stand`.
    @MainActor
    static func signIn(to stand: JellyfinStand) {
        AppStorageKeys.jellyfinServerURLValue = stand.server.url().absoluteString
        AppStorageKeys.jellyfinUsernameValue = "hoerer"
        AppStorageKeys.jellyfinUserIdValue = "u"
        AppStorageKeys.setJellyfinToken("token-2")
        AppStorageKeys.jellyfinEnabledValue = true
    }

    @Test("a failed fetch of the favorites is no empty set: the next look asks again")
    @MainActor
    func aFailedFavoritesFetchIsNoEmptySet() async throws {
        let sub = try await SubsonicStand.start(["getStarred2": #""starred2": {"album": [{"id": "a1", "name": "A"}]}"#])
        defer { sub.stop() }
        sub.block("getStarred2")
        #expect(await sub.provider.albumIsFavourite(itemId: "sub:album:a1") == nil, "a failed fetch says the album is not starred")
        #expect(sub.provider.albumFavouriteSet == nil, "a failed fetch of the starred albums counts as none starred")
        sub.block("getStarred2", false)
        #expect(await sub.provider.albumIsFavourite(itemId: "sub:album:a1") == true)

        let jf = try await JellyfinStand.start(["/Users/u/Items": #"{"Items": [{"Id": "a1", "Name": "A"}]}"#])
        defer { jf.stop() }
        jf.block("/Users/u/Items")
        #expect(await jf.provider.albumIsFavourite(itemId: "jf:album:a1") == nil, "a failed fetch says the album is no favorite")
        #expect(jf.provider.albumFavouriteSet == nil, "a failed fetch of the favorite albums counts as none")
        jf.block("/Users/u/Items", false)
        #expect(await jf.provider.albumIsFavourite(itemId: "jf:album:a1") == true)
    }

    @Test("a source that failed keeps its last stands in the union's progress")
    func aFailedSourceKeepsItsStands() {
        let a = ["sub:1": BookProgress(fraction: 0.2, isFinished: false, lastUpdate: 1)]
        let b = ["jf:2": BookProgress(fraction: 0.6, isFinished: false, lastUpdate: 1)]
        let merged = MusicUnion.progress(answers: ["sub": a], failed: ["jf"], last: ["sub": a, "jf": b])
        #expect(merged["sub:1"] != nil)
        #expect(merged["jf:2"] != nil, "the stands of the source that failed vanished for this pass")
    }

    @Test("the union keeps the last stands of a source that fails and says they are not known")
    @MainActor
    func theUnionAsksTheProgressRule() async throws {
        let sub = InMemoryMusicServer(prefix: "sub"), jf = InMemoryMusicServer(prefix: "jf")
        sub.progress = ["sub:album:1": BookProgress(fraction: 0.2, isFinished: false, lastUpdate: 1)]
        jf.progress = ["jf:album:2": BookProgress(fraction: 0.6, isFinished: false, lastUpdate: 1)]
        let union = MusicUnion(sources: [sub, jf])
        #expect(try await union.fetchAllProgress().count == 2)
        #expect(await union.progressKnown(itemId: "jf:album:2"))
        jf.refuses = [.progress]
        let after = try await union.fetchAllProgress()
        #expect(after["jf:album:2"]?.fraction == 0.6, "the stands of the source that failed vanished for this pass")
        #expect(after["sub:album:1"] != nil)
        #expect(await !union.progressKnown(itemId: "jf:album:2"), "the stands of the source that failed count as known")
        #expect(await union.progressKnown(itemId: "sub:album:1"))
    }

    @Test("a file of endless length gives a finite chapter end")
    func anEndlessFileGivesAFiniteEnd() {
        #expect(LocalLibrary.chapterEnd(start: 10, duration: 50) == 60)
        #expect(LocalLibrary.chapterEnd(start: 10, duration: .infinity).isFinite, "an endless file gives an endless chapter")
        #expect(LocalLibrary.chapterEnd(start: 10, duration: .nan).isFinite)
    }

    @Test("the chapters of a book in several files follow each other, and an endless file adds nothing")
    func theLibraryAsksTheChapterRule() {
        let chapters = LocalLibrary.chapters(ofFiles: [("one.mp3", 60), ("two.mp3", .infinity), ("three.mp3", 30)])
        #expect(chapters.map(\.start) == [0, 60, 60], "the chapter after an endless file starts nowhere: \(chapters)")
        #expect(chapters.map(\.end) == [60, 60, 90])
        #expect(chapters.map(\.title) == ["one", "two", "three"])
        #expect(chapters.map(\.id) == [0, 1, 2])
    }

    @Test("a length or a time mark that is endless or no number is none")
    func anEndlessNumberIsNone() {
        #expect(FreeCatalog.seconds("1:30") == 90)
        #expect(FreeCatalog.seconds("inf") == nil, "an endless track length is taken")
        #expect(FreeCatalog.seconds("nan") == nil)
        #expect(PodcastTranscript.timestamp("00:01:02.5") == 62.5)
        #expect(PodcastTranscript.timestamp("00:00:inf") == nil, "an endless time mark is taken")
        #expect(PodcastTranscript.timestamp("nan") == nil)
    }

    @Test("an expired dead mark does not keep an item from being marked dead again")
    func anExpiredMarkMarksAgain() throws {
        let suite = "dead-items-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        DeadCatalogItems.note(.dead, for: "archive:gone", now: start, defaults: defaults)
        let later = start.addingTimeInterval((DeadCatalogItems.ttlDays + 1) * 86_400)
        #expect(!DeadCatalogItems.isDead("archive:gone", now: later, defaults: defaults), "the precondition: the mark expired")
        DeadCatalogItems.note(.dead, for: "archive:gone", now: later, defaults: defaults)
        #expect(DeadCatalogItems.isDead("archive:gone", now: later, defaults: defaults),
                "an expired mark kept the item from being marked dead again")
    }

    @Test("a refresh that did not get its answers keeps the list it holds and stamps nothing")
    func aFailedRefreshKeepsTheList() {
        #expect(PodcastRecommendationsStore.lands(failedQueries: 0, held: 12, sameRound: true) == (true, true))
        #expect(PodcastRecommendationsStore.lands(failedQueries: 0, held: 0, sameRound: true) == (true, true))
        let failed = PodcastRecommendationsStore.lands(failedQueries: 2, held: 12, sameRound: true)
        #expect(failed.take == false && failed.stamp == false, "a thin pool replaced a good list for six hours")
        #expect(PodcastRecommendationsStore.lands(failedQueries: 2, held: 0, sameRound: true) == (true, false),
                "a first pool with questions missing counts as fresh for six hours")
        let moved = PodcastRecommendationsStore.lands(failedQueries: 0, held: 12, sameRound: false)
        #expect(moved.take == false && moved.stamp == false, "a change of language during the run was written over")
    }

    /// A directory whose charts name `shows`, or fail while `isDown`.
    @MainActor
    private final class Charts {
        var shows = ["https://feeds.example/one.xml"]
        var isDown = false
        /// The picture of every show, none when nil.
        var artwork: String?
        var redirects: [RedirectGuard] = []
        /// Runs while a chart is under way.
        var meanwhile: (() -> Void)?

        var directory: ITunesDirectory {
            ITunesDirectory(fetch: { [self] request, redirects in
                self.redirects.append(redirects)
                meanwhile?()
                if isDown { throw URLError(.notConnectedToInternet) }
                let picture = artwork.map { ", \"artworkUrl600\": \"\($0)\"" } ?? ""
                let named = shows.map { "{\"collectionName\": \"\($0)\", \"feedUrl\": \"\($0)\"\(picture)}" }.joined(separator: ",")
                let answer = request.url?.path.contains("lookup") == true
                    ? "{\"results\": [\(named)]}"
                    : #"{"feed": {"entry": [{"id": {"attributes": {"im:id": "1"}}}]}, "results": []}"#
                return (Data(answer.utf8), nil)
            })
        }
    }

    @Test("a refresh without an answer, or for a former language, keeps the list and is asked again")
    @MainActor
    func theRefreshAsksTheRule() async throws {
        let charts = Charts()
        let store = PodcastRecommendationsStore(directory: { charts.directory })
        await store.refreshIfNeeded()
        #expect(store.results.map(\.feedURL) == ["https://feeds.example/one.xml"], "the precondition: a list is held")

        charts.shows = ["https://feeds.example/two.xml"]
        charts.isDown = true
        store.invalidateForLanguageChange()
        await store.refreshIfNeeded()
        #expect(store.results.map(\.feedURL) == ["https://feeds.example/one.xml"], "questions without an answer emptied the list")

        charts.isDown = false
        charts.meanwhile = { charts.meanwhile = nil; store.invalidateForLanguageChange() }
        await store.refreshIfNeeded()
        #expect(store.results.map(\.feedURL) == ["https://feeds.example/two.xml"],
                "the caller that brought the language found a refresh running, and nobody asked for it again")
        let asked = charts.redirects.count
        await store.refreshIfNeeded()
        #expect(charts.redirects.count == asked, "a list that landed is asked again at once")
    }

    @Test("a pool for a former language does not land: the one asked after the change does")
    @MainActor
    func theFormerLanguageDoesNotLand() async throws {
        let charts = Charts()
        let store = PodcastRecommendationsStore(directory: { charts.directory })
        charts.meanwhile = {
            charts.meanwhile = nil
            charts.shows = ["https://feeds.example/late.xml"]
            store.invalidateForLanguageChange()
        }
        let before = store.contentVersion
        await store.refreshIfNeeded()
        #expect(store.results.map(\.feedURL) == ["https://feeds.example/late.xml"])
        #expect(store.contentVersion == before + 1, "the pool for the former language stood in between")
    }

    @Test("a show hidden while a refresh runs does not come back with it", .timeLimit(.minutes(1)))
    @MainActor
    func hiddenMeanwhileStaysOut() async throws {
        let charts = Charts()
        let store = PodcastRecommendationsStore(directory: { charts.directory })
        await store.refreshIfNeeded()
        let shown = try #require(store.results.first, "the precondition: a list is held")
        charts.shows = [shown.feedURL, "https://feeds.example/two.xml"]
        store.invalidateForLanguageChange()
        // The pool is filtered before its pictures are asked for: the tap
        // comes while the first picture has no answer yet.
        let pictures = try await LoopbackServer.start { _ in .silence }
        defer { pictures.stop() }
        charts.artwork = pictures.url("/cover.jpg").absoluteString
        let refresh = Task { await store.refreshIfNeeded() }
        while pictures.requests.isEmpty { await Task.yield() }
        store.hide(shown)
        pictures.reply { _ in .answer(.status(200)) }
        pictures.dropConnections()
        await refresh.value
        #expect(store.results.map(\.feedURL) == ["https://feeds.example/two.xml"], "\(store.results.map(\.feedURL))")
    }

    @Test("the list that stands keeps its reasons while a refresh runs and when it lands nothing", .timeLimit(.minutes(1)))
    @MainActor
    func theReasonsStayWithTheirList() async throws {
        try await OwnPodcastStore.run { subs in
            let feed = "https://feeds.example/theirs.xml"
            let mine = PodcastShow(id: "rss:mine", title: "Mine", author: "Example Radio", artworkURL: nil, description: nil,
                                   feedURL: "https://feeds.example/mine.xml", episodes: [])
            subs._seedForUITest([mine])
            let answers = Searches(answer: [PodcastSearchResult(title: "Theirs", author: "Example Radio", artworkURL: nil, feedURL: feed)])
            let store = PodcastRecommendationsStore(directory: { answers })
            await store.refreshIfNeeded()
            let shown = try #require(store.results.first, "the precondition: a list is held")
            let known = PodcastRecommendationsStore.Reason.sameAuthor("Example Radio", likeShow: "Mine")
            try #require(store.reason(for: shown) == known, "the precondition: the reason is known")
            answers.answer = nil
            var meanwhile: PodcastRecommendationsStore.Reason?
            answers.meanwhile = { meanwhile = store.reason(for: shown) }
            store.invalidateForLanguageChange()
            await store.refreshIfNeeded()
            #expect(meanwhile == known, "the reason went while the refresh asked")
            #expect(store.reason(for: shown) == known, "a refresh that landed nothing took the reason away")
        }
    }

    /// A directory of searches alone; nil is one that does not answer.
    @MainActor
    private final class Searches: PodcastDirectory {
        var answer: [PodcastSearchResult]?
        var meanwhile: (() -> Void)?
        init(answer: [PodcastSearchResult]?) { self.answer = answer }
        func search(_ term: String) async throws -> [PodcastSearchResult] {
            meanwhile?()
            guard let answer else { throw URLError(.notConnectedToInternet) }
            return answer
        }
    }

    @Test("a stored list of hidden shows that is no list is set aside before the next one is written")
    @MainActor
    func anUnreadableHiddenListIsSetAside() throws {
        let hiddenList = "podcastRecommendationsHidden"
        AppStorageKeys.set(["https://feeds.example/old.xml": 7], for: hiddenList)
        let store = PodcastRecommendationsStore(directory: { nil })
        store.hide(PodcastSearchResult(title: "New", author: nil, artworkURL: nil, feedURL: "https://feeds.example/new.xml"))
        #expect(AppStorageKeys.dictionary(hiddenList) as? [String: String] == store.hiddenByFeed && store.hiddenByFeed.count == 1)
        #expect(AppStorageKeys.dictionary(CorruptStore.asideKey(hiddenList)) != nil, "the list that did not read is gone for good")
    }

    @Test("charts whose every storefront failed are a failure, not an empty list")
    func failedChartsThrow() {
        #expect(DirectoryCharts.failed(answered: 0, asked: 3), "every storefront failed and the charts are empty")
        #expect(!DirectoryCharts.failed(answered: 1, asked: 3))
        #expect(!DirectoryCharts.failed(answered: 0, asked: 0))
    }

    @Test("the charts throw when no storefront answered, and answer an empty list only when one did")
    @MainActor
    func theChartsAskTheRule() async throws {
        let charts = Charts()
        charts.isDown = true
        await #expect(throws: DirectoryCharts.AllFailed.self) { _ = try await charts.directory.topPodcasts(genreId: nil) }
        charts.isDown = false
        charts.shows = []
        #expect(try await charts.directory.topPodcasts(genreId: nil).isEmpty)
    }

    @Test("a redirect to another origin leaves the feed's access behind")
    func aRedirectToAnotherOriginDropsTheAccess() throws {
        var request = URLRequest(url: try #require(URL(string: "https://cdn.example/feed.xml")))
        request.setValue("Basic c2VjcmV0", forHTTPHeaderField: "Authorization")
        let away = ServerHeaderRule.redirected(request, from: URL(string: "https://feeds.example/private.xml"), entries: [])
        #expect(away.value(forHTTPHeaderField: "Authorization") == nil, "the access goes to another origin")
        var home = URLRequest(url: try #require(URL(string: "https://feeds.example/moved.xml")))
        home.setValue("Basic c2VjcmV0", forHTTPHeaderField: "Authorization")
        let same = ServerHeaderRule.redirected(home, from: URL(string: "https://feeds.example/private.xml"), entries: [])
        #expect(same.value(forHTTPHeaderField: "Authorization") != nil, "the access stays on its own origin")
    }

    /// The session drops `Authorization` at every redirect, its own origin
    /// too, so a private feed that redirects on its own server would arrive
    /// there without its access. It comes back on the same origin and never
    /// goes to another.
    @Test("at the wire, a redirect on the feed's own origin carries its access once, to another port none")
    @MainActor
    func theAccessFollowsOnlyItsOwnOrigin() async throws {
        let origin = try HeaderRedirectMeasureTests.RecordingHost(body: Data("<rss/>".utf8), contentType: "application/rss+xml")
        let other = try HeaderRedirectMeasureTests.RecordingHost(body: Data("<rss/>".utf8), contentType: "application/rss+xml")
        try await origin.start()
        try await other.start()
        defer { origin.stop(); other.stop() }
        let value = "Basic cHJvYmU6cHJvYmU="
        for (tag, finalURL, host) in [("home", "http://127.0.0.1:\(origin.port)/final-home.xml", origin),
                                      ("away", "http://127.0.0.1:\(other.port)/final-away.xml", other)] {
            origin.redirect(to: try #require(URL(string: finalURL)))
            var request = URLRequest(url: try #require(URL(string: "http://127.0.0.1:\(origin.port)/start-\(tag)")))
            request.setValue(value, forHTTPHeaderField: "Authorization")
            // bearable, because the measured fact is the head the host recorded, not the answer
            _ = try? await RequestRetryPolicy.fetch(request, once: true)
            let finals = host.recorded.filter { $0.contains("/final-\(tag).xml") }
            try #require(!finals.isEmpty, "the redirect target was asked: \(tag)")
            let carried = finals.map { $0.components(separatedBy: "authorization: \(value.lowercased())").count - 1 }
            if tag == "home" {
                #expect(carried.allSatisfy { $0 == 1 }, "the feed's own origin lost its access at the redirect: \(carried)")
            } else {
                #expect(carried.allSatisfy { $0 == 0 }, "another origin got the feed's access: \(carried)")
            }
        }
    }

    @Test("a transcript is fetched only over https and read only up to its limit")
    func aTranscriptIsFetchedOnlyWhereItMay() throws {
        #expect(PodcastTranscript.fetchable(try #require(URL(string: "https://cdn.example/t.vtt"))))
        #expect(!PodcastTranscript.fetchable(try #require(URL(string: "file:///etc/hosts"))), "a feed names a file of the device")
        #expect(!PodcastTranscript.fetchable(try #require(URL(string: "http://cdn.example/t.vtt"))), "a transcript goes in clear")
        #expect(!PodcastTranscript.stopsReading(received: 200_000))
        #expect(!PodcastTranscript.stopsReading(received: PodcastTranscript.maxBytes))
        #expect(PodcastTranscript.stopsReading(received: PodcastTranscript.maxBytes + 1), "a transcript of any size is read whole")
    }

    @Test("the transcript service asks no address but https and stops at the limit")
    @MainActor
    func theTranscriptAsksItsRules() async throws {
        final class Wire { var asked: [URL?] = []; var sent = 0; var stated: Int? }
        let wire = Wire()
        let block = Data(repeating: 0x20, count: 1 << 20)
        let service = PodcastTranscriptService()
        service.read = { request in
            wire.asked.append(request.url)
            let head = wire.stated.map { ["Content-Length": String($0)] }
            let body = AsyncThrowingStream<Data, Error>(unfolding: {
                guard await wire.sent < 64 else { return nil }
                await MainActor.run { wire.sent += 1 }
                return block
            })
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: head), body)
        }
        for refused in ["file:///etc/hosts", "http://cdn.example/t.vtt"] {
            #expect(await service.transcript(for: refused) == nil)
        }
        #expect(wire.asked.isEmpty, "a feed reached \(wire.asked)")
        #expect(await service.transcript(for: "https://cdn.example/unstated.vtt") == nil)
        #expect(wire.sent > 0 && wire.sent < 64, "a transcript of any size is read whole: \(wire.sent) MB")
        wire.sent = 0
        wire.stated = 64 << 20
        #expect(await service.transcript(for: "https://cdn.example/stated.vtt") == nil)
        #expect(wire.sent == 0, "a body stated beyond the limit is read")
    }

    @Test("a directory follows a redirect only on its own origin")
    @MainActor
    func theDirectoryFollowsNoForeignRedirect() async throws {
        let charts = Charts()
        _ = try await charts.directory.topPodcasts(genreId: nil)
        _ = try await charts.directory.search("term")
        let index = PodcastIndexDirectory(key: "key", secret: nil, fetch: { _, redirects in
            charts.redirects.append(redirects)
            return (Data(#"{"feeds": [], "items": []}"#.utf8), nil)
        })
        let before = charts.redirects.count
        _ = try await index.search("term")
        _ = try await index.trending()
        _ = try await index.episodes(feedURL: "https://feeds.example/one.xml")
        #expect(before >= 3 && charts.redirects.count == before + 3, "a request went another way")
        let foreign = try #require(URL(string: "https://elsewhere.example/feed"))
        let task = URLSession.shared.dataTask(with: foreign)
        let response = try #require(HTTPURLResponse(url: foreign, statusCode: 302, httpVersion: nil, headerFields: nil))
        for redirects in charts.redirects {
            redirects.urlSession(.shared, task: task, willPerformHTTPRedirection: response,
                                 newRequest: URLRequest(url: foreign)) { _ in }
            #expect(redirects.refused, "the directory follows a redirect to another origin")
        }
    }
}
#endif
