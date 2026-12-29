// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization
import Testing
@testable import Maer

/// What the catalogues make of an answer: nothing skipped, no failure taken
/// for an answer, no guess where the source says nothing.
@Suite(.ownCatalog)
struct CatalogAnswersTests {
    nonisolated private static func doc(_ id: String) -> ArchivePopularDoc {
        ArchivePopularDoc(identifier: id, title: ArchiveStringList(["Title \(id)"]), creator: nil, downloads: 1, runtime: nil,
                          licenseurl: nil, year: nil, subject: nil, collection: ArchiveStringList(["librivoxaudio"]))
    }

    /// archive.org with 45 German and 50 French readings.
    nonisolated private static let archive: ArchiveOrgClient.PopularAsk = { query, rows, page in
        func clause(_ code: String) -> String { FreeCatalog.archiveLanguageClause(codes: [code]) ?? "-" }
        let stock: [String] = if query.contains(clause("de")) {
            (0..<45).map { "de-\($0)" }
        } else if query.contains(clause("fr")) {
            (0..<50).map { "fr-\($0)" }
        } else if query.contains("language") {
            ["both"]
        } else {
            (0..<500).map { "any-\($0)" }
        }
        return stock.dropFirst((page.stated - 1) * rows).prefix(rows).map { doc($0) }
    }

    @Test("the whole popular list of two languages leaves out no title and ends with them")
    @MainActor func noRankIsSkipped() async {
        var clients = CatalogLoaderWitness.answering()
        clients.archive.popularLibriVoxByLanguage = {
            try await ArchiveOrgClient.popularLibriVoxByLanguage(rowsPerLanguage: $0, languageCodes: $1, limit: $2, page: $3, whole: $4, fetch: Self.archive)
        }
        var paging = CatalogPaging()
        while !paging.reachedEnd, paging.page < 10 {
            paging.apply(await CatalogPopularSource.page(source: .librivox, page: paging.page, rows: 30, unfiltered: false,
                                                         using: clients, languages: ["de", "fr"]))
        }
        let ids = Set(paging.items.map { String($0.id.dropFirst(FreeCatalog.archivePrefix.count)) })
        let all = (0..<45).map { "de-\($0)" } + (0..<50).map { "fr-\($0)" }
        let missing = all.filter { !ids.contains($0) }
        #expect(missing.isEmpty, "never shown: \(missing)")
        #expect(!ids.contains { $0.hasPrefix("any") }, "the list goes on with titles of other languages")
        #expect(paging.reachedEnd)
    }

    @Test("a page of the whole list on which one language failed is a failure and is asked again, never a page without it")
    @MainActor func aFailedLanguageLosesNoRank() async {
        let fails = Mutex(true)
        let french = FreeCatalog.archiveLanguageClause(codes: ["fr"]) ?? "-"
        var clients = CatalogLoaderWitness.answering()
        clients.archive.popularLibriVoxByLanguage = {
            try await ArchiveOrgClient.popularLibriVoxByLanguage(rowsPerLanguage: $0, languageCodes: $1, limit: $2, page: $3, whole: $4, fetch: { query, rows, page in
                if query.contains(french), page.stated == 2, fails.withLock({ let now = $0; $0 = false; return now }) { throw URLError(.timedOut) }
                return try await Self.archive(query, rows, page)
            })
        }
        var paging = CatalogPaging()
        for _ in 0..<10 where !paging.reachedEnd {
            paging.apply(await CatalogPopularSource.page(source: .librivox, page: paging.page, rows: 30, unfiltered: false,
                                                         using: clients, languages: ["de", "fr"]))
        }
        #expect(!fails.withLock { $0 }, "the precondition: a language failed once")
        let ids = Set(paging.items.map { String($0.id.dropFirst(FreeCatalog.archivePrefix.count)) })
        let missing = (0..<50).map { "fr-\($0)" }.filter { !ids.contains($0) }
        #expect(missing.isEmpty, "never shown: \(missing)")
    }

