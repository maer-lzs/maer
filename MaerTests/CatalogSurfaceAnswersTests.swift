// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import SwiftUI
import Synchronization
import Testing
@testable import Maer

/// The catalogue's surfaces tell apart what waits, what is empty and what
/// failed, and a failure can be asked again.
@MainActor
@Suite(.ownStores, .ownCatalog)
struct CatalogSurfaceAnswersTests {
    typealias W = CatalogLoaderWitness

    private static func coordinator() -> PlayerCoordinator { CoordinatorRig.make(provider: MockProvider()) }

    private static func item(_ id: String) -> Maer.LibraryItem { Maer.LibraryItem(id: id, media: nil, addedAt: nil) }

    // MARK: The source page

    /// The day store answers every genre shelf of the source as empty, so
    /// no pass of the case asks a network.
    private static func answerFromTheDay(_ source: CatalogSource) throws {
        let shelves = CatalogGenreAxis.pageShelves(of: source)
        for shelf in shelves {
            CatalogShelfSource.remember(.archive(docs: [], total: nil), surface: source.rawValue, shelf: shelf.key, rows: RowPreview.limit)
        }
        try #require(CatalogShelfSource.storedDay(source: source).count == shelves.count, "the precondition: the day answers every shelf")
    }

    private static func passes(of source: CatalogSource, by caller: String, since began: Date) -> [String] {
        do {
            return try AppLogLines.library(since: began, prefix: "FREECAT shelves source=\(source.rawValue) ")
                .filter { $0.contains("by=\(caller) ") }
        } catch {
            Issue.record("the log cannot be read: \(error)")
            return []
        }
    }

    @Test("a source page asks its popular titles while the first fetch of the collection still runs")
    func popularStandsBesideTheFirstFetch() async throws {
        try Self.answerFromTheDay(.librivox)
        let (held, hold) = AsyncStream.makeStream(of: Void.self)
        defer { hold.finish() }
        let own = try OwnStockService(StockWire.Answers(slice: { _, _ in
            for await _ in held {}
            throw URLError(.cannotConnectToHost)
        }))
        defer { own.remove() }
        let asked = Mutex(0)
        var clients = W.answering()
        clients.archive.popularLibriVoxByLanguage = { _, _, _, _, _ in
            asked.withLock { $0 += 1 }
            return []
        }
        let page = CatalogSourcePage(source: .librivox, playerCoordinator: Self.coordinator(),
                                     store: FreeCatalogStore(online: { false }), stockService: own.service, clients: clients)
        let opening = Task { await page.open() }
        await eventually("the first fetch runs") { !own.wire.questions.isEmpty }
        await eventually("the popular titles are asked beside it") { asked.withLock { $0 } > 0 }
        hold.finish()
        await opening.value
        #expect(asked.withLock { $0 } == 1, "the popular titles were asked twice")
    }

    @Test("a source page whose collection is fetched by another caller asks its shelves once that fetch failed")
    func theShelvesAreAskedAfterAForeignFetchFailed() async throws {
        try Self.answerFromTheDay(.archiveBooks)
        let surface = CatalogSource.archiveBooks.rawValue
        let (held, hold) = AsyncStream.makeStream(of: Void.self)
        defer { hold.finish() }
        let own = try OwnStockService(StockWire.Answers(slice: { _, _ in
            for await _ in held {}
            throw URLError(.cannotConnectToHost)
        }))
        defer { own.remove() }
        let service = own.service
        let foreign = Task { await service.ensureStock(surface: surface, archiveQuery: "witness") }
        await eventually("the other caller's fetch runs") { if case .loading = service.state(surface) { true } else { false } }

        let began = Date()
        let asked = Mutex(0)
        var clients = W.answering()
        clients.archive.audiobooksOutsideLibriVox = { _, _, _, unfiltered in
            asked.withLock { $0 += 1 }
            return ([], unfiltered)
        }
        let page = CatalogSourcePage(source: .archiveBooks, playerCoordinator: Self.coordinator(),
                                     store: FreeCatalogStore(online: { false }), stockService: service, clients: clients)
        let opening = Task { await page.open() }
        await eventually("the page is open") { asked.withLock { $0 } > 0 }
        #expect(Self.passes(of: .archiveBooks, by: "open", since: began).isEmpty, "the shelves joined the first fetch")
        hold.finish()
        await foreign.value
        await opening.value
        await eventually("the shelves are asked after the failed fetch") {
            !Self.passes(of: .archiveBooks, by: "open", since: began).isEmpty
        }
    }

