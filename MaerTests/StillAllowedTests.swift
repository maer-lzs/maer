// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import os
@testable import Maer

/// A request that waits at the network door is asked once more before it
/// leaves whether its source may still speak: after the turn of its host and
/// after the pause before a repeat. Switched off meanwhile, it ends as
/// cancelled and the server gets nothing.
@Suite(.timeLimit(.minutes(1)))
struct StillAllowedTests {
    /// The switch of a source, turned off in the middle of a case.
    nonisolated final class Switch: Sendable {
        private let on = OSAllocatedUnfairLock(initialState: true)
        var isOn: Bool { on.withLock { $0 } }
        func turnOff() { on.withLock { $0 = false } }
    }

    /// Counts what reached the server.
    nonisolated final class Arrivals: Sendable {
        private let total = OSAllocatedUnfairLock(initialState: 0)
        var count: Int { total.withLock { $0 } }
        func note() { total.withLock { $0 += 1 } }
    }

    private static func request(_ host: String) throws -> URLRequest {
        URLRequest(url: try #require(URL(string: "https://\(host)/question")))
    }

    /// Turns until the courtesy holds a request of the host's group.
    private static func held(_ courtesy: HostCourtesy, host: String) async {
        let group = HostCourtesyRule.group(of: host)
        while await courtesy.counts(group: group).held < 1 { await Task.yield() }
    }

    /// One question through the gate; its answer names no status.
    nonisolated private static func ask(_ request: URLRequest, still: StillAllowed?, through courtesy: HostCourtesy,
                                        arrivals: Arrivals) async throws {
        _ = try await RequestRetryPolicy.courteously(request, still: still, through: courtesy) {
            arrivals.note()
            return ((), URLResponse())
        }
    }

    // MARK: - The turn of the host

    @Test("a request held for the next second of its host is not sent once its source is off, and one without a question is",
          arguments: [true, false])
    func theHeldTurnAsksAgain(handsInTheQuestion: Bool) async throws {
        let host = "musicbrainz.org"
        let clock = HostCourtesyTests.HandInstant()
        let courtesy = clock.courtesy()
        let source = Switch(), arrivals = Arrivals()
        let request = try Self.request(host)
        await courtesy.leave(try await courtesy.enter(request.url), status: 200, retryAfter: nil)

        let question: StillAllowed = { source.isOn }
        let still = handsInTheQuestion ? question : nil
        let waiting = Task { try await Self.ask(request, still: still, through: courtesy, arrivals: arrivals) }
        await Self.held(courtesy, host: host)
        #expect(arrivals.count == 0, "the precondition: the request waits for its turn")
        source.turnOff()
        clock.advance(.seconds(1))

        if handsInTheQuestion {
            await #expect(throws: CancellationError.self) { try await waiting.value }
            #expect(arrivals.count == 0, "the server was asked after its source was switched off")
        } else {
            try await waiting.value
            #expect(arrivals.count == 1)
        }
        #expect(await courtesy.counts(group: "musicbrainz").inFlight == 0, "the refused request keeps its place")
    }

    @Test("a request that waits for a free place gives the place on when its source went off")
    func theHeldPlaceIsGivenOn() async throws {
        let host = "archive.org"
        let courtesy = HostCourtesyTests.HandInstant().courtesy()
        let source = Switch(), refused = Arrivals(), sent = Arrivals()
        let request = try Self.request(host)
        var places: [HostCourtesy.Pass] = []
        for _ in 0..<4 { places.append(try await courtesy.enter(request.url)) }

        let waiting = Task { try await Self.ask(request, still: { source.isOn }, through: courtesy, arrivals: refused) }
        await Self.held(courtesy, host: host)
        let other = Task { try await Self.ask(request, still: { true }, through: courtesy, arrivals: sent) }
        while await courtesy.counts(group: host).held < 2 { await Task.yield() }
        source.turnOff()
        await courtesy.leave(try #require(places.first), status: 200, retryAfter: nil)

        await #expect(throws: CancellationError.self) { try await waiting.value }
        try await other.value
        #expect(refused.count == 0, "the server was asked after its source was switched off")
        #expect(sent.count == 1, "the next request in line never got the place")
    }

    // MARK: - The pause before a repeat, against a real socket

    @Test("a repeat after 429 or 5xx is not sent once the source is off, and the last answer does not stand for it",
          arguments: [429, 503])
    func theRepeatAsksAgain(status: Int) async throws {
        let server = try await LoopbackServer.start { _ in .answer(.status(status)) }
        defer { server.stop() }
        let source = Switch()
        await #expect(throws: CancellationError.self) {
            _ = try await RequestRetryPolicy.fetch(URLRequest(url: server.url("/list")), still: { source.isOn },
                                                   pause: { _ in source.turnOff() })
        }
        #expect(server.requests.count == 1, "the repeat went out: \(server.requests.count) requests")
    }

    /// The ways of the door that take the question.
    enum Way: CaseIterable {
        case retrying, single, guarded, chunks
    }

    @Test("every way of the door that takes the question asks it before it sends", arguments: Way.allCases)
    func everyWayAsks(_ way: Way) async throws {
        let server = try await LoopbackServer.start { _ in .answer(.json("{}")) }
        defer { server.stop() }
        func ask(_ still: StillAllowed?) async throws {
            let request = URLRequest(url: server.url("/list"))
            switch way {
            case .retrying: _ = try await HTTP.data(for: request, still: still)
            case .single: _ = try await HTTP.data(for: request, lane: .stream, still: still)
            case .guarded: _ = try await HTTP.data(for: request, redirects: .followingNone(), still: still)
            case .chunks:
                let (_, chunks) = try await HTTP.chunks(for: request, lane: .mass, still: still)
                for try await _ in chunks {}
            }
        }
        await #expect(throws: CancellationError.self) { try await ask { false } }
        #expect(server.requests.isEmpty, "the server was asked with its source switched off")
        try await ask { true }
        #expect(server.requests.count == 1)
    }

    // MARK: - The end is a cancellation, never a failure

    @Test("a question to Gutenberg's mirror refused by the switch ends as cancelled, not with the failed answer of www")
    func theMirrorEndsCancelled() async throws {
        let www = try #require(URL(string: "https://www.gutenberg.org/cache/epub/84/pg84.rdf"))
        try #require(GutenbergRoute.mirror(of: www) != nil, "the precondition: the mirror holds the file")
        let failed = HTTPURLResponse(url: www, statusCode: 503, httpVersion: nil, headerFields: nil)
        await #expect(throws: CancellationError.self) {
            _ = try await GutenbergMirror.fetch(URLRequest(url: www), rests: { _ in false }) { request in
                guard request.url == www else { throw CancellationError() }
                return (Data(), failed)
            }
        }
    }

