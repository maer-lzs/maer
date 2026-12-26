// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SwiftUI
import Synchronization
@testable import Maer

/// Each catalogue loader runs offline with stand-in clients: an answer
/// arrives as items, and a failure arrives with the reason of the error the
/// stand-in threw. The stand-ins are the shared seams, one per client.
nonisolated enum CatalogLoaderWitness {
    struct Asked: Error {}

    /// The error every failing stand-in throws, and the reason it must come
    /// back as.
    static let offline = URLError(.notConnectedToInternet)
    static var offlineReason: String { CatalogLoadOutcome.reason(offline) }
    /// What a page shows for it: the plain sentence, never the code. The
    /// unit test host counts as online (`Reachability`), and the page words
    /// a transport failure by the device's reach.
    static var offlineSentence: String { FreeCatalog.failureReason(offline, online: true) ?? "" }

    /// A song with a picture and a reading with an archive copy: browsing
    /// shows only titles with a cover (`CatalogCoverRule`).
    static func track() -> JamendoTrack {
        JamendoTrack(id: "witness-\(UUID().uuidString)", name: "T", artist_name: "A",
                     image: "https://usercontent.jamendo.com/?type=album&id=1&width=300",
                     audio: "https://example.org/a.mp3", shareurl: nil, duration: 60)
    }

    static func doc() -> ArchivePopularDoc {
        ArchivePopularDoc(identifier: "witness-\(UUID().uuidString)", title: ArchiveStringList(["T"]),
                          creator: nil, downloads: 1, runtime: nil, licenseurl: nil,
                          year: nil, subject: nil, collection: ArchiveStringList(["etree"]))
    }

    static func book() -> LibriVoxBook {
        let id = "witness-\(UUID().uuidString)"
        return LibriVoxBook(id: id, title: "T", language: "English", totaltimesecs: 60,
                            url_iarchive: "https://archive.org/details/\(id)", url_librivox: nil, url_rss: nil,
                            authors: nil, sections: [], genres: nil)
    }

    /// A book feed that carries a hi-res cover, and that cover.
    static let hires = "https://example.org/hires.jpg"
    static let feed = Data(#"<rss><channel><itunes:image href="\#(hires)"/></channel></rss>"#.utf8)

    static func meta() throws -> ArchiveOrgClient.MetadataResponse.Meta {
        try JSONDecoder().decode(ArchiveOrgClient.MetadataResponse.Meta.self,
                                 from: Data(#"{"title":"T","description":"D"}"#.utf8))
    }

    /// Every question answers. Gutenberg answers empty: its book shape is
    /// only built by its decoder, and an empty answer is still no failure.
    static func answering(meta: ArchiveOrgClient.MetadataResponse.Meta? = nil,
                          liveness: DeadCatalogItems.Liveness = .alive) -> CatalogClients {
        CatalogClients(
            archive: ArchiveSeam(
                popularLibriVoxByLanguage: { _, _, _, _, _ in [doc(), doc()] },
                audiobooksOutsideLibriVox: { _, _, _, unfiltered in ([doc(), doc()], unfiltered) },
                popularOldTimeRadio: { _, _ in [doc(), doc()] },
                popularMusic: { _, _, _ in [doc(), doc()] },
                popularArchiveMusic: { _, _, _ in [doc(), doc()] },
                metadataOnly: { _ in meta },
                liveness: { _ in liveness }),
            jamendo: JamendoSeam(popularTracks: { _, _, _, _ in [track(), track()] }, clientId: { "witness" }),
            gutenberg: GutenbergSeam(audiobooks: { _, _ in [] }),
            librivox: LibriVoxSeam(newBooks: { _, _ in [book(), book()] }, rssFeed: { _ in feed }))
    }

    /// Every question throws `offline`.
    static func failing(liveness: DeadCatalogItems.Liveness = .unknown) -> CatalogClients {
        CatalogClients(
            archive: ArchiveSeam(
                popularLibriVoxByLanguage: { _, _, _, _, _ in throw offline },
                audiobooksOutsideLibriVox: { _, _, _, _ in throw offline },
                popularOldTimeRadio: { _, _ in throw offline },
                popularMusic: { _, _, _ in throw offline },
                popularArchiveMusic: { _, _, _ in throw offline },
                metadataOnly: { _ in throw offline },
                liveness: { _ in liveness }),
            jamendo: JamendoSeam(popularTracks: { _, _, _, _ in throw offline }, clientId: { "witness" }),
            gutenberg: GutenbergSeam(audiobooks: { _, _ in throw offline }),
            librivox: LibriVoxSeam(newBooks: { _, _ in throw offline }, rssFeed: { _ in throw offline }))
    }

    /// Every source on, no language filter.
    static let allOn = CatalogGates(librivox: true, archiveBooks: true, gutenberg: true, jamendo: true,
                                    freeAudiobooksArea: true, freeClassical: true, netlabels: true,
                                    languages: [])

    static func items(_ outcome: CatalogLoadOutcome) -> [Maer.LibraryItem]? {
        if case .loaded(let items, _) = outcome { return items }
        return nil
    }
}

@MainActor
@Suite(.ownCatalog)
struct JamendoLoaderWitnessTests {
    typealias W = CatalogLoaderWitness

    @Test("Jamendo: an answer comes as entries, a failure with the thrown reason")
    func answerAndFailure() async {
        let trove = await JamendoLoader.trove(limit: 2, using: W.answering())
        #expect(W.items(trove)?.count == 2)
        #expect(trove == .loaded(items: W.items(trove) ?? [], fetched: 2))

        #expect(await JamendoLoader.trove(limit: 2, using: W.failing()) == .failed(reason: W.offlineReason))
        #expect(W.offlineReason.contains("-1009"), "der Grund ist der des geworfenen Fehlers")
        #expect(await JamendoLoader.shelfPage(shelfKey: "electronic", limit: 12, offset: 0, filter: .none,
                                              using: W.failing()) == .failed(reason: W.offlineReason))

        var cancelled = W.answering()
        cancelled.jamendo.popularTracks = { _, _, _, _ in throw CancellationError() }
        #expect(await JamendoLoader.trove(limit: 2, using: cancelled) == .cancelled)
    }

    @Test("Jamendo: an answer without titles asks a second time after the pause, never a third")
    func anEmptyAnswerIsAskedOnce() async {
        let asked = Mutex(0)
        var emptyThenFilled = W.answering()
        emptyThenFilled.jamendo.popularTracks = { _, _, _, _ in
            asked.withLock { $0 += 1; return $0 } == 1 ? [] : [W.track(), W.track()]
        }
        let filled = await JamendoLoader.trove(limit: 2, using: emptyThenFilled, pause: .zero)
        #expect(W.items(filled)?.count == 2, "the second answer did not fill the trove")
        #expect(asked.withLock { $0 } == 2)

        asked.withLock { $0 = 0 }
        var alwaysEmpty = W.answering()
        alwaysEmpty.jamendo.popularTracks = { _, _, _, _ in asked.withLock { $0 += 1 }; return [] }
        #expect(await JamendoLoader.trove(limit: 2, using: alwaysEmpty, pause: .zero) == .loaded(items: [], fetched: 0))
        #expect(asked.withLock { $0 } == 2, "an empty answer was asked more than once more")

        asked.withLock { $0 = 0 }
        var answering = W.answering()
        answering.jamendo.popularTracks = { _, _, _, _ in asked.withLock { $0 += 1 }; return [W.track()] }
        _ = await JamendoLoader.trove(limit: 1, using: answering, pause: .zero)
        #expect(asked.withLock { $0 } == 1, "a filled answer was asked again")
    }

    @Test("the Jamendo page reports an empty answer with a sentence and a button that asks again")
    func thePageSaysAnEmptyAnswer() async throws {
        let asked = Mutex(0)
        var clients = W.answering()
        clients.jamendo.popularTracks = { _, _, _, _ in asked.withLock { $0 += 1 }; return [W.track()] }
        // Without a load under way the page stands as after an empty answer.
        let page = FreeJamendoPage(playerCoordinator: CoordinatorRig.make(provider: MockProvider()), clients: clients)
        let said = ViewParts.parts(of: LoadFailedView.self, in: page.body)
        #expect(said.map(\.sentence) == [Text("Jamendo answered without tracks right now.")])
        try #require(said.first, "the page is silent on an empty answer").retry()
        await eventually("the button asks again") { asked.withLock { $0 } > 0 }
    }

    @Test("Jamendo shelves: a failing shelf comes as a failure, the others as rows")
    func shelvesKeepTheirFailures() async throws {
        let failingKey = try #require(CatalogGenreAxis.musicShelves.first?.key)
        let failingTags = CatalogGenreAxis.musicTags(forShelf: failingKey)
        var clients = W.answering()
        clients.jamendo.popularTracks = { _, tags, _, _ in
            if tags == failingTags { throw W.offline }
            return [W.track()]
        }
        let shelves = await JamendoLoader.shelves(using: clients)
        #expect(shelves.failures == [failingKey: W.offlineReason])
        #expect(shelves.rows[failingKey] == nil)
        #expect(shelves.rows.count == CatalogGenreAxis.musicShelves.count - 1)
    }

    @Test("Jamendo shelves: a cancelled page cancels every query and waits for none")
    func shelvesFollowTheCancelledPage() async {
        let asked = Mutex(0)
        // The query says when it began; the page is left after that.
        let (began, beginning) = AsyncStream.makeStream(of: Void.self)
        var queryBegan = began.makeAsyncIterator()
        var clients = W.answering()
        clients.jamendo.popularTracks = { _, _, _, _ in
            asked.withLock { $0 += 1 }
            beginning.yield(())
            try await Task.sleep(for: .seconds(30))
            return [W.track()]
        }
        let started = ContinuousClock.now
        let page = Task { await JamendoLoader.shelves(using: clients) }
        _ = await queryBegan.next()
        page.cancel()
        let shelves = await page.value
        #expect(ContinuousClock.now - started < .seconds(10), "a cancelled page waited for its asks")
        #expect(shelves.failures.isEmpty, "a cancelled ask is no failure")
        #expect(asked.withLock { $0 } == 1, "a cancelled page asked on")
    }

    /// Asked side by side, an answer came back with a broken key in the
    /// optimized build and the app aborted. Every question gives way to the
    /// others before it answers, so one running beside it would show here.
    @Test("Jamendo shelves ask one after another: each is in place before the next is asked")
    func eachShelfShowsOnArrival() async {
        let events = Mutex<[String]>([])
        var clients = W.answering()
        clients.jamendo.popularTracks = { _, tags, _, _ in
            events.withLock { $0.append("ask \(tags)") }
            for _ in 0..<5 { await Task.yield() }
            events.withLock { $0.append("answer \(tags)") }
            return [W.track()]
        }
        let shelves = await JamendoLoader.shelves(using: clients) { key, row in
            #expect(row.count == 1)
            events.withLock { $0.append("show \(key)") }
        }
        let inTurn = CatalogGenreAxis.musicShelves.flatMap { shelf -> [String] in
            let tags = CatalogGenreAxis.musicTags(forShelf: shelf.key)
            return ["ask \(tags)", "answer \(tags)", "show \(shelf.key)"]
        }
        #expect(events.withLock { $0 } == inTurn, "a shelf did not wait for the one before it")
        #expect(shelves.rows.count == CatalogGenreAxis.musicShelves.count)
    }

    /// The second shelf answers only when the case lets it, so a page that
    /// waits for all shelves shows none until then.
    @Test("the Jamendo page puts each shelf in place on its arrival")
    func thePageTakesEachShelfOnArrival() async throws {
        let keys = CatalogGenreAxis.musicShelves.prefix(2).map(\.key)
        let first = CatalogGenreAxis.musicTags(forShelf: keys[0])
        let (held, hold) = AsyncStream.makeStream(of: Void.self)
        let waiting = Mutex(false)
        var clients = W.answering()
        clients.jamendo.popularTracks = { _, tags, _, _ in
            // The trove asks without tags, the shelves each with their own.
            if !tags.isEmpty, tags != first {
                waiting.withLock { $0 = true }
                for await _ in held {}
                return []
            }
            return [JamendoTrack(id: "witness-\(UUID().uuidString)", name: "T", artist_name: "A",
                                 image: "http://127.0.0.1:9/cover.png", audio: nil, shareurl: nil, duration: 60)]
        }
        let shown = ViewWindow(NavigationStack {
            FreeJamendoPage(playerCoordinator: CoordinatorRig.make(provider: MockProvider()), clients: clients)
        }, size: CGSize(width: 390, height: 800))
        defer {
            hold.finish()
            shown.close()
        }
        await eventually("the page asks the second shelf") { waiting.withLock { $0 } }
        await eventually("the first shelf stands while the second is asked") { shown.scrolls.contains { $0.rows.count == 1 } }
    }

    @Test("Jamendo shelves ask in the task of their page, in none of their own")
    func shelvesAskInTurn() async {
        let foreign = Mutex(0)
        var clients = W.answering()
        clients.jamendo.popularTracks = { _, _, _, _ in
            // A task of its own hashes otherwise than the page's.
            let here = withUnsafeCurrentTask { $0?.hashValue }
            if here != PageTask.hash { foreign.withLock { $0 += 1 } }
            return [W.track()]
        }
        let asking = clients
        _ = await PageTask.$hash.withValue(withUnsafeCurrentTask { $0?.hashValue }) {
            await JamendoLoader.shelves(using: asking)
        }
        #expect(foreign.withLock { $0 } == 0, "the shelves ask in tasks of their own")
    }

    /// The task the page of a case runs in, handed down to its questions.
    nonisolated enum PageTask {
        @TaskLocal static var hash: Int?
    }
}

@MainActor
@Suite(.ownCatalog)
struct ArchiveMusicLoaderWitnessTests {
    typealias W = CatalogLoaderWitness

    @Test("Archive music: an answer comes as entries, a failure with the thrown reason")
    func answerAndFailure() async throws {
        let area = ArchiveMusicCatalog.classical
        #expect(W.items(await ArchiveMusicLoader.areaPage(area, rows: 2, page: 1, using: W.answering()))?.count == 2)
        let shelfKey = try #require(CatalogGenreAxis.musicShelves.map(\.key)
            .first { !CatalogGenreAxis.musicSubjects(forShelf: $0).isEmpty })
        #expect(W.items(await ArchiveMusicLoader.shelfPage(area, shelfKey: shelfKey, rows: 2, page: 1,
                                                           using: W.answering()))?.count == 2)
        #expect(await ArchiveMusicLoader.areaPage(area, rows: 1, page: 1, using: W.failing())
                == .failed(reason: W.offlineReason))
        #expect(await ArchiveMusicLoader.shelfPage(area, shelfKey: shelfKey, rows: 1, page: 1, using: W.failing())
                == .failed(reason: W.offlineReason))
    }
}