    @Test("a decade that could not be asked counts as a failed shelf of its page")
    func aFailedDecadeIsAFailure() async throws {
        try Self.answerFromTheDay(.oldTimeRadio)
        let began = Date()
        var said = 0
        func pass(_ askDecade: @escaping CatalogSourcePage.DecadeAsk) async throws -> String {
            let own = try OwnStockService()
            defer { own.remove() }
            await CatalogSourcePage(source: .oldTimeRadio, playerCoordinator: Self.coordinator(),
                                    store: FreeCatalogStore(online: { false }), stockService: own.service,
                                    clients: W.answering(), askDecade: askDecade).open()
            // Each question goes through the whole log, so one answers both.
            var lines: [String] = []
            await eventually("the line of the pass") {
                lines = Self.passes(of: .oldTimeRadio, by: "open", since: began)
                return lines.count > said
            }
            said = lines.count
            return try #require(lines.last)
        }
        let failed = try await pass { _, _ in throw W.offline }
        #expect(failed.contains(" failed=\(CatalogGenreAxis.decadeShelves.count) "), "\(failed)")
        let empty = try await pass { _, _ in (.archive(docs: [], total: nil), .day) }
        #expect(empty.contains(" failed=0 "), "an empty decade counts as a failure: \(empty)")
    }

    @Test("a source page leaves out the music works of Gutenberg it took before the stock named them, and refills its popular row")
    func thePopularRowLeavesOutMusicLearntLater() {
        var paging = CatalogPaging()
        paging.items = (1...RowPreview.limit + 1).map { Self.item("gut:90000\($0)") }
        let page = CatalogSourcePage(source: .gutenberg, playerCoordinator: Self.coordinator(),
                                     store: FreeCatalogStore(online: { false }), paging: paging)
        func row() -> [String]? { page.overviewRows.byKey[CatalogSourcePage.popularRowKey]?.map(\.id) }
        let before = GutenbergMusicTests.knowing([]) { row() }
        #expect(before == paging.items.prefix(RowPreview.limit).map(\.id), "the precondition: nothing is known as music")
        let after = GutenbergMusicTests.knowing(["gut:900001"]) { row() }
        #expect(after == paging.items.dropFirst().map(\.id), "a music work stands among the books")
    }

    @Test("an open page whose source was switched off asks no popular titles")
    func aSourceThatIsOffAsksNoPopularTitles() async throws {
        try Self.answerFromTheDay(.librivox)
        let asked = Mutex(0)
        var clients = W.answering()
        clients.archive.popularLibriVoxByLanguage = { _, _, _, _, _ in
            asked.withLock { $0 += 1 }
            return []
        }
        let own = try OwnStockService()
        defer { own.remove() }
        func page() -> CatalogSourcePage {
            CatalogSourcePage(source: .librivox, playerCoordinator: Self.coordinator(),
                              store: FreeCatalogStore(online: { false }), stockService: own.service, clients: clients)
        }
        await page().open()
        #expect(asked.withLock { $0 } == 1, "the precondition: the source is on and asked")
        AppStorageKeys.store.set(false, forKey: ExternalSources.librivox.storageKey)
        try #require(!CatalogSource.librivox.isAllowed)
        await page().open()
        #expect(asked.withLock { $0 } == 1, "a source that is off was asked")
    }