    @Test("charts whose question was refused by the switch end as cancelled, and the genre page takes it as off", .ownStores)
    func theChartsEndCancelled() async throws {
        AppStorageKeys.store.set(true, forKey: ExternalSources.appleCatalog.storageKey)
        let charts = ITunesDirectory(fetch: { _, _ in throw CancellationError() })
        await #expect(throws: CancellationError.self) { _ = try await charts.topPodcasts(genreId: nil) }

        #expect(await SearchDoor.topShows(genreId: 1, ask: { _, _ in throw CancellationError() }) == nil,
                "a page that was left says nothing about the charts")
        AppStorageKeys.store.set(false, forKey: ExternalSources.appleCatalog.storageKey)
        let off = await SearchDoor.topShows(genreId: 1, ask: { _, _ in throw CancellationError() })
        #expect(off?.isEmpty == true, "a source switched off meanwhile reads as a directory that failed")
    }

    // MARK: - Which switch a question hangs on

    @Test("the question reads the switches when it is asked, and one switch off is enough", .ownStores)
    func theQuestionReadsTheSwitchLate() {
        let both = ExternalSources.still(ExternalSources.librivox, ExternalSources.internetArchive)
        for source in [ExternalSources.librivox, ExternalSources.internetArchive] {
            AppStorageKeys.store.set(true, forKey: source.storageKey)
        }
        #expect(both())
        AppStorageKeys.store.set(false, forKey: ExternalSources.internetArchive.storageKey)
        #expect(!both(), "the question kept the answer of the moment it was made")
    }

    @Test("a search for LibriVox's collection hangs on LibriVox, every other one on the Internet Archive")
    func theSearchNamesItsSource() throws {
        let librivox = try #require(ArchiveOrgClient.archiveBaseQuery(for: .librivox))
        #expect(ArchiveOrgClient.source(ofQuery: librivox).key == ExternalSources.librivox.key)
        #expect(ArchiveOrgClient.source(ofQuery: librivox + " AND language:(ger)").key == ExternalSources.librivox.key)
        // The other books name the collection of LibriVox only to leave it out.
        let others = try #require(ArchiveOrgClient.archiveBaseQuery(for: .archiveBooks))
        for query in [others, ArchiveOrgClient.oldTimeRadioQuery] {
            #expect(ArchiveOrgClient.source(ofQuery: query).key == ExternalSources.internetArchive.key, "\(query)")
        }
    }

    @Test("a logo search in the station catalog hangs on both switches, a cover of the Cover Art Archive on its own", .ownStores)
    func theHostNamesTheSwitch() throws {
        let mirror = try #require(RadioBrowserClient.mirrors.first)
        let catalog = try #require(URL(string: mirror + "/json/stations"))
        let wikidata = try #require(URL(string: "https://www.wikidata.org/w/api.php"))
        let commons = try #require(URL(string: "https://upload.wikimedia.org/a.png"))
        let archiveCover = try #require(CoverArtArchive.frontURL(mbid: "0"))
        let other = try #require(URL(string: "https://covers.example/a.jpg"))
        for source in [ExternalSources.wikimedia, ExternalSources.radioBrowser, ExternalSources.musicBrainz] {
            AppStorageKeys.store.set(true, forKey: source.storageKey)
        }
        let logoSearch = RadioLogoService.still(catalog), logoData = RadioLogoService.still(wikidata)
        let cover = try #require(Artwork.stillAllowed(archiveCover))
        let portrait = try #require(Artwork.stillAllowed(commons), "a portrait from Commons waits without the question")
        let onScreen = Artwork.stillAllowed(other)
        #expect(onScreen == nil, "a cover of a title on the screen hangs on a switch")
        #expect(logoSearch() && logoData() && cover() && portrait())

        AppStorageKeys.store.set(false, forKey: ExternalSources.radioBrowser.storageKey)
        AppStorageKeys.store.set(false, forKey: ExternalSources.musicBrainz.storageKey)
        #expect(!logoSearch(), "the catalog is asked with its switch off")
        #expect(logoData())
        #expect(!cover(), "the Cover Art Archive is asked with its switch off")
        #expect(portrait(), "a portrait hangs on a switch of others")
        AppStorageKeys.store.set(false, forKey: ExternalSources.wikimedia.storageKey)
        #expect(!portrait(), "Commons is asked with the switch of Wikimedia off")
    }

    // MARK: - Who stands behind the door

    @Test("the cover of a recommended show is asked for only while its directory is on")
    func theFoundCoverAsksItsDirectory() async throws {
        let server = try await LoopbackServer.start { _ in .answer(.status(404)) }
        defer { server.stop() }
        let shows = ["a", "b"].map { PodcastSearchResult(title: $0, author: nil, artworkURL: server.url("/\($0).jpg").absoluteString,
                                                         feedURL: "https://x.example/\($0).xml") }
        let kept = await PodcastRecommendationsStore.preferLoadableArtwork(shows, shown: 1, still: { false })
        #expect(server.requests.isEmpty, "the covers were asked with the directory switched off")
        #expect(kept.map(\.id) == shows.map(\.id), "a cover nobody asked for moved its show")
        _ = await PodcastRecommendationsStore.preferLoadableArtwork(shows, shown: 1, still: { true })
        #expect(server.requests.count == 2)
    }

    @Test("the runtime of a tile is asked only while the source of its title is on, before its stay and after it", .ownStores)
    func theRuntimeAsksItsSource() async {
        let suite = "still-runtime-\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let wire = RememberedNoneTests.Wire(["one": .files([(format: "VBR MP3", length: "600")])])
        let service = ArchiveRuntimeService(wire: wire.wire, suiteName: suite)
        let archive = ExternalSources.internetArchive, librivox = ExternalSources.librivox
        AppStorageKeys.store.set(true, forKey: librivox.storageKey)
        AppStorageKeys.store.set(false, forKey: archive.storageKey)
        await Reachability.$assumed.withValue(true) {
            #expect(await service.runtimeSeconds(identifier: "one", of: archive) == nil)
            #expect(wire.asks("one") == 0, "the archive was asked with its switch off")

            AppStorageKeys.store.set(true, forKey: archive.storageKey)
            let pace = TileDwell.Pace(wait: { _ in AppStorageKeys.store.set(false, forKey: archive.storageKey) })
            #expect(await TileDwell.standing(pace: pace) { await service.runtimeSeconds(identifier: "one", of: archive) } == nil)
            #expect(wire.asks("one") == 0, "the archive was asked after its switch went off during the stay")

            #expect(await service.runtimeSeconds(identifier: "one", of: librivox) == 600, "a title of LibriVox hangs on the archive")
            #expect(await service.runtimeSeconds(identifier: "one", of: archive) == 600, "the kept runtime is gone with the switch")
        }
        #expect(wire.asks("one") == 1)
    }

    @Test("a title of LibriVox's collection hangs on LibriVox, every other archive.org title on the archive", .ownCatalog,
          arguments: [(collection: "librivoxaudio", key: ExternalSources.librivox.key),
                      (collection: "audio_bookspoetry", key: ExternalSources.internetArchive.key),
                      (collection: "etree", key: ExternalSources.internetArchive.key)])
    func theTitleNamesItsSource(collection: String, key: String) throws {
        let doc = ArchivePopularDoc(identifier: "witness-\(UUID().uuidString)", title: ArchiveStringList(["T"]), creator: nil,
                                    downloads: 1, runtime: nil, licenseurl: nil, year: nil, subject: nil,
                                    collection: ArchiveStringList([collection]))
        let item = try #require(FreeCatalogProvider.shared.remember(popular: doc))
        #expect(CatalogFacts.live.archiveSource(item.id).key == key)
    }
}
#endif