@MainActor
struct ArchiveMetadataLoaderWitnessTests {
    typealias W = CatalogLoaderWitness

    @Test("Archive metadata: an answer, a failure with the thrown reason, and no archive means nothing")
    func answerAndFailure() async throws {
        let id = FreeCatalog.archivePrefix + "witness-meta"
        guard case .found(let found) = await ArchiveMetadataLoader.quickMetadata(
            forItemId: id, using: W.answering(meta: try W.meta())) else {
            Issue.record("eine Antwort kam nicht als Metadaten an"); return
        }
        #expect(found.description?.joined == "D")

        guard case .failed(let reason) = await ArchiveMetadataLoader.quickMetadata(forItemId: id, using: W.failing()) else {
            Issue.record("ein Fehlschlag kam nicht als Fehlschlag an"); return
        }
        #expect(reason == W.offlineReason)

        // Asking would throw, and a thrown error would come back as a
        // failure; `.none` therefore means the archive was not asked at all.
        var mustNotAsk = W.answering()
        mustNotAsk.archive.metadataOnly = { _ in throw W.Asked() }
        guard case .none = await ArchiveMetadataLoader.quickMetadata(forItemId: "jam:1", using: mustNotAsk) else {
            Issue.record("fuer einen Nicht-Archiv-Eintrag wurde das Archiv gefragt"); return
        }
    }