    @Test("a page left open asks no shelf when its source was switched off while the first fetch ran", arguments: [true, false])
    func theShelvesKeepToTheSwitchAfterTheFirstFetch(staysOn: Bool) async throws {
        let (held, hold) = AsyncStream.makeStream(of: Void.self)
        defer { hold.finish() }
        let own = try OwnStockService(StockWire.Answers(slice: { _, _ in
            for await _ in held {}
            throw URLError(.cannotConnectToHost)
        }))
        defer { own.remove() }
        let asked = Mutex(0)
        let page = CatalogSourcePage(source: .librivox, playerCoordinator: Self.coordinator(),
                                     store: FreeCatalogStore(online: { false }), ask: { _, _, _ in
                                         asked.withLock { $0 += 1 }
                                         throw W.offline
                                     }, stockService: own.service, clients: W.answering())
        let opening = Task { await page.open() }
        await eventually("the first fetch runs") { !own.wire.questions.isEmpty }
        #expect(asked.withLock { $0 } == 0, "the precondition: the shelves wait for the first fetch")
        AppStorageKeys.store.set(staysOn, forKey: ExternalSources.librivox.storageKey)
        try #require(CatalogSource.librivox.isAllowed == staysOn)
        hold.finish()
        await opening.value
        #expect((asked.withLock { $0 } > 0) == staysOn, "asked \(asked.withLock { $0 }) shelves")
    }

    @Test("a pass over the shelves asks no further shelf once its source was switched off")
    func aRunningPassKeepsToTheSwitch() async throws {
        let shelves = CatalogGenreAxis.pageShelves(of: .librivox).count
        try #require(shelves > CatalogShelfSource.shelfConcurrency, "the precondition: the pass asks in turns")
        let own = try OwnStockService()
        defer { own.remove() }
        let asked = Mutex(0)
        let page = CatalogSourcePage(source: .librivox, playerCoordinator: Self.coordinator(),
                                     store: FreeCatalogStore(online: { false }), ask: { _, _, _ in
                                         asked.withLock { $0 += 1 }
                                         AppStorageKeys.store.set(false, forKey: ExternalSources.librivox.storageKey)
                                         throw W.offline
                                     }, stockService: own.service)
        await page.loadShelves(by: "open")
        #expect((1...CatalogShelfSource.shelfConcurrency).contains(asked.withLock { $0 }), "asked \(asked.withLock { $0 }) of \(shelves) shelves")
    }

    // MARK: The switch over an open page

    enum SwitchedPage: CaseIterable {
        case source, popular, genre, area, areaShelf, oldRecords
        var switched: ExternalSource {
            switch self {
            case .source, .popular, .genre: ExternalSources.librivox
            case .area, .areaShelf, .oldRecords: ExternalSources.internetArchive
            }
        }
    }

    /// A page of the free catalogues whose titles `ask` answers.
    private static func switched(_ kind: SwitchedPage, own: OwnStockService, holding items: [Maer.LibraryItem] = [],
                                 ask: @escaping CatalogShelfSource.PageAsk) -> (body: Any, view: AnyView) {
        var clients = W.answering()
        clients.archive.popularLibriVoxByLanguage = { _, _, _, _, _ in try await ask("", 1, 1).docs }
        clients.archive.popularMusic = { _, _, _ in try await ask("", 1, 1).docs }
        clients.archive.popularArchiveMusic = { _, _, _ in try await ask("", 1, 1).docs }
        var paging = CatalogPaging()
        paging.items = items
        let store = FreeCatalogStore(online: { false })
        switch kind {
        case .source:
            // The day answers the shelves; one it does not know goes nowhere.
            let page = CatalogSourcePage(source: .librivox, playerCoordinator: coordinator(), store: store,
                                         ask: { _, _, _ in throw W.offline }, paging: paging,
                                         stockService: own.service, clients: clients)
            return (page.catalogGrid, AnyView(page))
        case .popular:
            let page = CatalogPopularPage(source: .librivox, playerCoordinator: coordinator(), store: store, paging: paging, clients: clients)
            return (page.body, AnyView(page))
        case .genre:
            let page = CatalogShelfPage(source: .librivox, shelfKey: CatalogGenreAxis.librivoxShelves.first?.key ?? "",
                                        playerCoordinator: coordinator(), items: items, stockService: own.service, ask: ask)
            return (page.body, AnyView(page))
        case .area:
            let page = ArchiveMusicPage(area: ArchiveMusicCatalog.netlabels.withoutGenreShelves, playerCoordinator: coordinator(), ask: ask,
                                        items: items, stockService: own.service, clients: clients)
            return (page.body, AnyView(page))
        case .areaShelf:
            let page = ArchiveMusicShelfPage(areaKey: ArchiveMusicCatalog.netlabels.key, shelfKey: CatalogGenreAxis.musicShelves.first?.key ?? "",
                                             playerCoordinator: coordinator(), items: items, clients: clients)
            return (page.body, AnyView(page))
        case .oldRecords:
            let shelf = ArchiveMusicCatalog.shellacShelves.first?.key ?? ""
            let page = ShellacShelvesPage(playerCoordinator: coordinator(), rows: items.isEmpty ? [:] : [shelf: items],
                                          stockService: own.service, popular: { _, _ in try await ask("", 1, 1).docs })
            return (page.body, AnyView(page))
        }
    }