    @Test("a language that failed beside others that answered is named in the log")
    func aFailedLanguageIsNamed() async throws {
        let since = Date()
        let docs = try await ArchiveOrgClient.popularLibriVoxByLanguage(
            rowsPerLanguage: 3, languageCodes: ["de", "fr"], limit: 6, fetch: { query, rows, page in
                if query.contains(FreeCatalog.archiveLanguageClause(codes: ["fr"]) ?? "-") { throw URLError(.timedOut) }
                return try await Self.archive(query, rows, page)
            })
        #expect(docs.count == 3, "the precondition: the other language carries the row")
        let lines = try AppLogLines.library(since: since, prefix: "FREECAT librivox language=fr FAILED")
        #expect(!lines.isEmpty, "the failure of a language leaves no trace")
    }

    /// A shelf of Gutenberg cut along more than two subjects.
    nonisolated private static func shelf() throws -> (key: String, terms: [String]) {
        let wide = CatalogGenreAxis.librivoxShelves.map(\.key).first { CatalogGenreAxis.subjects(forShelf: $0).count > 2 }
        let key = try #require(wide)
        return (key, CatalogGenreAxis.subjects(forShelf: key))
    }

    nonisolated private static func book(_ number: Int) -> GutenbergClient.Book {
        GutenbergClient.Book(id: number, title: "Work \(number)", authors: nil, languages: ["en"], formats: [:], subjects: nil)
    }

    @Test("a Gutenberg shelf with a topic that failed is not the answer of the day", arguments: [true, false])
    func aPartialShelfIsNotKept(anotherCame: Bool) async throws {
        let shelf = try Self.shelf()
        let own = OwnDefaults()
        defer { own.remove() }
        let failing = shelf.terms[0]
        let ask: CatalogShelfSource.TopicAsk = { topic, _ in
            if topic == failing { throw URLError(.timedOut) }
            return (anotherCame ? [Self.book(1)] : [], nil)
        }
        func preview(_ ask: @escaping CatalogShelfSource.TopicAsk) async throws -> CatalogShelfSource.Answer {
            try await CatalogShelfSource.preview(source: .gutenberg, shelf: shelf.key, languages: [], rows: 12,
                                                 dayStore: own.defaults, askTopic: ask).answer
        }
        if anotherCame {
            guard case .gutenberg(let books, _) = try await preview(ask) else { Issue.record("no books"); return }
            #expect(books.map(\.id) == [1], "one answering topic carries the shelf")
        } else {
            await #expect(throws: URLError.self, "a failure is shown as an empty shelf") { _ = try await preview(ask) }
        }
        #expect(CatalogShelfSource.storedDay(source: .gutenberg, defaults: own.defaults).isEmpty, "half an answer stands for the day")
        _ = try await preview { _, _ in ([Self.book(1)], nil) }
        #expect(CatalogShelfSource.storedDay(source: .gutenberg, defaults: own.defaults).count == 1, "the precondition: a whole answer is kept")
    }