    @Test("withdrawn is measured, and the note lands in the store that is passed", .ownStores)
    func withdrawnIsMeasuredAndNotedWhereHandedIn() async throws {
        let suite = "witness-dead-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let id = FreeCatalog.archivePrefix + "witness-\(UUID().uuidString)"

        #expect(await ArchiveMetadataLoader.isWithdrawn(itemId: id, using: W.answering(liveness: .dead),
                                                        defaults: defaults))
        #expect(!DeadCatalogItems.marked(defaults: defaults).isEmpty, "der Vermerk steht in der gereichten Ablage")
        #expect(DeadCatalogItems.marked(defaults: AppStorageKeys.store).isEmpty, "the note landed in the settings of the app")
        #expect(!(await ArchiveMetadataLoader.isWithdrawn(itemId: id, using: W.failing(liveness: .unknown),
                                                          defaults: defaults)),
                "unerreichbar sagt nichts ueber den Eintrag")
    }
}

@MainActor
@Suite(.ownCatalog)
struct FreeCatalogLoaderWitnessTests {
    typealias W = CatalogLoaderWitness

    @Test("Discover rows: answers fill the rows, failures appear as problems, without network")
    func answerAndFailure() async throws {
        let suite = "witness-day-\(UUID().uuidString)"
        let dayStore = try #require(UserDefaults(suiteName: suite))
        defer { dayStore.removePersistentDomain(forName: suite) }

        let rows = await FreeCatalogLoader.load(using: W.answering(), gates: W.allOn, dayStore: dayStore)
        #expect(!rows.discoverBooks.isEmpty && !rows.tabBooks.isEmpty)
        #expect(!rows.classical.isEmpty && !rows.netlabels.isEmpty)
        #expect(rows.freeMusic.count == 2)
        #expect(rows.problems.isEmpty, "eine Antwort ist kein Problem: \(rows.problems)")

        let failed = await FreeCatalogLoader.load(using: W.failing(), gates: W.allOn, dayStore: dayStore)
        #expect(failed.problems[.books] == W.offlineSentence, "die Seite sagt den Satz des geworfenen Fehlers")
        #expect(failed.problems[.classical] == W.offlineSentence)
        #expect(failed.problems[.netlabels] == W.offlineSentence)
        // The Jamendo row answered in the first pass and kept its day; the
        // second pass reads the day and asks nothing, as the live row does.
        #expect(failed.freeMusic.count == 2, "der Tag traegt die erste gute Antwort")
    }