    @Test("a catalogue page opened with the source off asks once it is on again, without appearing anew",
          arguments: SwitchedPage.allCases, [true, false])
    func theOpenPageHearsItsSwitch(_ kind: SwitchedPage, holdsTitles: Bool) async throws {
        try Self.answerFromTheDay(.librivox)
        let own = try OwnStockService()
        defer { own.remove() }
        let store = AppStorageKeys.store
        store.set(false, forKey: kind.switched.storageKey)
        let asked = Mutex(0)
        let page = Self.switched(kind, own: own, holding: holdsTitles ? [Self.item("one")] : []) { _, _, _ in
            asked.withLock { $0 += 1 }
            throw W.offline
        }
        let shown = ViewWindow(NavigationStack { page.view }, size: CGSize(width: 390, height: 800))
        defer { shown.close() }
        for _ in 0..<50 { await Task.yield() }
        #expect(asked.withLock { $0 } == 0, "the precondition: a page whose source is off asks nothing")
        store.set(true, forKey: kind.switched.storageKey)
        await eventually("the page asks once its source is on again") { asked.withLock { $0 } > 0 }
    }

    @Test("a catalogue page whose switch goes off and on again before the cancelled load has ended loads anew",
          arguments: SwitchedPage.allCases)
    func thePageLoadsAfterTheCancelledLoad(_ kind: SwitchedPage) async throws {
        try Self.answerFromTheDay(.librivox)
        let own = try OwnStockService()
        defer { own.remove() }
        AppStorageKeys.store.set(true, forKey: kind.switched.storageKey)
        let held = HeldFirstQuestion()
        await held.offAndOnAgain(kind.switched, page: Self.switched(kind, own: own, ask: held.ask).view)
    }

    @Test("a catalogue page says that its source is off: as the page without titles, as a line under those it holds",
          arguments: SwitchedPage.allCases, [true, false])
    func thePageSaysThatItsSourceIsOff(_ kind: SwitchedPage, isOn: Bool) throws {
        let own = try OwnStockService()
        defer { own.remove() }
        AppStorageKeys.store.set(isOn, forKey: kind.switched.storageKey)
        let sentence = try #require(FreeCatalog.SourceSwitchedOff().errorDescription)
        func says(_ items: [Maer.LibraryItem]) -> (page: Bool, line: Bool) {
            let body = Self.switched(kind, own: own, holding: items) { _, _, _ in throw W.offline }.body
            return (!ViewParts.parts(of: SourceOffPage.self, in: body).isEmpty, ViewParts.words(in: body).contains(sentence))
        }
        #expect(says([]).page != isOn, "the empty page says the wrong thing with the source \(isOn ? "on" : "off")")
        let holding = says([Self.item("arch:one")])
        #expect(!holding.page, "the switch took the titles off the page")
        #expect(holding.line != isOn, "the line under the titles is wrong with the source \(isOn ? "on" : "off")")
    }

    // MARK: A failed next page

