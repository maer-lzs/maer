// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import SwiftUI
import Testing
@testable import Maer

/// What a surface shows for the state it is in. That each view asks its
/// rule stands in the fences (`SurfaceWires.swift`).
@MainActor
struct SurfaceStateTests {
    private static let one = URL(string: "https://covers.test/1")
    private static let two = URL(string: "https://covers.test/2")

    // MARK: The search

    private func section(_ kind: SearchResult.Kind) -> GlobalSearchModel.Section {
        GlobalSearchModel.Section(kind: kind, results: [SearchResult(id: "\(kind)", kind: kind, title: "Kafka")])
    }

    @Test("the card of the open catalogs holds what its scope asks for, and no kind stands twice")
    func theCatalogCard() {
        let all = SearchRanking.baseOrder.map(section)
        let books = SearchCatalogCard.split(all, scope: .audiobooks)
        #expect(books.catalog?.kind == .catalogBook, "the card of the book scope is empty beside the found readings")
        #expect(!books.own.contains { $0.kind == .catalogBook }, "the readings stand above their card too")
        #expect(books.own.contains { $0.kind == .book })
        for scope in SearchScope.allCases {
            let (own, catalog) = SearchCatalogCard.split(all, scope: scope)
            #expect(!own.contains { $0.kind == catalog?.kind }, "\(scope)")
            #expect(!own.contains { $0.kind == .catalogShow }, "\(scope): a show of the directory counts as the person's own")
        }
        #expect(SearchCatalogCard.split(all, scope: .podcasts).catalog?.kind == .catalogShow)
        #expect(SearchCatalogCard.split([section(.book)], scope: .audiobooks).catalog == nil)
    }

    @Test("a scope that asks another catalog is another question, one that asks the same is none")
    func theQuestion() {
        let library = SearchQuestion(query: "kafka", scope: .library)
        #expect(library != SearchQuestion(query: "kafka", scope: .audiobooks), "the free books are not asked after the change")
        #expect(library == SearchQuestion(query: "kafka", scope: .podcasts), "the same directory is asked twice")
        #expect(library != SearchQuestion(query: "borges", scope: .library))
    }

    private struct Fails: SearchableProvider {
        func search(query: String) async throws -> [SearchResult] { throw URLError(.notConnectedToInternet) }
    }