    /// Invariant 3: the day's Jamendo answer lands in the handed-in store,
    /// and a run with stand-ins leaves the app's own store as it was.
    @Test("a run with dummies does not touch the day store of the app", .ownStores)
    func aStandInRunLeavesTheAppStoreAlone() async throws {
        let suite = "witness-day-\(UUID().uuidString)"
        let dayStore = try #require(UserDefaults(suiteName: suite))
        defer { dayStore.removePersistentDomain(forName: suite) }
        let appKey = "catalogShelfStock"
        let song = W.track()
        let id = try #require(song.id)
        var clients = W.answering()
        clients.jamendo.popularTracks = { _, _, _, _ in [song] }

        _ = await FreeCatalogLoader.load(using: clients, gates: W.allOn, dayStore: dayStore)

        let kept = try #require(dayStore.data(forKey: appKey), "the store handed in holds nothing")
        #expect(kept.range(of: Data(id.utf8)) != nil, "the good answer is missing in the store handed in")
        #expect(AppStorageKeys.store.data(forKey: appKey) == nil, "a run with stand-ins wrote the app's own store")

        var failing = W.failing()
        failing.jamendo.clientId = { nil }
        let keyless = await FreeCatalogLoader.load(using: failing, gates: W.allOn, dayStore: dayStore)
        #expect(keyless.freeMusicProblem != nil, "ohne Schluessel steht ein Satz, keine leere Reihe")
    }
}