    /// The lines and pages of a failure that a page draws.
    private static func failures(in view: Any) -> [LoadFailedView] { ViewParts.parts(of: LoadFailedView.self, in: view) }

    private static func isLine(_ failure: LoadFailedView) -> Bool { if case .line = failure.form { true } else { false } }

    @Test("a failed next page is said under the titles, on every paged list of the archive; a list that did not fail says nothing")
    func aFailedNextPageIsSaid() throws {
        let coordinator = Self.coordinator()
        let shown = [Self.item("arch:one")]
        let area = ArchiveMusicCatalog.netlabels.withoutGenreShelves
        let shelf = try #require(CatalogGenreAxis.musicShelves.first?.key)
        let genre = try #require(CatalogGenreAxis.librivoxShelves.first?.key)
        func bodies(_ items: [Maer.LibraryItem], failed: Bool) -> [(String, Any)] {
            [("the genre of a source", CatalogShelfPage(source: .librivox, shelfKey: genre, playerCoordinator: coordinator,
                                                        items: items, loadFailed: failed).body),
             ("an area of music", ArchiveMusicPage(area: area, playerCoordinator: coordinator, items: items, loadFailed: failed).body),
             ("a genre of an area", ArchiveMusicShelfPage(areaKey: area.key, shelfKey: shelf, playerCoordinator: coordinator,
                                                          items: items, loadFailed: failed).body)]
        }
        for (name, body) in bodies(shown, failed: true) {
            let said = Self.failures(in: body)
            #expect(said.count == 1 && said.allSatisfy(Self.isLine), "\(name) ends without a word")
        }
        for (name, body) in bodies(shown, failed: false) {
            #expect(Self.failures(in: body).isEmpty, "\(name) says a failure that was none")
        }
        for (name, body) in bodies([], failed: true) {
            let said = Self.failures(in: body)
            #expect(said.count == 1 && !said.contains(where: Self.isLine), "\(name) without titles is not the failed page")
        }
    }

    /// The last tile asks for more once it appears, so the page goes on by itself.
    @Test("a Gutenberg shelf on whose page one topic failed shows the books that came, does not end there and asks the same page again")
    func aPartialPageIsAskedAgain() async throws {
        let own = try OwnStockService()
        defer { own.remove() }
        AppStorageKeys.store.set(true, forKey: ExternalSources.gutenberg.storageKey)
        let key = try #require(CatalogGenreAxis.librivoxShelves.map(\.key).first { CatalogGenreAxis.subjects(forShelf: $0).count > 2 })
        let failing = CatalogGenreAxis.subjects(forShelf: key)[0]
        let pages = Mutex<[Int]>([])
        let page = CatalogShelfPage(source: .gutenberg, shelfKey: key, playerCoordinator: Self.coordinator(),
                                    stockService: own.service, askTopic: { topic, page in
            if topic == failing {
                let asked = pages.withLock { $0.append(page); return $0.count }
                if asked == 1 { throw W.offline }
                return ([], nil)
            }
            let book = GutenbergClient.Book(id: 900_001, title: "Work", authors: nil, languages: ["en"],
                                            formats: ["audio/mpeg": "https://www.gutenberg.org/files/900001/mp3/900001-01.mp3",
                                                      "image/jpeg": "https://www.gutenberg.org/cache/epub/900001/pg900001.cover.medium.jpg"],
                                            subjects: nil)
            return (page == 1 ? [book] : [], nil)
        })
        let shown = ViewWindow(NavigationStack { page }, size: CGSize(width: 390, height: 800))
        defer { shown.close() }
        await eventually("the topic that failed is asked again") { pages.withLock { $0.count } > 1 }
        #expect(pages.withLock { Array($0.prefix(2)) } == [1, 1], "the books of the failed topic are passed over")
    }

    // MARK: A source that is off, and measures that follow the text size

