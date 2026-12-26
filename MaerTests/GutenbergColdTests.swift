// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization
import Testing
@testable import Maer

/// gutendex computes a cold question for longer than a surface waits. What
/// it did not answer is no answer: nothing of it is kept for the day.
struct GutenbergColdShelfTests {
    private static let shelf = "crime"
    private static let topics = Array(CatalogGenreAxis.subjects(forShelf: shelf).prefix(3))

    private static func hit(_ ids: Int...) throws -> (books: [GutenbergClient.Book], total: Int?) {
        let results = ids.map { #"{"id":\#($0),"title":"T"}"# }.joined(separator: ",")
        return try GutenbergClient.decodeWithCount(Data(#"{"count":\#(ids.count),"results":[\#(results)]}"#.utf8))
    }

    /// One visit of the shelf, over the day these settings hold.
    private static func visit(_ own: OwnDefaults, _ ask: @escaping CatalogShelfSource.TopicAsk) async throws
        -> (ids: [Int], way: CatalogShelfSource.Way) {
        let (answer, way) = try await CatalogShelfSource.preview(
            source: .gutenberg, shelf: shelf, languages: [], rows: 12,
            storedDay: CatalogShelfSource.storedDay(source: .gutenberg, defaults: own.defaults),
            dayStore: own.defaults, askTopic: ask)
        guard case .gutenberg(let books, _) = answer else { return ([], way) }
        return (books.map(\.id), way)
    }

    private static func keptShelves(_ own: OwnDefaults) -> Set<String> {
        Set(CatalogShelfSource.storedDay(source: .gutenberg, defaults: own.defaults).keys)
    }

    @Test("a shelf whose one answering topic is empty while the others did not answer failed: it is not empty for the day")
    func anEmptyTopicBesideAFailureIsNoAnswer() async throws {
        let own = OwnDefaults()
        defer { own.remove() }
        let first = try #require(Self.topics.first)
        try #require(Self.topics.count > 1)
        await #expect(throws: GutenbergUnavailable.self) {
            _ = try await Self.visit(own) { topic, _ in
                guard topic == first else { throw GutenbergUnavailable() }
                return ([], 0)
            }
        }
        #expect(Self.keptShelves(own).isEmpty, "a failure was kept as an empty shelf")
    }

    @Test("a shelf some topics did not answer shows what came, and the next visit asks again")
    func aPartOfAShelfIsShownAndNotKept() async throws {
        let own = OwnDefaults()
        defer { own.remove() }
        let first = try #require(Self.topics.first)
        let part = try Self.hit(829)
        let shown = try await Self.visit(own) { topic, _ in
            guard topic == first else { throw GutenbergUnavailable() }
            return part
        }
        #expect(shown.ids == [829], "what came is not shown")
        #expect(Self.keptShelves(own).isEmpty, "a part of the shelf was kept for the day")
        let whole = try Self.hit(829, 830)
        let next = try await Self.visit(own) { _, _ in whole }
        #expect(next.way == .network && Set(next.ids) == [829, 830], "the next visit did not ask again")
    }

    @Test("a shelf every topic answered is kept for the day, with works and without", arguments: [true, false])
    func aWholeAnswerIsKept(works: Bool) async throws {
        let own = OwnDefaults()
        defer { own.remove() }
        let answer = works ? try Self.hit(829) : try Self.hit()
        let first = try await Self.visit(own) { _, _ in answer }
        #expect(first.way == .network && first.ids == (works ? [829] : []))
        #expect(Self.keptShelves(own) == [Self.shelf])
        let second = try await Self.visit(own) { _, _ in throw GutenbergUnavailable() }
        #expect(second.way == .day && second.ids == first.ids, "a kept shelf asked again")
    }
}

/// The later question: once, to Gutenberg alone, with nobody waiting.
@MainActor
struct GutenbergLaterAskTests {
    /// What went out, and what holds while it does.
    private final class Seen {
        var passes = 0
        var later = 0
        var online = true
        var allowed = true
        /// How often the store asked for the network and for the switch.
        var onlineReads = 0
        var allowedReads = 0
        /// What a pass answers.
        var first: CatalogSourceLoader.SourceRows

        init(_ first: CatalogSourceLoader.SourceRows) { self.first = first }
    }

    private static func rows(gutenberg: [String] = [], oldTimeRadio: [String] = [],
                             failed: [CatalogSource] = []) -> CatalogSourceLoader.SourceRows {
        var rows = CatalogSourceLoader.SourceRows()
        rows.gutenberg = gutenberg.map { LibraryItem(id: $0, media: nil, addedAt: nil) }
        rows.oldTimeRadio = oldTimeRadio.map { LibraryItem(id: $0, media: nil, addedAt: nil) }
        for source in failed { rows.failures[source] = "not answering" }
        return rows
    }

    /// A store whose pass answers `seen.first` and whose later question
    /// answers `late`, once `answer` lets it.
    private static func store(_ seen: Seen, _ timer: HandTimer, late: CatalogSourceLoader.SourceRows,
                              answer: HandTimer? = nil, rows: CatalogRowStore? = nil) -> FreeCatalogStore {
        FreeCatalogStore(rowStore: { rows },
                         online: {
                             seen.onlineReads += 1
                             return seen.online
                         },
                         loadSources: { publish in
                             seen.passes += 1
                             let first = seen.first
                             publish?({
                                 $0.oldTimeRadio = first.oldTimeRadio
                                 $0.gutenberg = first.gutenberg
                             })
                             return first
                         },
                         loadLater: { _ in
                             seen.later += 1
                             await answer?.pause(1)
                             return late
                         },
                         laterPause: { await timer.pause(1) },
                         gutenbergAllowed: {
                             seen.allowedReads += 1
                             return seen.allowed
                         },
                         runIndex: { _ in })
    }

    /// Brings the later question on its way; it then waits for `answer`.
    private static func ask(_ store: FreeCatalogStore, _ timer: HandTimer, _ answer: HandTimer) async -> Bool {
        await store.ensureSourcesLoaded()
        guard await eventually("the later question is planned", { timer.seconds.count == 1 }) else { return false }
        timer.end()
        return await eventually("the later question is on its way") { answer.seconds.count == 1 }
    }

    @Test("a row Gutenberg did not answer says so at once, is asked once more later, and comes without a hand", .ownStores)
    func theRowComesLater() async throws {
        let seen = Seen(Self.rows(oldTimeRadio: ["lva:o"], failed: [.gutenberg])), timer = HandTimer()
        let (database, _) = try await CatalogDatabaseTests.memoryStore()
        let store = Self.store(seen, timer, late: Self.rows(gutenberg: ["gut:1"], oldTimeRadio: ["lva:other"]), rows: database)
        await store.ensureSourcesLoaded()
        #expect(store.sourcesFailures[.gutenberg] != nil && !store.sourcesLoading, "the pass waited for Gutenberg")
        guard await eventually("the later question is planned", { timer.seconds.count == 1 }) else { return }
        #expect(seen.later == 0, "the question went out without its pause")
        timer.end()
        guard await eventually("the row came", { store.storedSourceRows.gutenberg.map(\.id) == ["gut:1"] }) else { return }
        await eventually("the failure went") {
            store.sourcesFailures[.gutenberg] == nil && store.storedSourceRows.failures[.gutenberg] == nil
        }
        #expect(store.storedSourceRows.oldTimeRadio.map(\.id) == ["lva:o"], "the later question touched another row")
        await eventually("the row is kept") { (try? await database.rows()[.gutenberg]?.map(\.id)) == ["gut:1"] }
        #expect(seen.later == 1)
    }

    @Test("a later question that fails too leaves the failure with its way back, and no third one goes out", .ownStores)
    func onlyOnce() async {
        let seen = Seen(Self.rows(failed: [.gutenberg])), timer = HandTimer()
        let store = Self.store(seen, timer, late: Self.rows(failed: [.gutenberg]))
        await store.ensureSourcesLoaded()
        guard await eventually("the later question is planned", { timer.seconds.count == 1 }) else { return }
        timer.end()
        guard await eventually("the later question went out", { seen.later == 1 }) else { return }
        // What it started would stand before this task runs.
        await Task { @MainActor in }.value
        #expect(timer.seconds.isEmpty && seen.later == 1, "a third question is planned")
        #expect(store.sourcesFailures[.gutenberg] != nil, "the failure went although nothing came")
    }

    @Test("without a network at its moment the later question does not go out", .ownStores)
    func notOffline() async {
        let seen = Seen(Self.rows(failed: [.gutenberg])), timer = HandTimer()
        let store = Self.store(seen, timer, late: Self.rows(gutenberg: ["gut:1"]))
        await store.ensureSourcesLoaded()
        guard await eventually("the later question is planned", { timer.seconds.count == 1 }) else { return }
        seen.online = false
        let before = seen.onlineReads
        timer.end()
        guard await eventually("its moment asks for the network", { seen.onlineReads > before }) else { return }
        #expect(seen.later == 0)
    }

    @Test("a language chosen while the later question is on its way drops the answer, and every source is asked again", .ownStores)
    func theLanguageChangesMeanwhile() async {
        let seen = Seen(Self.rows(oldTimeRadio: ["lva:o"], failed: [.gutenberg])), timer = HandTimer(), answer = HandTimer()
        let store = Self.store(seen, timer, late: Self.rows(gutenberg: ["gut:1"]), answer: answer)
        guard await Self.ask(store, timer, answer) else { return }
        store.invalidateForLanguageChange()
        // The pass in the new languages plans a question of its own.
        await store.ensureSourcesLoaded()
        #expect(seen.passes == 2, "the sources keep the old languages")
        guard await eventually("a new question is planned", { timer.seconds.count == 1 }) else { return }
        answer.end()
        guard await eventually("the old answer is judged", { seen.allowedReads == 1 }) else { return }
        #expect(store.storedSourceRows.gutenberg.isEmpty, "the answer in the old languages is shown")
        await store.retrySources()
        #expect(timer.seconds.count == 1, "the dropped question let go of the one that follows it")
        timer.end()
        guard await eventually("the new question is on its way", { answer.seconds.count == 1 }) else { return }
        answer.end()
        await eventually("the new answer is shown") { store.storedSourceRows.gutenberg.map(\.id) == ["gut:1"] }
    }

    @Test("a language chosen during the later question leaves the sources open to be asked again", .ownStores)
    func theOldAnswerClosesNothing() async {
        let seen = Seen(Self.rows(failed: [.gutenberg])), timer = HandTimer(), answer = HandTimer()
        let store = Self.store(seen, timer, late: Self.rows(gutenberg: ["gut:old"]), answer: answer)
        guard await Self.ask(store, timer, answer) else { return }
        store.invalidateForLanguageChange()
        answer.end()
        guard await eventually("the old answer is judged", { seen.allowedReads == 1 }) else { return }
        #expect(!store.sourcesLoaded && store.storedSourceRows.gutenberg.isEmpty)
        await store.ensureSourcesLoaded()
        #expect(seen.passes == 2, "the sources keep the old languages")
        // Ends the pause the new pass began.
        seen.online = false
        await eventually("the new question is planned") { timer.seconds.count == 1 }
        timer.end()
    }

    @Test("Gutenberg switched off while the later question is on its way stays away", .ownStores)
    func theSwitchGoesOffMeanwhile() async {
        let seen = Seen(Self.rows(failed: [.gutenberg])), timer = HandTimer(), answer = HandTimer()
        let store = Self.store(seen, timer, late: Self.rows(gutenberg: ["gut:1"]), answer: answer)
        guard await Self.ask(store, timer, answer) else { return }
        seen.allowed = false
        answer.end()
        guard await eventually("the answer is judged", { seen.allowedReads == 1 }) else { return }
        #expect(store.storedSourceRows.gutenberg.isEmpty, "a source switched off is shown")
    }

    @Test("a pass Gutenberg answered meanwhile is not replaced by the older answer", .ownStores)
    func aNewerPassWins() async {
        let seen = Seen(Self.rows(failed: [.gutenberg])), timer = HandTimer(), answer = HandTimer()
        let store = Self.store(seen, timer, late: Self.rows(gutenberg: ["gut:old"]), answer: answer)
        guard await Self.ask(store, timer, answer) else { return }
        seen.first = Self.rows(gutenberg: ["gut:new"])
        await store.retrySources()
        guard await eventually("the pass is shown", { store.storedSourceRows.gutenberg.map(\.id) == ["gut:new"] }) else { return }
        answer.end()
        guard await eventually("the older answer is judged", { seen.allowedReads == 1 }) else { return }
        #expect(store.storedSourceRows.gutenberg.map(\.id) == ["gut:new"])
    }

    @Test("a pass Gutenberg answered, and the failure of another source, plan no later question", .ownStores,
          arguments: [[], [CatalogSource.librivox]])
    func onlyForGutenberg(failed: [CatalogSource]) async {
        let seen = Seen(Self.rows(gutenberg: ["gut:1"], failed: failed)), timer = HandTimer()
        let store = Self.store(seen, timer, late: Self.rows())
        await store.ensureSourcesLoaded()
        await Task { @MainActor in }.value
        #expect(timer.seconds.isEmpty && seen.later == 0)
    }

    @Test("the later question asks Gutenberg alone, in the chosen languages, and not at all while its switch is off")
    func asksGutenbergAlone() async {
        let asked = Mutex<[String]>([])
        var clients = CatalogLoaderWitness.answering()
        clients.librivox.newBooks = { _, _ in asked.withLock { $0.append("librivox new") }; return [] }
        clients.archive.popularLibriVoxByLanguage = { _, _, _, _, _ in asked.withLock { $0.append("librivox") }; return [] }
        clients.archive.audiobooksOutsideLibriVox = { _, _, _, unfiltered in asked.withLock { $0.append("archive") }; return ([], unfiltered) }
        clients.archive.popularOldTimeRadio = { _, _ in asked.withLock { $0.append("radio") }; return [] }
        clients.gutenberg.audiobooks = { codes, _ in asked.withLock { $0.append("gutenberg \(codes)") }; return [] }
        var gates = CatalogLoaderWitness.allOn
        gates.languages = ["de"]
        _ = await CatalogSourceLoader.load(using: clients, gates: gates.onlyGutenberg, keptStock: { _ in nil })
        let questions = asked.withLock { $0 }
        #expect(questions.first == "gutenberg [\"de\"]", "\(questions)")
        #expect(questions.allSatisfy { $0.hasPrefix("gutenberg") }, "another source was asked: \(questions)")
        gates.gutenberg = false
        #expect(!gates.onlyGutenberg.gutenberg, "the later question asks a source switched off")
    }

    @Test("a page left open asks nothing later once Gutenberg was switched off during the pause", arguments: [true, false])
    func theOpenPageKeepsToTheSwitch(staysOn: Bool) async {
        final class Page { var allowed = true, asked = 0 }
        let page = Page(), timer = HandTimer()
        let waiting = Task {
            await CatalogLaterAsk.run(pause: { await timer.pause(60) }, allowed: { page.allowed }, ask: { page.asked += 1 })
        }
        guard await eventually("the pause runs", { timer.seconds.count == 1 }) else { return }
        #expect(page.asked == 0, "the question went out without its pause")
        page.allowed = staysOn
        timer.end()
        await waiting.value
        #expect(page.asked == (staysOn ? 1 : 0))
    }

    @Test("the later question is due for Gutenberg alone, after a failure, with nothing under way, and once")
    func whenItIsDue() {
        #expect(CatalogLaterAsk.isDue(source: .gutenberg, failed: true, busy: false))
        #expect(!CatalogLaterAsk.isDue(source: .gutenberg, failed: false, busy: false))
        #expect(!CatalogLaterAsk.isDue(source: .gutenberg, failed: true, busy: true))
        #expect(!CatalogLaterAsk.isDue(source: .gutenberg, failed: true, busy: false, asked: true))
        #expect(!CatalogLaterAsk.isDue(source: .gutenberg, failed: true, busy: false, online: false))
        for source in CatalogSource.allCases where source != .gutenberg {
            #expect(!CatalogLaterAsk.isDue(source: source, failed: true, busy: false), "\(source.rawValue)")
        }
    }
}
#endif