@MainActor
@Suite(.ownCatalog)
struct CatalogSourceLoaderWitnessTests {
    typealias W = CatalogLoaderWitness

    @Test("Source rows: answers fill the rows, failures carry the thrown reason")
    func answerAndFailure() async {
        let rows = await CatalogSourceLoader.load(using: W.answering(), gates: W.allOn, keptStock: { _ in nil })
        #expect(!rows.librivoxNew.isEmpty && !rows.librivoxPopular.isEmpty)
        #expect(!rows.archiveBooks.isEmpty && !rows.oldTimeRadio.isEmpty)
        #expect(rows.failures.isEmpty, "eine Antwort ist kein Fehlschlag: \(rows.failures)")

        let failed = await CatalogSourceLoader.load(using: W.failing(), gates: W.allOn, keptStock: { _ in nil })
        for source in [CatalogSource.librivox, .archiveBooks, .gutenberg, .oldTimeRadio] {
            #expect(failed.failures[source] == W.offlineSentence, "\(source.rawValue) traegt den Satz des geworfenen Fehlers")
        }
    }
}

@MainActor
@Suite(.ownCatalog)
struct CatalogPopularSourceWitnessTests {
    typealias W = CatalogLoaderWitness

    @Test("Popular page: an answer comes as a page, a failure with the thrown reason")
    func answerAndFailure() async {
        guard case .loaded(let items, _, _) = await CatalogPopularSource.page(
            source: .oldTimeRadio, page: 1, rows: 2, unfiltered: false, using: W.answering(), languages: []) else {
            Issue.record("eine Antwort kam nicht als Seite an"); return
        }
        // Both stand-in records pass the curation (no LibriVox duplicate,
        // no exclusion), so both must arrive; zero would prove nothing.
        #expect(items.count == 2, "die kuratierte Antwort kommt nicht als Eintraege an")
        guard case .failed(let reason) = await CatalogPopularSource.page(
            source: .librivox, page: 1, rows: 2, unfiltered: false, using: W.failing(), languages: []) else {
            Issue.record("ein Fehlschlag kam nicht als Fehlschlag an"); return
        }
        #expect(reason == W.offlineSentence)
    }
}