    @Test("a title whose source is switched off says so and offers no retry; any other failure keeps its retry")
    func aSourceThatIsOffOffersNoRetry() throws {
        let sentence = try #require(FreeCatalog.SourceSwitchedOff().errorDescription)
        func problem(off: Bool) throws -> Any {
            let page = ArchiveSeriesPage(itemId: "jam:1", flavor: .album, playerCoordinator: Self.coordinator(), failed: true, sourceIsOff: off)
            return try #require(ViewParts.parts(of: TitleProblem.self, in: page.listProblem).first).body
        }
        func says(_ view: Any) -> Bool { ViewParts.words(in: view).contains(sentence) }
        let off = try problem(off: true), failed = try problem(off: false)
        #expect(Self.failures(in: off).isEmpty, "a retry is promised that cannot work")
        #expect(says(off), "the page does not say that the source is off")
        #expect(Self.failures(in: failed).count == 1, "a failure lost its retry")
        #expect(!says(failed))
    }

    @Test("the page of an album or a song whose source is switched off says so and offers no retry")
    func theAlbumPageOfASourceThatIsOffOffersNoRetry() throws {
        let page = try #require(ViewParts.parts(of: EmptyStateView<SourcesLink>.self, in: MusicAlbumView.sourceOffPage.body).first,
                                "the page offers something else than the way to the switch")
        let sentence = try #require(FreeCatalog.SourceSwitchedOff().errorDescription)
        #expect(page.description.map(ViewParts.words(of:)) == sentence)
        #expect(ViewParts.words(of: page.title) == ViewParts.words(of: Text("No tracks")), "nobody was asked, and the page says that something failed")
    }

    @Test("an album whose songs come late does not take the place of what was asked for meanwhile")
    func aLateAlbumLeavesTheNewerWish() async {
        let coordinator = Self.coordinator()
        var played: [[String]] = []
        func tap(askedMeanwhile: Bool) async {
            await ArchiveSeriesPage.playAlbum(songs: {
                if askedMeanwhile { _ = coordinator.askToStart() }
                return [Self.item("arch:a#0")]
            }, on: coordinator) { played.append($0.map(\.id)) }
        }
        await tap(askedMeanwhile: false)
        #expect(played == [["arch:a#0"]], "a tap nothing came after plays nothing")
        await tap(askedMeanwhile: true)
        #expect(played.count == 1, "the late album took the place of the newer wish")
    }

    @Test("the ring of a download grows with the text size and stays inside its control")
    func theDownloadRingFollowsTheTextSize() {
        func side(_ size: DynamicTypeSize) -> CGFloat {
            UIHostingController(rootView: DownloadRing(fraction: 0.4).environment(\.dynamicTypeSize, size))
                .sizeThatFits(in: CGSize(width: 340, height: 340)).height
        }
        #expect(abs(side(.large) - 22) < 1, "the precondition: the ring at the standard size")
        #expect(side(.accessibility3) > side(.large), "the ring keeps its size at AX3")
        #expect(side(.accessibility5) <= CoverBadge.detailControl, "the ring outgrows its control")
    }

    // MARK: Old records

    @Test("the popular row of the old records waits only while it is asked")
    func thePopularRowOfTheOldRecordsEnds() throws {
        let popular = ArchiveMusicCatalog.shellacAll.key
        let shelf = try #require(ArchiveMusicCatalog.shellacShelves.first?.key)
        func waits(_ rows: [String: [Maer.LibraryItem]], failed: Bool, ended: Bool) -> Bool {
            let body = ShellacShelvesPage(playerCoordinator: Self.coordinator(), rows: rows, loadFailed: failed, passEnded: ended).body
            return !ViewParts.parts(of: ProgressView<EmptyView, EmptyView>.self, in: body).isEmpty
                || !ViewParts.parts(of: ShelfPlaceholderRow.self, in: body).isEmpty
        }
        #expect(waits([:], failed: false, ended: false), "the page does not say that it loads")
        #expect(!waits([popular: [], shelf: [Self.item("arch:a")]], failed: false, ended: true), "an empty answer turns on")
        #expect(!waits([shelf: [Self.item("arch:a")]], failed: true, ended: true), "a failed question turns on")
        #expect(!waits([:], failed: false, ended: true), "a source that is off turns on")

        #expect(ShellacShelvesPage.showsPopular(row: [Self.item("arch:a")], failed: true, passEnded: true), "titles are hidden")
        #expect(ShellacShelvesPage.showsPopular(row: nil, failed: false, passEnded: false))
        #expect(!ShellacShelvesPage.showsPopular(row: [], failed: false, passEnded: false), "an empty answer waits for the other shelves")
        #expect(!ShellacShelvesPage.showsPopular(row: nil, failed: true, passEnded: false))
    }

    @Test("the pass over the old records comes to its end when nothing is missing and when their source is off")
    func thePassOverTheOldRecordsEnds() async throws {
        let areas = ShellacShelvesPage.missing(in: [:]).map(\.key)
        let whole = Dictionary(uniqueKeysWithValues: areas.map { ($0, [Self.item("arch:\($0)")]) })
        let complete = await ShellacShelvesPage(playerCoordinator: Self.coordinator(), rows: whole).askShelves()
        #expect(complete, "a page with every shelf waits on")
        AppStorageKeys.store.set(false, forKey: ExternalSources.internetArchive.storageKey)
        try #require(!ExternalSources.isAllowed(ExternalSources.internetArchive))
        let off = await ShellacShelvesPage(playerCoordinator: Self.coordinator()).askShelves()
        #expect(off, "a page whose source is off waits for an answer nobody asked for")
    }

    @Test("the failed row of old records can be asked again")
    func theOldRecordsRowAsksAgain() async throws {
        let asked = Mutex(0)
        let row = ShellacSection(playerCoordinator: Self.coordinator(), failed: true, popular: { _, _ in
            asked.withLock { $0 += 1 }
            return []
        })
        try #require(Self.failures(in: row.rowContent).first, "the failed row offers no way back").retry()
        await eventually("the button asks again") { asked.withLock { $0 } == 1 }
        #expect(Self.failures(in: ShellacSection(playerCoordinator: Self.coordinator()).rowContent).isEmpty)
    }

    // MARK: The radio play charts

    private static func show(_ name: String) -> PodcastSearchResult {
        PodcastSearchResult(title: name, author: nil, artworkURL: nil, feedURL: "https://example.org/\(name)")
    }

    @Test("a change of genre clears the row, and the answer of the genre before changes nothing")
    func aLateAnswerOfAnotherGenreIsDropped() {
        var row = ChartsRow()
        let first = row.begin(chip: "a")
        row.take(.value([Self.show("a")]), run: first)
        #expect(row.shows.map(\.title) == ["a"] && row.step == .ready)

        let left = row.begin(chip: "b")
        #expect(row.shows.isEmpty && row.step == .loading, "the shows of one genre stand under the name of another")
        let now = row.begin(chip: "c")
        row.take(.cancelled, run: left)
        #expect(row.step == .loading, "a cancelled load ended the load that runs")
        row.take(.value([Self.show("b")]), run: left)
        #expect(row.shows.isEmpty, "a late answer fills the row of another genre")
        row.take(.failed(reason: "late"), run: left)
        #expect(row.step == .loading, "a late failure ended the load that runs")
        row.take(.value([]), run: now)
        #expect(row.step == .empty)

        // The same genre asked again keeps what it shows until the answer.
        let again = row.begin(chip: "c")
        row.take(.value([Self.show("c")]), run: again)
        _ = row.begin(chip: "c")
        #expect(row.shows.map(\.title) == ["c"], "a refresh empties the row")

        let hidden = row.begin(chip: "d")
        row.clear()
        row.take(.value([Self.show("d")]), run: hidden)
        #expect(row.shows.isEmpty, "a hidden row was filled")
    }

    private static func failedCharts() -> ChartsRow {
        var row = ChartsRow()
        let run = row.begin(chip: CatalogGenreAxis.hoerspielChips[0].key)
        row.take(.failed(reason: "witness"), run: run)
        return row
    }

    @Test("charts that failed offer to be asked again, and the returning network asks them; charts that stand are left alone")
    func failedChartsAreAskedAgain() async throws {
        let asked = Mutex(0)
        func page(_ charts: ChartsRow) -> FreeAudiobooksPage {
            FreeAudiobooksPage(playerCoordinator: Self.coordinator(), store: FreeCatalogStore(online: { false }), charts: charts,
                               chartPool: { _ in
                                   asked.withLock { $0 += 1 }
                                   return .value([])
                               })
        }
        await page(Self.failedCharts()).connectionReturned()
        #expect(asked.withLock { $0 } == 1, "the network is back and the charts stay failed")

        var filled = ChartsRow()
        let run = filled.begin(chip: "a")
        filled.take(.value([Self.show("a")]), run: run)
        await page(filled).connectionReturned()
        #expect(asked.withLock { $0 } == 1, "charts that stand were asked again")
        #expect(Self.failures(in: page(filled).chartsContent).isEmpty)

        let retry = try #require(Self.failures(in: page(Self.failedCharts()).chartsContent).first, "the failed charts offer no way back")
        retry.retry()
        await eventually("the button asks again") { asked.withLock { $0 } == 2 }
    }

    // MARK: The mixed row, the languages, the sentence of a failed list

    @Test("Start's mixed row keeps its order for the session, and the next session puts what was shown last")
    func theMixedRowHoldsItsOrder() {
        func lane(_ name: String) -> [Maer.LibraryItem] { (1...8).map { Self.item("\(name)-\($0)") } }
        var rows = CatalogSourceLoader.SourceRows()
        rows.oldTimeRadio = lane("arch:otr")
        rows.librivoxPopular = lane("arch:lv")
        rows.archiveBooks = lane("arch:ia")
        rows.gutenberg = lane("gut:book")
        func draw(_ round: CatalogMix.Round) -> [String] { CatalogMix.tiles(for: .home, rows: rows, in: round).map(\.id) }

        let session = CatalogMix.Round()
        let first = draw(session)
        #expect(AppStorageKeys.stringArray(AppStorageKeys.catalogMixLastShown) == first, "the precondition: the full row is written down")
        #expect(draw(session) == first, "the tiles jump at the next drawing")
        #expect(draw(session) == first)

        func books(_ ids: [String]) -> Set<String> { Set(ids.filter { !$0.hasPrefix("feed:") && !$0.contains("arch:otr") }) }
        let next = draw(CatalogMix.Round())
        #expect(!books(first).isEmpty && books(next).isDisjoint(with: books(first)), "the next session deals the same books")
    }

    @Test("the device's language and what was chosen at the opening stay on the list after they are taken off")
    func aLanguageTakenOffStaysOnTheList() {
        let listed = SuggestionLanguagesView.choices(selected: ["de"], stood: ["de", "eu"], device: "tr")
        #expect(listed == SuggestionLanguages.choosable + ["tr", "eu"])
        #expect(SuggestionLanguagesView.choices(selected: ["de"], stood: ["de"], device: "de") == SuggestionLanguages.choosable,
                "a listed language stands twice")
        #expect(SuggestionLanguagesView.choices(selected: ["de"], stood: [], device: nil) == SuggestionLanguages.choosable)

        AppStorageKeys.set(["de"], for: AppStorageKeys.suggestionLanguages)
        let drawn = ViewParts.drawn(in: SuggestionLanguagesView(device: "tr").body) { ($0 as? any ForEachCells)?.cellData as? [String] }
        #expect(drawn == [SuggestionLanguages.choosable + ["tr"]], "the page does not list the device's language")
    }

    @Test("the failed list of a series says why in one sentence more, its code bracketed once")
    func theFailedListBracketsOnlyTheCode() {
        let reason = ErrorSentence.noAnswer(code: -1001)
        let said = ArchiveSeriesPage.listProblemSentence(reason: reason)
        #expect(said == String(localized: "Could not load the episode list.") + " " + reason)
        #expect(said.filter { $0 == "(" }.count == 1 && said.hasSuffix("(-1001)"), "\(said)")
        #expect(ArchiveSeriesPage.listProblemSentence(reason: "") == String(localized: "Could not load the episode list."))
    }
}
#endif