    @Test("a search no source answered offers to ask again, and the tap asks", .ownStores)
    func theFailedSearchAsksAgain() async throws {
        let provider = MockProvider()
        let model = GlobalSearchModel(providers: { [Fails()] }, catalog: { _, _ in throw URLError(.notConnectedToInternet) })
        model.debounceOverride = .zero
        model.query = "kafka"
        model.queryChanged(activeTab: .home)
        await eventually("every source failed") { model.allSourcesFailed }
        let screen = SearchScreen(libraryViewModel: LibraryViewModel(provider: provider, database: OwnDatabase.make()), model: model,
                                  playerCoordinator: CoordinatorRig.make(provider: provider), scope: .constant(.library), onOpen: { _ in })
        let failed = try #require(ViewParts.parts(of: EmptyStateView<RetryPill>.self, in: screen.resultsContent).first,
                                  "the failure has no way to ask again")
        failed.actions().action()
        #expect(model.isSearching, "the tap asks nothing")
        await eventually("the second question failed too") { model.allSourcesFailed }
    }

    @Test("in the book scope the found readings stand in the card of the open catalogs, which then has results", .ownStores)
    func theReadingsStandInTheirCard() async {
        let provider = MockProvider()
        let reading = SearchResult(id: "lva:witness", kind: .catalogBook, title: "Reading of the witness")
        let model = GlobalSearchModel(providers: { [] }, catalog: { _, _ in [reading] })
        model.debounceOverride = .zero
        model.query = "witness"
        model.queryChanged(activeTab: .audiobooks)
        await eventually("the search has its answer") { !model.isSearching && !model.sections.isEmpty }
        let screen = SearchScreen(libraryViewModel: LibraryViewModel(provider: provider, database: OwnDatabase.make()), model: model,
                                  playerCoordinator: CoordinatorRig.make(provider: provider), scope: .constant(.audiobooks), onOpen: { _ in })
        // A text keeps its key inside an object, which only a dump enters.
        let words = ViewParts.drawn(in: screen.resultsContent) { part -> String? in
            guard let text = part as? Text else { return part as? String }
            var whole = ""
            dump(text, to: &whole)
            return whole
        }
        func says(_ sentence: String) -> Bool { words.contains { $0.contains(sentence) } }
        #expect(says("From Open Catalogs"), "the precondition: the card is drawn and its words are read")
        #expect(says(reading.title), "the found reading stands nowhere")
        #expect(!says("No results."), "the card is empty beside the found reading")
    }

    // MARK: The load behind a tile of the deck

    /// What a tile's load meets: the taps by their number, and which of them
    /// landed.
    @MainActor private final class Deck {
        let load = SearchDeckLoad()
        let source = CoalescedFlightsTests.Stand()
        var question = "library"
        private(set) var taps = 0
        private(set) var landed: [Int] = []

        func tap(_ tile: String = "artists") {
            taps += 1
            let own = taps
            load.start(tile, asked: { self.question }, load: { await self.source.work() }, land: { self.landed.append(own) })
        }

        /// The source answers, and a tap after it is through lands: what the
        /// earlier ones do they have done by then.
        func settle() async {
            let earlier = taps
            await source.open()
            await eventually("the tile takes a new tap") {
                if landed.contains(where: { $0 > earlier }) { return true }
                tap()
                return false
            }
        }
    }

    @Test("a tile tapped again while it loads asks nothing more")
    func aSecondTapWaits() async {
        let deck = Deck()
        deck.tap()
        await eventually("the tile asks its source") { await deck.source.runs == 1 }
        deck.tap()
        deck.tap()
        await deck.settle()
        #expect(deck.landed.filter { $0 <= 3 } == [1], "every tap opens the page again")
    }

    @Test("a tap on another tile takes the place of the load that waits")
    func anotherTileIsHeard() async {
        let deck = Deck()
        deck.tap("artists")
        await eventually("the first tile asks its source") { await deck.source.runs == 1 }
        deck.tap("playlists")
        await eventually("the second tile asks its source") { await deck.source.runs == 2 }
        await deck.source.open()
        await eventually("the second tile lands") { deck.landed.contains(2) }
        #expect(deck.landed == [2], "the tile left behind opens its page too")
    }

    @Test("an answer of a tile lands only while the page still asks the same")
    func aLateAnswerIsDropped() async {
        let deck = Deck()
        deck.tap()
        await eventually("the tile asks its source") { await deck.source.runs == 1 }
        deck.question = "podcasts"
        await deck.settle()
        #expect(!deck.landed.contains(1), "the answer for the scope left behind pulls the page back")
    }

    @Test("a closed search drops the load of its tile")
    func aClosedSearchDropsIt() async {
        let deck = Deck()
        deck.tap()
        await eventually("the tile asks its source") { await deck.source.runs == 1 }
        deck.load.cancel()
        await deck.settle()
        #expect(!deck.landed.contains(1), "the answer opens a page over the closed search")
    }

    // MARK: The draw at a heading

    @Test("a second tap at a heading waits for the running draw, and the next one after it draws")
    func oneDrawAtATime() async {
        let source = CoalescedFlightsTests.Stand(), run = HeadingDraw()
        run.start { await source.work() }
        await eventually("the draw asks its source") { await source.runs == 1 }
        #expect(run.isRunning, "the button does not show the running draw")
        let second = TaskWait.Ended()
        run.start { second.value = true }
        await source.open()
        await eventually("the draw is over") { !run.isRunning }
        #expect(!second.value, "a second draw ran beside the first")
        run.start { await source.work() }
        await eventually("the next tap draws") { await source.runs == 2 }
    }

    @Test("a page that goes ends its draw")
    func theDrawEndsWithItsPage() async {
        let source = CoalescedFlightsTests.Stand()
        let over = TaskWait.Ended(), cancelled = TaskWait.Ended()
        var run: HeadingDraw? = HeadingDraw()
        run?.start {
            await source.work()
            cancelled.value = Task.isCancelled
            over.value = true
        }
        await eventually("the draw asks its source") { await source.runs == 1 }
        run = nil
        await source.open()
        await eventually("the draw is over") { over.value }
        #expect(cancelled.value, "the draw plays over what was chosen after the page was left")
    }

    // MARK: Start

    private static let noRow = StartRows(continued: false, upNext: false, listenAgain: false, episodes: false, added: false,
                                         rediscover: false, lists: false)

    @Test("Start says it is empty only while no row holds anything")
    func startIsEmpty() {
        let rows: [WritableKeyPath<StartRows, Bool>] = [\.continued, \.upNext, \.listenAgain, \.episodes, \.added, \.rediscover, \.lists]
        #expect(Self.noRow.holdNothing)
        for (index, row) in rows.enumerated() {
            var one = Self.noRow
            one[keyPath: row] = true
            #expect(!one.holdNothing, "nothing here yet, says the page under row \(index)")
        }
    }

    @Test("a cover that never answers keeps neither the page nor the other covers waiting")
    func theColoursHaveABudget() async {
        let covers = CoalescedFlightsTests.Stand()
        let run = Task { await CoverPrewarm.run([Self.one, nil, Self.two], budget: 1) { _ in await covers.work() } }
        await eventually("both covers are asked at once") { await covers.runs == 2 }
        #expect(await TaskWait.ends(run, within: 10), "the page waits for a server that hangs")
        await covers.open()
        await run.value
    }

    // MARK: The library

    @Test("a failed load is said beside the books of another source, and a load over them stays silent")
    func theShelf() {
        #expect(BookshelfState.of(isLoading: false, error: "gone", holdsBooks: true, sourceOn: true) == .failed("gone"),
                "the server's books are missing without a word")
        #expect(BookshelfState.of(isLoading: false, error: "gone", holdsBooks: false, sourceOn: true) == .failed("gone"))
        #expect(BookshelfState.of(isLoading: true, error: nil, holdsBooks: false, sourceOn: true) == .loading)
        #expect(BookshelfState.of(isLoading: true, error: nil, holdsBooks: true, sourceOn: true) == .shelf)
        #expect(BookshelfState.of(isLoading: false, error: nil, holdsBooks: false, sourceOn: true) == .empty)
        #expect(BookshelfState.of(isLoading: false, error: nil, holdsBooks: true, sourceOn: true) == .shelf)
    }

    @Test("a source that is off is not called an empty library, nor one that loads or failed; other books stand alone")
    func theShelfOfASourceThatIsOff() {
        for isLoading in [false, true] {
            for error in [nil, "gone"] as [String?] {
                #expect(BookshelfState.of(isLoading: isLoading, error: error, holdsBooks: false, sourceOn: false) == .off)
                #expect(BookshelfState.of(isLoading: isLoading, error: error, holdsBooks: true, sourceOn: false) == .shelf)
            }
        }
    }

    // MARK: The page of a book

    private func detail(_ id: String) -> LibraryItemDetail {
        LibraryItemDetail(id: id, media: LibraryItemMedia(metadata: nil, duration: 100, chapters: nil, tracks: nil), userMediaProgress: nil)
    }

    @Test("without the server the page shows the detail kept with the download, and has failed only without one")
    func theKeptDetail() {
        let fresh = detail("fresh"), kept = detail("kept")
        #expect(BookPageDetail.of(fetched: nil, kept: kept, wasCancelled: false) == BookPageDetail(detail: kept, failed: false),
                "a downloaded book has no chapters offline")
        #expect(BookPageDetail.of(fetched: fresh, kept: kept, wasCancelled: false).detail == fresh)
        #expect(BookPageDetail.of(fetched: nil, kept: nil, wasCancelled: false).failed)
        #expect(!BookPageDetail.of(fetched: nil, kept: nil, wasCancelled: true).failed, "a left page counts as a failure")
    }

    @Test("a check of a stored download shows its progress and its reason")
    func theCheckAnswers() {
        #expect(BookDownloadShown.stored(deletable: true, hasPhase: false))
        #expect(!BookDownloadShown.stored(deletable: true, hasPhase: true), "the stored form covers the running repair")
        #expect(!BookDownloadShown.stored(deletable: false, hasPhase: false))
        #expect(BookDownloadShown.isWhole(began: false, trackCount: 2, present: [0, 1]), "a check that found every file says nothing")
        #expect(!BookDownloadShown.isWhole(began: true, trackCount: 2, present: [0, 1]), "it loads and says that it is complete")
        #expect(!BookDownloadShown.isWhole(began: false, trackCount: 2, present: [0]))
    }

    @Test("the mark of the running chapter moves when the player reaches the next one", .ownStores)
    func theChapterMarkMoves() async throws {
        let chapters = (0..<2).map { ABSChapter(id: $0, start: Double($0) * 50, end: Double($0 + 1) * 50, title: "Chapter") }
        let media = LibraryItemMedia(metadata: nil, duration: 100, chapters: chapters, tracks: nil)
        let item = Maer.LibraryItem(id: "chapter-mark", media: media, addedAt: nil)
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        coordinator._seedActivePlayerForUITest(item: item, detail: LibraryItemDetail(id: item.id, media: media, userMediaProgress: nil),
                                               chapters: chapters, currentChapterIndex: 0, isFallback: false, openedHere: true)
        let player = try #require(coordinator.viewModel)
        let list = DetailChapterList(bookTitle: "Seed", chapters: chapters, coordinator: coordinator,
                                     entry: LibraryEntry(item: item, progress: nil))
        let window = ViewWindow(list, size: CGSize(width: 390, height: 600))
        defer { window.close() }
        var first = try window.drawn
        await eventually("the list stands still with its mark") {
            guard let next = try? window.drawn else { return false }
            defer { first = next }
            return next == first && (try? window.isDrawn(in: CGRect(x: 0, y: 0, width: 390, height: 600))) == true
        }
        // There and back: a picture that is drawn anew for another reason
        // does not come back.
        func shows(_ same: Bool) -> Bool {
            guard let now = try? window.drawn else { return false }
            return (now == first) == same
        }
        player.currentChapter = chapters[1]
        await eventually("the mark leaves the chapter that ended") { shows(false) }
        player.currentChapter = chapters[0]
        await eventually("the mark comes back with its chapter") { shows(true) }
        #expect(coordinator.viewModel === player, "the session went, not the mark")
    }

    @Test("the groups are read again when a book changes its author, its series or a genre")
    func theGroupsFollowTheirNames() {
        func entries(author: String = "A", series: String? = "S", genres: [String] = ["G"]) -> [LibraryEntry] {
            [LibraryEntry(item: Maer.LibraryItem(id: "b", media: LibraryItemMedia(metadata: LibraryItemMetadata(
                title: "T", authorName: author, narratorName: nil, seriesName: series, genres: genres, publishedYear: nil,
                description: nil), duration: 1, chapters: nil, tracks: nil), addedAt: nil), progress: nil)]
        }
        let before = BookGroupsToken.of(entries())
        #expect(before == BookGroupsToken.of(entries()), "the same books are grouped again")
        #expect(before != BookGroupsToken.of(entries(author: "B")), "a renamed author stands in the old group")
        #expect(before != BookGroupsToken.of(entries(series: "R")))
        #expect(before != BookGroupsToken.of(entries(genres: ["H"])))
        #expect(before != BookGroupsToken.of([]))
    }

    // MARK: The parts

    @Test("a drag the system takes away lets the scrubber go, and one that ends is let go once")
    func theHoldEnds() {
        var hold = ScrubHold()
        let releasedUnheld = hold.released()
        #expect(!releasedUnheld, "a bar nobody holds is let go")
        let began = hold.moved()
        #expect(began)
        #expect(hold.held)
        let beganAgain = hold.moved()
        #expect(!beganAgain, "every move begins the drag again")
        let released = hold.released()
        #expect(released, "the bar stands held for good")
        #expect(!hold.held)
        let releasedTwice = hold.released()
        #expect(!releasedTwice)
        let beganNext = hold.moved()
        #expect(beganNext, "the next drag does not begin")
    }

    /// A caller that answers as the player does: the beginning takes hold
    /// and puts the bar where the player is, letting go seeks only while
    /// it is held.
    @MainActor private final class Bar {
        var shown = 100.0
        var held = false
        var sought: [Double] = []

        func edit(_ editing: Bool) {
            if editing {
                held = true
                shown = 100
            } else {
                if held { sought.append(shown) }
                held = false
            }
        }
    }

    @Test("a step without a finger seeks to its place, not to where the player is")
    func theStepSeeks() {
        let bar = Bar()
        ScrubStep.choose(110, set: { bar.shown = $0 }, onEditingChanged: { bar.edit($0) })
        #expect(bar.sought == [110], "VoiceOver cannot move the bar")
        #expect(!bar.held, "the bar stands held after a step")
        ScrubStep.choose(90, set: { bar.shown = $0 }, onEditingChanged: { bar.edit($0) })
        #expect(bar.sought == [110, 90])
    }

    @Test("every offered source has its own page, and an unknown one none")
    func everySourceHasItsPage() {
        for source in SourceMapArea.allCases.flatMap({ MediaTypeSources.all(for: $0) }) {
            #expect(SourcePage.of(source.id) != nil, "\(source.id) leads nowhere")
        }
        #expect(SourcePage.of("free-catalogs") == .openCatalogs)
        #expect(SourcePage.of("nobody") == nil, "an unknown source opens the page of the open catalogs")
    }

    @Test("the libraries are asked again for every sign-in, sign-out and server")
    func theSessionOfTheLibraries() {
        let out = ABSPageSession.key(isLoggedIn: false, address: "https://a.test")
        let first = ABSPageSession.key(isLoggedIn: true, address: "https://a.test")
        #expect(out != first, "the sign-in on the page shows no libraries")
        #expect(first != ABSPageSession.key(isLoggedIn: true, address: "https://b.test"))
        #expect(out == ABSPageSession.key(isLoggedIn: false, address: "https://b.test"), "a sign-out has a server")
    }

    @Test("a part that says nothing leaves no separator")
    func noDanglingSeparator() {
        #expect(CardStatusLine.joined(["", "now"]) == "now")
        #expect(CardStatusLine.joined(["5 min", ""]) == "5\u{00A0}min")
        #expect(CardStatusLine.joined(["5 min", "now"]) == "5\u{00A0}min\u{00A0}· now")
        #expect(CardStatusLine.joined([]).isEmpty)
    }

    // MARK: Browse

    @Test("every lane whose load failed says so on the page", .ownStores, arguments: [
        BrowseSection.classical, .netlabels, .oldRecords, .charts, .librivox, .gutenberg, .archiveBooks, .oldTimeRadio,
    ])
    func everyFailedLaneSpeaks(lane: BrowseSection) async {
        let quiet = await Self.browse(failing: false), failed = await Self.browse(failing: true)
        #expect(quiet.problem(lane) == nil, "a lane without a failure names one")
        #expect(failed.problem(lane)?.isEmpty == false, "the lane stands empty without a word")
    }

    @Test("a lane whose one source did not answer names one catalog, not all of them", .ownStores, arguments: [
        BrowseSection.oldRecords, .charts, .librivox, .gutenberg, .archiveBooks, .oldTimeRadio,
    ])
    func aFailedLaneNamesOneCatalog(lane: BrowseSection) async {
        #expect(await Self.browse(failing: true).problem(lane) == String(localized: "This catalog could not be loaded."))
    }

    private static func browse(failing: Bool) async -> BrowsePage {
        var rows = FreeCatalogLoader.Rows()
        var sources = CatalogSourceLoader.SourceRows()
        if failing {
            rows.problems = [.classical: "no answer", .netlabels: "no answer"]
            sources.failures = [.librivox: "offline", .gutenberg: "offline", .archiveBooks: "offline", .oldTimeRadio: "offline"]
        }
        let (loadedRows, loadedSources) = (rows, sources)
        let store = FreeCatalogStore(online: { true }, loadRows: { loadedRows },
                                     loadSources: { _ in loadedSources },
                                     enabledRows: { [.classical, .netlabels] })
        await store.ensureLoaded()
        await store.ensureSourcesLoaded()
        if failing {
            await eventually("the store holds the failures") {
                store.rows.problems[.classical] != nil && store.rows.problems[.netlabels] != nil && store.sourcesFailures.count == 4
            }
        }
        return BrowsePage(freeCatalogStore: store, playerCoordinator: CoordinatorRig.make(provider: MockProvider()),
                          failedLanes: failing ? [.oldRecords, .charts] : [])
    }
}
#endif
