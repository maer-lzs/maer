// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Network
import os
import SQLite3
@testable import Maer

/// A bulk import over many feeds: dead feeds do not hold it for minutes,
/// every feed that did not answer is named and can be asked again, and
/// each feed's answer is its own even with several in flight.
@MainActor
struct BulkImportTests {
    @MainActor final class Tally {
        var inFlight = 0
        var most = 0
        var calls = 0
    }

    @Test("dead feeds do not hold up the import, at most four at once, each named and marked for catching up")
    func deadFeedsDoNotHoldTheImport() async throws {
        let (subs, cleanup) = try await Self.store()
        defer { cleanup() }
        let run = UUID().uuidString.prefix(8)
        let dead = (0..<8).map { "https://dead\($0).example/\(run)/feed.xml" }
        let live = "https://live.example/\(run)/feed.xml"
        let tally = Tally()
        let gate = Gate()
        // Every feed waits until the witness has counted.
        subs._testFeedFetcher = { url in
            await MainActor.run { tally.inFlight += 1; tally.most = max(tally.most, tally.inFlight); tally.calls += 1 }
            await gate.pass()
            await MainActor.run { tally.inFlight -= 1 }
            if url.host == "live.example" { return .show(Self.show(url, title: "Live Show")) }
            return .failed(.timeout)
        }
        var library = ForeignLibrary(feedURLs: dead + [live], states: [])
        for (index, feed) in dead.enumerated() { library.feedTitles[feed] = "Dead Show \(index)" }

        let importing = Task { [library] in await subs.importForeignLibrary(library) }
        await eventually("four feeds are asked while none has answered") { tally.inFlight == FeedFetchPatience.bulkWidth }
        gate.open()
        let result = await importing.value

        #expect(FeedFetchPatience.bulkWidth == 4)
        #expect(tally.calls == 9, "each feed asked exactly once")
        #expect(tally.most == FeedFetchPatience.bulkWidth, "four in flight, never more: \(tally.most)")
        #expect(result.subscribed == 1 && result.subscribedTitles == ["Live Show"])
        #expect(result.failed == 8)
        #expect(result.unreached.map(\.title) == (0..<8).map { "Dead Show \($0)" }, "named by the source, in its order")
        #expect(result.unreached.allSatisfy { $0.reason == .timeout })
        for feed in dead {
            #expect(subs.feedsNotFollowed[PodcastIdentity.feedKey(feed)]?.reason == .timeout,
                    "waits in Not followed yet with its reason")
        }
    }

    @Test("four at the same time, and the twin exit counts at exactly its show")
    func eachFeedAnswersForItself() async throws {
        let (subs, cleanup) = try await Self.store()
        defer { cleanup() }
        let run = UUID().uuidString.prefix(8)
        // A premium show of the same name is already held (token address).
        let premium = "https://premium.example/\(run)/feed.xml?token=abc"
        subs._testFeedFetcher = { url in .show(Self.show(url, title: "Twin Show")) }
        try #require(await subs.subscribe(urlString: premium, notesCloud: false))
        let twin = "https://free.example/\(run)/feed.xml"
        let other = "https://other.example/\(run)/feed.xml"
        // The twin answers last, while the other one is already done.
        let gate = Gate()
        subs._testFeedFetcher = { url in
            if url.host == "free.example" {
                await gate.pass()
                return .show(Self.show(url, title: "Twin Show"))
            }
            return .show(Self.show(url, title: "Other Show"))
        }
        let importing = Task { await subs.importForeignLibrary(ForeignLibrary(feedURLs: [twin, other], states: [])) }
        await eventually("the other show is followed") { subs.shows.contains { $0.feedURL == other } }
        gate.open()
        let result = await importing.value
        #expect(result.freeTwinsSkipped == 1, "the twin is counted as a twin")
        #expect(result.subscribed == 1 && result.subscribedTitles == ["Other Show"], "and the other as new: \(result.subscribedTitles)")
        #expect(!subs.shows.contains { $0.feedURL.contains("free.example") }, "the twin is not subscribed")
    }

    @Test("a state of another show with the title of our episode is not placed, one of the free twin of a held paid show is")
    func aTitleOfAnotherShowIsNotPlaced() async throws {
        let (subs, defaults, cleanup) = try await Self.storeAndDefaults()
        defer { cleanup() }
        let run = UUID().uuidString.prefix(8)
        let paid = "https://paid-\(run).example/feed.xml?token=abc"
        let twin = "https://free-\(run).example/feed.xml"
        subs._testFeedFetcher = { url in .show(Self.show(url, title: "Twin Show")) }
        try #require(await subs.subscribe(urlString: paid, notesCloud: false))
        func state(_ feed: String, _ title: String) -> ForeignListeningState {
            ForeignListeningState(feedURL: feed, episodeGUID: nil, enclosureURL: nil, episodeLink: nil,
                                  episodeTitle: title, position: 30, duration: 60, finished: false, stampedAt: 1_000)
        }
        let result = await subs.importForeignLibrary(ForeignLibrary(feedURLs: [twin], states: [
            state(twin, "Twin Show 0"), state("https://elsewhere-\(run).example/feed.xml", "Twin Show 1"),
        ]))
        try #require(result.freeTwinsSkipped == 1, "the precondition: the twin is known as one")
        #expect(result.progressApplied == 1 && result.unmatched == ["Twin Show 1"])
        #expect(result.unmatchedGroups.map(\.reasons) == [[.showUnknown: 1]], "the summary does not count it as unplaced")
        let placed = (0..<2).map { ListeningStore.backup("rss:bulk:paid-\(run).example-\($0)", in: defaults)?.first }
        #expect(placed == [30, nil], "\(placed)")
    }

    // MARK: - States per show (slice 2)

    /// Holds a fetch until the witness has looked.
    @MainActor final class Gate {
        var progress: [PodcastSubscriptions.ImportProgress] = []
        private var isOpen = false
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func pass() async {
            if isOpen { return }
            await withCheckedContinuation { waiting.append($0) }
        }

        func open() {
            isOpen = true
            waiting.forEach { $0.resume() }
            waiting = []
        }
    }

    /// Two shows with an episode of the same title. A's state reaches its
    /// episode by the enclosure; B's state carries only the title and a
    /// newer moment. B's feed does not answer.
    static func sameTitle(_ run: Substring) -> (a: String, b: String, aEpisode: String, library: ForeignLibrary) {
        let a = "https://a.example/\(run)/feed.xml"
        let b = "https://b.example/\(run)/feed.xml"
        let stateA = ForeignListeningState(feedURL: a, episodeGUID: nil, enclosureURL: "https://a.example/0.mp3",
                                           episodeLink: nil, episodeTitle: "Same Title", position: 120,
                                           duration: 3600, finished: false, stampedAt: 1_000)
        let stateB = ForeignListeningState(feedURL: b, episodeGUID: nil, enclosureURL: nil,
                                           episodeLink: nil, episodeTitle: "Same Title", position: 300,
                                           duration: 3600, finished: false, stampedAt: 2_000)
        return (a, b, "rss:bulk:\(run)-a", ForeignLibrary(feedURLs: [a, b], states: [stateA, stateB]))
    }

    static func sameTitleShow(_ url: URL, _ run: Substring) -> PodcastShow {
        PodcastShow(id: PodcastIdentity.feedKey(url.absoluteString), title: url.host ?? "-",
                    author: nil, artworkURL: nil, description: nil, feedURL: url.absoluteString,
                    episodes: [PodcastEpisode(guid: "rss:bulk:\(run)-\(url.host == "a.example" ? "a" : "b")", title: "Same Title",
                                              audioURL: "https://\(url.host ?? "x")/0.mp3",
                                              pubDate: 1, duration: 3600)])
    }

    @Test("a state that matches only by title never lands at the wrong show, even if its own is missing")
    func aTitleOnlyStateNeverLandsElsewhere() async throws {
        let (subs, defaults, cleanup) = try await Self.storeAndDefaults()
        let run = UUID().uuidString.prefix(8)
        let fixture = Self.sameTitle(run)
        defer { cleanup() }
        subs._testFeedFetcher = { url in
            url.host == "a.example" ? .show(Self.sameTitleShow(url, run)) : .failed(.timeout)
        }
        let result = await subs.importForeignLibrary(fixture.library)
        let entry = try #require(ListeningStore.backup(fixture.aEpisode, in: defaults), "A's own state was applied")
        #expect(entry.first == 120, "A holds its own state, not B's newer one: \(entry)")
        #expect(result.progressApplied == 1 && result.unmatched == ["Same Title"], "B's state waits unmatched")
    }

    @Test("the state of a show is in place as soon as it is followed, before the next feed answers; a second run does not fetch it again")
    func aShowsStatesLandWhenItIsFollowed() async throws {
        let (subs, defaults, cleanup) = try await Self.storeAndDefaults()
        let run = UUID().uuidString.prefix(8)
        let fixture = Self.sameTitle(run)
        defer { cleanup() }
        let gate = Gate()
        let tally = Tally()
        subs._testFeedFetcher = { url in
            await MainActor.run { tally.calls += 1 }
            if url.host == "a.example" { return .show(Self.sameTitleShow(url, run)) }
            // B stays silent until the witness has looked.
            await gate.pass()
            return .failed(.timeout)
        }
        let importing = Task { await subs.importForeignLibrary(fixture.library) { gate.progress.append($0) } }
        // An abort while B is still unanswered keeps A's state.
        await eventually("A's state stands while B is unanswered") {
            ListeningStore.backup(fixture.aEpisode, in: defaults)?.first == 120
        }
        gate.open()
        _ = await importing.value
        let seen = gate.progress
        #expect(seen.first == .init(done: 0, total: 2), "the run says where it starts: \(seen)")
        #expect(seen.contains(.init(done: 1, total: 2)) && seen.contains(.init(done: 2, total: 2)))
        #expect(seen.last?.matching == true, "and ends matching the rest")

        tally.calls = 0
        _ = await subs.importForeignLibrary(fixture.library)
        #expect(tally.calls == 1, "a second run asks only the feed it does not hold: \(tally.calls)")
    }

    @Test("the ladder takes only the allowed rungs and counts titles across the whole source")
    func theLadderTakesOnlyTheRungsItIsGiven() {
        let target = ForeignMatchTarget(id: "e1", rawGUID: "g1", enclosureURL: "https://x.example/1.mp3",
                                        link: nil, title: "Only Title", feedKey: "k")
        let byTitle = ForeignListeningState(feedURL: nil, episodeGUID: nil, enclosureURL: nil, episodeLink: nil,
                                            episodeTitle: "Only Title", position: 10, duration: nil,
                                            finished: false, stampedAt: nil)
        let byGUID = ForeignListeningState(feedURL: nil, episodeGUID: "g1", enclosureURL: nil, episodeLink: nil,
                                           episodeTitle: nil, position: 20, duration: nil,
                                           finished: false, stampedAt: nil)
        let exact: Set<ForeignStateMatcher.Step> = [.guid, .enclosure, .link]
        let key: (String) -> String = { $0 }
        #expect(ForeignStateMatcher.plan(states: [byTitle], targets: [target], feedKeyOf: key).matches.count == 1,
                "all rungs: the title decides")
        #expect(ForeignStateMatcher.plan(states: [byTitle], targets: [target], steps: exact, feedKeyOf: key).matches.isEmpty,
                "the exact rungs leave a title-only state for the end")
        #expect(ForeignStateMatcher.plan(states: [byGUID], targets: [target], steps: exact, feedKeyOf: key).matches.first?.step == .guid)
        // The same title twice in the whole source: a remainder with one of
        // them must not look unique.
        let twice = [byTitle, byTitle]
        #expect(ForeignStateMatcher.plan(states: [byTitle], targets: [target], titleStates: twice, feedKeyOf: key).matches.isEmpty)
    }

    // MARK: - Background (slice 3)

    /// Background time that ends when the witness says so.
    @MainActor final class FakeWork: BackgroundWork {
        var begun = 0
        var ended = 0
        var expire: (@MainActor () -> Void)?
        func begin(_ name: String, expired: @escaping @MainActor () -> Void) -> BackgroundWorkToken {
            begun += 1
            expire = expired
            return BackgroundWorkToken(raw: begun)
        }
        func end(_ token: BackgroundWorkToken) { ended += 1 }
    }

    @Test("if the background time ends, the import stops at the next show boundary, says where, keeps what was done and a second run continues")
    func anExpiredImportStopsAndContinues() async throws {
        let (subs, defaults, cleanup) = try await Self.storeAndDefaults()
        let run = UUID().uuidString.prefix(8)
        let feeds = (0..<8).map { "https://stop\($0)-\(run).example/feed.xml" }
        let episodes = (0..<8).map { "rss:bulk:stop\($0)-\(run).example-0" }
        defer {
            cleanup()
            for id in episodes { ListeningStore.clearBackup(id, in: defaults); ForeignMarks.clear(id, in: defaults) }
        }
        let states = (0..<8).map {
            ForeignListeningState(feedURL: feeds[$0], episodeGUID: nil,
                                  enclosureURL: "https://stop\($0)-\(run).example/0.mp3", episodeLink: nil,
                                  episodeTitle: nil, position: 60, duration: 600, finished: false, stampedAt: 1_000)
        }
        let library = ForeignLibrary(feedURLs: feeds, states: states)
        let work = FakeWork()
        subs.backgroundWork = work
        let tally = Tally()
        let gate = Gate()
        subs._testFeedFetcher = { url in
            let call = await MainActor.run { () -> Int in tally.calls += 1; return tally.calls }
            // The system ends the time while the second show is asked.
            if call == 2 { await MainActor.run { work.expire?() } }
            await gate.pass()
            return .show(Self.show(url, title: url.host ?? "-", episodes: 1))
        }
        let importing = Task { await subs.importForeignLibrary(library) }
        await eventually("the first shows are under way") { tally.calls == FeedFetchPatience.bulkWidth }
        gate.open()
        let first = await importing.value
        let asked = tally.calls
        #expect(asked == FeedFetchPatience.bulkWidth, "the shows in flight finish, no new one starts: \(asked)")
        #expect(first.stoppedAt == asked && first.notAsked == 8 - asked, "it says where it stopped")
        #expect(first.unreached.isEmpty && first.failed == 0, "a show never asked is not a show that failed")
        #expect(first.progressApplied == asked, "what each followed show brought is kept")
        #expect(work.begun == 1 && work.ended == 1, "the time is asked for once and given back")

        tally.calls = 0
        subs.backgroundWork = FakeWork()
        let second = await subs.importForeignLibrary(library)
        #expect(tally.calls == 8 - asked, "the second run asks only the shows it does not hold: \(tally.calls)")
        #expect(second.stoppedAt == nil && second.notAsked == 0)
        #expect(episodes.allSatisfy { ListeningStore.backup($0, in: defaults)?.first == 60 }, "every show's state stands")
    }

    // MARK: - One attempt, a short silence, against a real socket

    static func request(_ stand: Stand, silence: TimeInterval) throws -> URLRequest {
        var request = URLRequest(url: try #require(URL(string: "http://127.0.0.1:\(stand.port)/feed.xml")))
        request.timeoutInterval = silence
        return request
    }

    @Test("one attempt instead of the ladder, against a silent and a failing host", arguments: [true, false])
    func onceAsksOnce(_ once: Bool) async throws {
        let session = URLSession(configuration: .ephemeral)
        let attempts = once ? 1 : 3
        let server = try await LoopbackServer.start { $0.path == "/silent" ? .silence : .answer(.status(500)) }
        defer { server.stop() }
        var pauses: [Int] = []

        var silent = URLRequest(url: server.url("/silent"))
        silent.timeoutInterval = 0.2
        let error = await #expect(throws: URLError.self) {
            _ = try await RequestRetryPolicy.fetch(silent, session: session, once: once, pause: { pauses.append($0) })
        }
        #expect(error?.code == .timedOut)
        await eventually("a silent host is asked \(attempts) times") { server.requests.count == attempts }
        #expect(pauses == (once ? [] : RequestRetryPolicy.transientBackoffMs))

        let (_, answer) = try await RequestRetryPolicy.fetch(URLRequest(url: server.url("/failing")), session: session,
                                                             once: once, pause: { _ in })
        #expect(answer?.statusCode == 500)
        #expect(server.requests.count == 2 * attempts, "a failing host was asked \(server.requests.count - attempts) times")
    }

    @Test("a large living feed that delivers slowly but steadily gets through the short silence")
    func aSlowSteadyFeedArrives() async throws {
        let stand = try await Stand.start(.trickle(bytes: 32, gapMs: 200))
        defer { stand.stop() }
        let session = URLSession(configuration: .ephemeral)
        // Thirty-two bytes over more than 6 s, never more than 0.2 s apart,
        // against a silence limit of five seconds: the whole transfer is
        // longer than the limit, no gap comes near it. Under a limit of one
        // second a machine that stands still for a moment reaches it, and the
        // case measures the load, not the path.
        let (data, answer) = try await RequestRetryPolicy.fetch(try Self.request(stand, silence: 5),
                                                                session: session, once: true)
        #expect(answer?.statusCode == 200)
        #expect(data.count == 32, "the whole body arrived: \(data.count)")
    }

    @Test("every reader names the show as the source names it")
    func everyReaderNamesItsFeeds() throws {
        let opml = """
        <?xml version="1.0"?><opml version="2.0"><body>\
        <outline type="rss" text="Plain Show" xmlUrl="https://plain.example/feed"/>\
        <outline type="rss" title="Titled Show" xmlUrl="https://titled.example/feed"/>\
        </body></opml>
        """
        let fromOPML = try #require(OvercastOPML.parse(Data(opml.utf8)))
        #expect(fromOPML.feedTitles == ["https://plain.example/feed": "Plain Show",
                                        "https://titled.example/feed": "Titled Show"])

        let antenna = AntennaPodDatabase.library(
            feeds: [.init(id: 1, title: "Antenna Show", downloadURL: "https://antenna.example/rss", state: 0)],
            items: [], media: [])
        #expect(antenna.feedTitles == ["https://antenna.example/rss": "Antenna Show"])

        let pocket = PocketCastsAPI.library(podcasts: [.init(uuid: "p1", title: "Pocket Show")],
                                            feedURLs: ["p1": "https://pocket.example/rss"],
                                            states: [:], episodes: [:])
        #expect(pocket.feedTitles == ["https://pocket.example/rss": "Pocket Show"])

        // Apple: a database of the shape the Mac writes, reduced to the
        // columns the reader asks for.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("apple-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: file) }
        var db: OpaquePointer?
        try #require(sqlite3_open(file.path, &db) == SQLITE_OK)
        let sql = """
        CREATE TABLE ZMTPODCAST (ZFEEDURL TEXT, ZSUBSCRIBED INTEGER, ZTITLE TEXT);
        CREATE TABLE ZMTEPISODE (ZENCLOSUREURL TEXT);
        INSERT INTO ZMTPODCAST VALUES ('https://apple.example/feed', 1, 'Apple Show');
        INSERT INTO ZMTPODCAST VALUES ('https://gone.example/feed', 0, 'Not Followed');
        """
        try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(db)
        let apple = try #require(PodcastImport.readAppleLibrary(at: file))
        #expect(apple.feedURLs == ["https://apple.example/feed"])
        #expect(apple.feedTitles == ["https://apple.example/feed": "Apple Show"], "only the followed show, by its name")
    }

    @Test("an Apple state carries its show and is in place as soon as it is followed")
    func appleStatesCarryTheirShow() async throws {
        let run = UUID().uuidString.prefix(8)
        let a = "https://a-\(run).example/feed.xml"
        let b = "https://b-\(run).example/feed.xml"
        let gone = "https://gone-\(run).example/feed.xml"
        let aEpisode = "rss:bulk:a-\(run).example-0"
        // A database of the shape the Mac writes: episodes name their show
        // by row number. Two followed shows, one no longer followed, and
        // one episode without a show.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("apple-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: file) }
        var db: OpaquePointer?
        try #require(sqlite3_open(file.path, &db) == SQLITE_OK)
        let sql = """
        CREATE TABLE ZMTPODCAST (Z_PK INTEGER PRIMARY KEY, ZFEEDURL TEXT, ZSUBSCRIBED INTEGER, ZTITLE TEXT);
        CREATE TABLE ZMTEPISODE (ZENCLOSUREURL TEXT, ZPLAYHEAD REAL, ZDURATION REAL, ZPODCAST INTEGER);
        INSERT INTO ZMTPODCAST VALUES (1, '\(a)', 1, 'Apple A');
        INSERT INTO ZMTPODCAST VALUES (2, '\(b)', 1, 'Apple B');
        INSERT INTO ZMTPODCAST VALUES (3, '\(gone)', 0, 'Apple Gone');
        INSERT INTO ZMTEPISODE VALUES ('https://a-\(run).example/0.mp3', 120, 600, 1);
        INSERT INTO ZMTEPISODE VALUES ('https://b-\(run).example/0.mp3', 200, 600, 2);
        INSERT INTO ZMTEPISODE VALUES ('https://gone-\(run).example/0.mp3', 50, 600, 3);
        INSERT INTO ZMTEPISODE VALUES ('https://orphan-\(run).example/0.mp3', 30, 600, NULL);
        """
        try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(db)

        let library = try #require(PodcastImport.readAppleLibrary(at: file))
        #expect(library.feedURLs == [a, b])
        let byEnclosure = Dictionary(uniqueKeysWithValues: library.states.compactMap { state in
            state.enclosureURL.map { ($0, state) }
        })
        try #require(byEnclosure.count == 4, "every played row is a state: \(library.states.count)")
        #expect(byEnclosure["https://a-\(run).example/0.mp3"]?.feedURL == a)
        #expect(byEnclosure["https://a-\(run).example/0.mp3"]?.showTitle == "Apple A")
        #expect(byEnclosure["https://b-\(run).example/0.mp3"]?.feedURL == b)
        #expect(byEnclosure["https://gone-\(run).example/0.mp3"]?.feedURL == gone, "a show no longer followed is still named")
        #expect(byEnclosure["https://orphan-\(run).example/0.mp3"]?.feedURL == nil, "no show, no feed")

        // The import: A answers, B stays silent until the witness has looked.
        let (subs, defaults, cleanup) = try await Self.storeAndDefaults()
        defer { cleanup() }
        let gate = Gate()
        subs._testFeedFetcher = { url in
            if url.host == "a-\(run).example" { return .show(Self.show(url, title: "Apple A", episodes: 1)) }
            await gate.pass()
            return .failed(.timeout)
        }
        let importing = Task { await subs.importForeignLibrary(library) }
        // An abort while B is still unanswered keeps A's state.
        await eventually("A's Apple state stands while B is unanswered") {
            ListeningStore.backup(aEpisode, in: defaults)?.first == 120
        }
        gate.open()
        _ = await importing.value
    }

    @Test("an import over more feeds than go at once asks a failing server once per feed, not a ladder each", .ownStores)
    func theBulkPatience() async throws {
        let server = try await LoopbackServer.start { _ in .answer(.status(500)) }
        defer { server.stop() }
        let (subs, cleanup) = try await Self.store()
        defer { cleanup() }
        // A server the person entered keeps its http address.
        KnownServers.remember(server.url().absoluteString, service: .audiobookshelf)
        let run = UUID().uuidString.prefix(8)
        let paths = (0..<FeedFetchPatience.bulkWidth + 2).map { "/\(run)-\($0)/feed.xml" }
        let library = ForeignLibrary(feedURLs: paths.map { server.url($0).absoluteString }, states: [])
        let result = await PodcastFeedAuth.$reading.withValue({ _ in .missing }) {
            await subs.importForeignLibrary(library)
        }
        #expect(server.requests.map(\.path).sorted() == paths.sorted(), "asked: \(server.requests.map(\.path))")
        #expect(result.failed == paths.count, "each is named: \(result.unreached)")
    }

    @Test("a fetch of a bulk run waits eight seconds of silence, one a person asked for the session's own limit")
    func theBulkSilence() async throws {
        #expect(!FeedFetchPatience.patient.asksOnce && FeedFetchPatience.bulk.asksOnce, "a person's own fetch keeps its further attempts")
        let server = try await LoopbackServer.start { _ in .silence }
        defer { server.stop() }
        let limits: [(FeedFetchPatience, TimeInterval)] = [(.bulk, 8), (.patient, URLRequest(url: server.url()).timeoutInterval)]
        for (patience, limit) in limits {
            let url = server.url("/\(UUID().uuidString.prefix(8))/feed.xml")
            let fetching = Task {
                await PodcastFeedAuth.$reading.withValue({ _ in .missing }) {
                    await PodcastSubscriptions.fetchOutcome(feedURL: url, patience: patience)
                }
            }
            await eventually("the feed is asked") { server.requests.contains { $0.path == url.path } }
            let asking = await URLSession.maer.allTasks.first { $0.originalRequest?.url == url }
            #expect(asking?.originalRequest?.timeoutInterval == limit, "\(patience)")
            // The server never answers; the witness ends the question.
            asking?.cancel()
            _ = await fetching.value
        }
    }

    // MARK: - Size

    @Test("an import writes the marks once per application, not per episode")
    func marksAreWrittenOncePerApply() async throws {
        let (subs, defaults, cleanup) = try await Self.storeAndDefaults()
        let run = UUID().uuidString.prefix(8)
        let feed = "https://marks-\(run).example/feed.xml"
        let ids = (0..<30).map { "rss:bulk:marks-\(run).example-\($0)" }
        defer {
            cleanup()
            for id in ids { ListeningStore.clearBackup(id, in: defaults); ForeignMarks.clear(id, in: defaults) }
        }
        let states = (0..<30).map {
            ForeignListeningState(feedURL: feed, episodeGUID: nil,
                                  enclosureURL: "https://marks-\(run).example/\($0).mp3", episodeLink: nil,
                                  episodeTitle: nil, position: 60, duration: 600, finished: false,
                                  stampedAt: Double(1_000 + $0), archived: $0 < 5)
        }
        subs._testFeedFetcher = { url in .show(Self.show(url, title: "Marks", episodes: 30)) }
        _ = ForeignMarks.importedIDs(in: defaults)
        _ = ForeignMarks.isArchived("", in: defaults)
        let writes = ForeignMarks.listWrites
        let result = await subs.importForeignLibrary(ForeignLibrary(feedURLs: [feed], states: states))
        try #require(result.progressApplied == 30, "every state was applied: \(result.progressApplied)")
        #expect(ForeignMarks.listWrites - writes == 2, "one write for imported, one for archived: \(ForeignMarks.listWrites - writes)")
        #expect(ForeignMarks.importedIDs(in: defaults).isSuperset(of: ids))
        let archived = ids.prefix(5).filter { ForeignMarks.isArchived($0, in: defaults) }
        #expect(archived.count == 5)
    }

    @Test("the ladder keeps the preferred state per episode, even across many states")
    func theLadderKeepsOnePreferredStatePerEpisode() throws {
        let count = 3_000
        let targets = (0..<count).map { e in
            ForeignMatchTarget(id: "t\(e)", rawGUID: "g\(e)", enclosureURL: "https://x.example/\(e).mp3",
                               link: nil, title: "t \(e)", feedKey: "k")
        }
        // Every episode twice in the source: for even ones the second
        // state is newer, for odd ones older.
        let states = (0..<count).flatMap { e -> [ForeignListeningState] in
            let first = ForeignListeningState(feedURL: nil, episodeGUID: nil, enclosureURL: "https://x.example/\(e).mp3",
                                              episodeLink: nil, episodeTitle: nil, position: 10, duration: 600,
                                              finished: false, stampedAt: 10_000)
            var second = first
            second.position = 20
            second.stampedAt = e.isMultiple(of: 2) ? 20_000 : 5_000
            return [first, second]
        }
        let plan = ForeignStateMatcher.plan(states: states, targets: targets, feedKeyOf: { $0 })
        try #require(plan.matches.count == count, "one match per episode: \(plan.matches.count)")
        let byTarget = Dictionary(uniqueKeysWithValues: plan.matches.map { ($0.targetID, $0.state.position) })
        let wrong = (0..<count).filter { byTarget["t\($0)"] != ($0.isMultiple(of: 2) ? 20 : 10) }
        #expect(wrong.isEmpty, "the newer state is kept, whichever came first: \(wrong.prefix(5))")
        #expect(plan.unmatched.isEmpty)
    }
}
#endif