@MainActor
struct LibriVoxCoverLoaderWitnessTests {
    typealias W = CatalogLoaderWitness

    /// How often the stand-in feed was asked. Unchecked because one lock
    /// guards the count.
    nonisolated final class Asks: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func add() { lock.withLock { value += 1 } }
        var count: Int { lock.withLock { value } }
    }

    /// A LibriVox book with a feed, under a fresh id, so the session cache
    /// of another test answers nothing here.
    static func withFeed() -> (id: String, book: LibriVoxBook) {
        let book = LibriVoxBook(id: "witness-\(UUID().uuidString)", title: "T", language: "English",
                                totaltimesecs: 60, url_iarchive: nil, url_librivox: nil,
                                url_rss: "https://example.org/feed", authors: nil, sections: [], genres: nil)
        return (FreeCatalog.librivoxPrefix + book.id, book)
    }

    static func counting(_ asks: Asks, feed: Data?) -> CatalogClients {
        var clients = W.answering()
        clients.librivox.rssFeed = { _ in
            asks.add()
            guard let feed else { throw W.offline }
            return feed
        }
        return clients
    }

    @Test("Hi-res cover: the feed answers with the image, once per session, an empty one too")
    func theFeedAnswersTheCoverOncePerSession() async {
        let asks = Asks()
        let (id, book) = Self.withFeed()
        let found = await LibriVoxCoverLoader.hiresCover(forItemId: id, using: Self.counting(asks, feed: W.feed),
                                                         book: { _ in book })
        #expect(found == URL(string: W.hires), "das Bild aus dem Feed kommt an")
        let again = await LibriVoxCoverLoader.hiresCover(forItemId: id, using: Self.counting(asks, feed: W.feed),
                                                         book: { _ in book })
        #expect(again == found && asks.count == 1, "die zweite Frage antwortet aus der Sitzung")

        // A feed that answers without an image is asked once.
        let (plainId, plainBook) = Self.withFeed()
        let plain = Data("<rss><channel><title>T</title></channel></rss>".utf8)
        let none = await LibriVoxCoverLoader.hiresCover(forItemId: plainId, using: Self.counting(asks, feed: plain),
                                                        book: { _ in plainBook })
        _ = await LibriVoxCoverLoader.hiresCover(forItemId: plainId, using: Self.counting(asks, feed: plain),
                                                 book: { _ in plainBook })
        #expect(none == nil && asks.count == 2, "ein Feed ohne Bild wird einmal gefragt und bleibt still")

        // A feed that could not be reached is asked again: offline or a
        // cancelled load is no answer about the image.
        let (offlineId, offlineBook) = Self.withFeed()
        _ = await LibriVoxCoverLoader.hiresCover(forItemId: offlineId, using: Self.counting(asks, feed: nil),
                                                 book: { _ in offlineBook })
        let later = await LibriVoxCoverLoader.hiresCover(forItemId: offlineId, using: Self.counting(asks, feed: W.feed),
                                                         book: { _ in offlineBook })
        #expect(later == URL(string: W.hires) && asks.count == 4, "ein unerreichbarer Feed blieb fuer die Sitzung ohne Bild")
    }

    @Test("Hi-res cover: the feed is read by the podcast rule, the channel's image only")
    func theFeedIsReadByThePodcastRule() async {
        let asks = Asks()
        func cover(_ feed: String) async -> URL? {
            let (id, book) = Self.withFeed()
            return await LibriVoxCoverLoader.hiresCover(forItemId: id, using: Self.counting(asks, feed: Data(feed.utf8)),
                                                        book: { _ in book })
        }
        #expect(await cover("<rss><channel><itunes:image href='https://a.example/c.jpg'/></channel></rss>")
                == URL(string: "https://a.example/c.jpg"), "single quotes")
        #expect(await cover(#"<rss><channel><itunes:image href="https://a.example/c.jpg?x=1&amp;y=2"/></channel></rss>"#)
                == URL(string: "https://a.example/c.jpg?x=1&y=2"), "an escaped ampersand")
        #expect(await cover(#"<rss><channel><title>T</title><item><itunes:image href="https://a.example/e.jpg"/></item></channel></rss>"#)
                == nil, "an episode's image is not the book's")
    }

    @Test("Hi-res cover: without a LibriVox book with a feed nothing is asked")
    func withoutAFeedNothingIsAsked() async {
        let asks = Asks()
        let (id, book) = Self.withFeed()
        let clients = Self.counting(asks, feed: W.feed)
        #expect(await LibriVoxCoverLoader.hiresCover(forItemId: FreeCatalog.archivePrefix + book.id,
                                                     using: clients, book: { _ in book }) == nil)
        #expect(await LibriVoxCoverLoader.hiresCover(forItemId: id, using: clients, book: { _ in nil }) == nil)
        #expect(asks.count == 0, "weder ein fremder Katalog noch ein unbekanntes Buch fragt das Netz")
    }

    @Test("Upload cover: the hi-res image, otherwise the thumbnail")
    func theUploadTakesTheHiresElseTheThumb() async {
        let thumb = URL(string: "https://example.org/thumb.jpg")
        let (id, book) = Self.withFeed()
        #expect(await LibriVoxCoverLoader.uploadCover(forItemId: id, using: W.answering(),
                                                      book: { _ in book }, thumb: { _ in thumb })
                == URL(string: W.hires))
        let (failedId, failedBook) = Self.withFeed()
        #expect(await LibriVoxCoverLoader.uploadCover(forItemId: failedId, using: W.failing(),
                                                      book: { _ in failedBook }, thumb: { _ in thumb })
                == thumb, "ein Fehlschlag faellt auf das Vorschaubild, der Upload scheitert nicht daran")
    }
}
#endif