    @Test("a page of a Gutenberg shelf with a topic that failed beside others says so and hands over the books that came; a cancelled one is no page", arguments: [URLError.Code.timedOut, .cancelled])
    func aPartialPageSaysSo(_ code: URLError.Code) async throws {
        let shelf = try Self.shelf()
        let failing = shelf.terms[0]
        func page(_ ask: @escaping CatalogShelfSource.TopicAsk) async throws -> [Int] {
            let answer = try await CatalogShelfSource.page(source: .gutenberg, shelf: shelf.key, languages: [], rows: 30, askTopic: ask)
            guard case .gutenberg(let books, _) = answer else { return [] }
            return books.map(\.id)
        }
        #expect(try await page { _, _ in ([Self.book(1)], nil) } == [1], "the precondition: a whole page is an answer")
        let error = await #expect(throws: (any Error).self, "a page without one of its topics reads as whole") {
            _ = try await page { topic, _ in
                if topic == failing { throw URLError(code) }
                return ([Self.book(1)], nil)
            }
        }
        let partial = error as? CatalogShelfSource.PartialPage
        #expect(partial?.books.map(\.id) == (code == .cancelled ? nil : [1]))
        #expect(error?.isCancellation == (code == .cancelled))
    }

    /// Counts the questions per topic; one topic fails until it is let.
    nonisolated private final class Topics: Sendable {
        private let state = Mutex((asked: [String](), fails: true))
        private let failing: String
        init(failing: String) { self.failing = failing }
        var asked: [String] { state.withLock { $0.asked } }
        func answer() { state.withLock { $0.fails = false } }
        var ask: CatalogShelfSource.TopicAsk {
            { [self] topic, _ in
                let fails = state.withLock { $0.asked.append(topic); return $0.fails }
                if fails, topic == failing { throw URLError(.timedOut) }
                return ([CatalogAnswersTests.book(topic == failing ? 1 : 2)], nil)
            }
        }
    }

    @Test("a shelf with a topic that failed waits before it asks again, and then asks that topic alone; Retry waits for nothing", arguments: [false, true])
    func onlyTheFailedTopicIsAskedAgain(retry: Bool) async throws {
        let shelf = try Self.shelf()
        let own = OwnDefaults()
        defer { own.remove() }
        let clock = HandClock()
        let failed = CatalogShelfSource.FailedShelves(now: clock.date)
        let topics = Topics(failing: shelf.terms[0])
        func visit(asksAgain: Bool = false) async throws -> [Int] {
            let answer = try await CatalogShelfSource.preview(source: .gutenberg, shelf: shelf.key, languages: [], rows: 12, dayStore: own.defaults,
                                                              failed: failed, asksAgain: asksAgain, askTopic: topics.ask).answer
            guard case .gutenberg(let books, _) = answer else { return [] }
            return books.map(\.id).sorted()
        }
        #expect(try await visit() == [2])
        #expect(topics.asked.count == 3, "the precondition: three topics were asked")
        #expect(try await visit() == [2], "the shelf goes while it waits")
        #expect(topics.asked.count == 3, "every return to the page asks the service again")
        topics.answer()
        if !retry { clock.advance(CatalogShelfSource.FailedShelves.gap) }
        #expect(try await visit(asksAgain: retry) == [1, 2])
        #expect(Array(topics.asked.dropFirst(3)) == [shelf.terms[0]], "topics that answered are asked again")
        #expect(CatalogShelfSource.storedDay(source: .gutenberg, defaults: own.defaults).count == 1, "the whole answer is not kept for the day")
    }

    @Test("a shelf that failed whole says its failure until the gap is over; a device without a network waits for nothing",
          arguments: [URLError.Code.timedOut, .notConnectedToInternet])
    func aFailedShelfWaits(code: URLError.Code) async throws {
        let own = OwnDefaults()
        defer { own.remove() }
        let clock = HandClock()
        let failed = CatalogShelfSource.FailedShelves(now: clock.date)
        var asked = 0
        func visit() async {
            await #expect(throws: URLError.self) {
                _ = try await CatalogShelfSource.preview(source: .librivox, shelf: "crime", languages: [], rows: 12, dayStore: own.defaults, failed: failed,
                                                         ask: { _, _, _ in asked += 1; throw URLError(code) })
            }
        }
        await visit()
        await visit()
        #expect(asked == (code == .timedOut ? 1 : 2))
        clock.advance(CatalogShelfSource.FailedShelves.gap)
        await visit()
        #expect(asked == (code == .timedOut ? 2 : 3))
    }

    @Test("the number of a Gutenberg shelf counts what the shelf shows, without the music works")
    func theNumberLeavesOutMusic() async throws {
        let shelf = try Self.shelf()
        func work(_ id: String, music: Bool) -> CatalogStockEntry {
            CatalogStockEntry(id: id, title: id, creator: nil, subjects: [shelf.terms[0]], downloads: nil, licenseurl: nil, year: nil, music: music)
        }
        let stock = CatalogStock(surface: "gutenberg", takenAt: 1, watermark: nil, entries: [work("gut:1", music: false), work("gut:2", music: true)])
        let answer = try await CatalogShelfSource.page(source: .gutenberg, shelf: shelf.key, languages: [], rows: 12, keptStock: stock,
                                                       keptIndex: CatalogStockIndex(stock: stock), askTopic: { _, _ in ([Self.book(1)], nil) })
        guard case .gutenberg(_, let total) = answer else { Issue.record("no books"); return }
        #expect(total == 1)
    }

    @Test("a decade is named in the language of the app")
    func aDecadeIsNamed() {
        #expect(CatalogGenreAxis.decadeShelves.map(\.title)
                == [String(localized: "1930s"), String(localized: "1940s"), String(localized: "1950s"), String(localized: "1960s")])
    }

    /// Tracks of these lengths, nil where the source names none.
    nonisolated private static func tracks(_ lengths: [Double?]) -> [ABSAudioTrack] {
        var start = 0.0
        return lengths.enumerated().map { index, length in
            defer { start += length ?? 0 }
            return ABSAudioTrack(index: index, startOffset: start, duration: length, contentUrl: "\(index).mp3", metadata: nil)
        }
    }

    nonisolated struct Place: Sendable {
        let lengths: [Double?]
        let position: Double
        let track: Int?
    }

    @Test("a position beside tracks without a length names no track instead of the last one", arguments: [
        Place(lengths: [nil, nil, nil], position: 42, track: nil), Place(lengths: [100, nil, 50], position: 42, track: 0),
        Place(lengths: [100, nil, 50], position: 120, track: nil), Place(lengths: [100, 50], position: 120, track: 1),
        Place(lengths: [100, 50], position: 999, track: 1), Place(lengths: [nil], position: 42, track: 0),
    ])
    func aTrackIsNotGuessed(place: Place) {
        #expect(FreeCatalog.trackIndex(at: place.position, tracks: Self.tracks(place.lengths)) == place.track)
    }

    nonisolated struct Sender: Sendable {
        let name: String
        let country: OERRCuration.Country?
    }

    @Test("a broadcaster is told from another whose name begins alike, and from a doctor", arguments: [
        Sender(name: "SR Drama", country: .sweden), Sender(name: "SR", country: .germany), Sender(name: "Sveriges Radio", country: .sweden),
        Sender(name: "DR", country: .denmark), Sender(name: "DR LYD", country: .denmark), Sender(name: "Danmarks Radio", country: .denmark),
        Sender(name: "Dr. Karl", country: nil), Sender(name: "Dr Karl", country: nil),
    ])
    func theBroadcasterIsTheRightOne(sender: Sender) {
        #expect(OERRCuration.matches(artistName: sender.name)?.country == sender.country)
    }

    @Test("a refusal of Commons inside a good status is a failure, never the end of the catalog")
    func aRefusalIsNoPage() {
        let refusal = Data(#"{"error": {"code": "ratelimited", "info": "You have exceeded your rate limit."}, "servedby": "x"}"#.utf8)
        #expect(throws: (any Error).self) { _ = try MusopenCatalog.page(from: refusal) }
    }

    @Test("a reading of the catalog that failed ahead is made again at the end of the movement, and by the next movement")
    @MainActor func aFailedReadingIsMadeAgain() async {
        let prefetch = MusopenPrefetch()
        var reads = 0
        prefetch.begin(title: MusopenPrefetchTests.movement, readToEnd: false) { reads += 1; return false }
        await eventually("the reading ran") { reads == 1 }
        #expect(await prefetch.result { reads += 1; return true }, "the work ends over an old failure")
        #expect(reads == 2)
        prefetch.begin(title: MusopenPrefetchTests.movement, readToEnd: false) { reads += 1; return false }
        await eventually("the failed reading lets go") { reads == 3 && !prefetch.isReading }
    }
}
#endif
