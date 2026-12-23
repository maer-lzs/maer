// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SwiftUI
@testable import Maer

/// Start's Browse row and its page: three shares mixed rank by rank, one
/// entry with three switches on the rows page, and a page holding every
/// foreign source but the radio catalog.
struct BrowseTests {
    @Test("Rank by rank, empty shares drop out, the limit holds")
    func rankByRank() {
        #expect(BrowseMix.interleave([["r1", "r2", "r3"], ["m1"], ["b1", "b2"]], limit: 10)
                == ["r1", "m1", "b1", "r2", "b2", "r3"])
        #expect(BrowseMix.interleave([[], ["m1", "m2"], []], limit: 10) == ["m1", "m2"])
        #expect(BrowseMix.interleave([["r1", "r2"], ["m1", "m2"]], limit: 3) == ["r1", "m1", "r2"])
        #expect(BrowseMix.interleave([[String]](), limit: 5).isEmpty)
        #expect(BrowseMix.columns(["a", "b", "c"]) == [["a", "b"], ["c"]])
    }

    private struct LaneTile: Identifiable, Equatable {
        let id: String
        let lane: Int
    }

    /// A title two lanes both carry stands once in the row, where it came
    /// first: two tiles with one identity confuse the row's layout.
    @Test("a tile two shares both carry stands once, where it came first")
    func aSharedTileStandsOnce() {
        let row = BrowseMix.interleave([[LaneTile(id: "x", lane: 0), LaneTile(id: "a", lane: 0)],
                                        [LaneTile(id: "x", lane: 1), LaneTile(id: "b", lane: 1)]], limit: 10)
        #expect(row == [LaneTile(id: "x", lane: 0), LaneTile(id: "a", lane: 0), LaneTile(id: "b", lane: 1)],
                "\(row.map(\.id))")
    }

    @Test("only a row with more than one kind draws the kind per tile")
    func onlyAMixedRowMarksKinds() {
        #expect(!BrowseMix.marksKinds([MediaType.music, .music, .music]), "a music row")
        #expect(!BrowseMix.marksKinds([MediaType.audiobooks, .audiobooks]), "a books row")
        #expect(!BrowseMix.marksKinds([MediaType.podcasts, nil, .podcasts]), "a tile of no known kind does not mix")
        #expect(!BrowseMix.marksKinds([MediaType?]()))
        #expect(BrowseMix.marksKinds([MediaType.podcasts, .music, .audiobooks]), "Start")
        #expect(BrowseMix.marksKinds([MediaType.music, .audiobooks]))
    }

    /// A page over a store of its own whose rows each hold one title named
    /// after the row, and lanes of its own. The switches of the sources
    /// stand as the app sets them.
    @MainActor private static func page(area: BrowseSection.Group? = nil) async -> BrowsePage {
        BrowsePage(freeCatalogStore: await store(), playerCoordinator: CoordinatorRig.make(provider: MockProvider()), area: area,
                   oldRecords: item("lva:oldRecords"),
                   charts: [PodcastSearchResult(title: "Chart", author: nil, artworkURL: nil, feedURL: "https://charts.test/feed")])
    }

    private static func item(_ id: String) -> [Maer.LibraryItem] { [Maer.LibraryItem(id: id, media: nil, addedAt: nil)] }

    /// A store whose rows each hold one title named after the row.
    /// `musicProblem`: the Jamendo row holds none and says this instead.
    @MainActor private static func store(musicProblem: String? = nil) async -> FreeCatalogStore {
        var rows = FreeCatalogLoader.Rows()
        rows.classical = item("lva:classical")
        rows.netlabels = item("lva:netlabels")
        rows.freeMusic = item("jam:jamendo")
        rows.musopen = item("mso:musopen")
        if let musicProblem {
            rows = FreeCatalogLoader.Rows()
            rows.freeMusicProblem = musicProblem
        }
        var sources = CatalogSourceLoader.SourceRows()
        sources.librivoxPopular = item("lv:librivox")
        sources.gutenberg = item("gut:gutenberg")
        sources.archiveBooks = item("lva:archiveBooks")
        sources.oldTimeRadio = item("lva:oldTimeRadio")
        let (loadedRows, loadedSources) = (rows, sources)
        let store = FreeCatalogStore(
            online: { true }, loadRows: { loadedRows },
            loadSources: { publish in
                publish?({ $0 = loadedSources })
                return loadedSources
            },
            enabledRows: { [.books, .classical, .netlabels, .freeMusic, .musopen] })
        await store.ensureLoaded()
        await store.ensureSourcesLoaded()
        await eventually("the store shows its rows") {
            (!store.storedRows.classical.isEmpty || store.storedRows.freeMusicProblem != nil)
                && !store.storedSourceRows.oldTimeRadio.isEmpty
        }
        return store
    }

    @Test("every tile of the row names its kind")
    func everyTileNamesItsKind() {
        #expect(BrowseTile.music(Maer.LibraryItem(id: "jam:7", media: nil, addedAt: nil)).kind == .music)
        #expect(BrowseTile.catalog(.item(Maer.LibraryItem(id: "lv:123", media: nil, addedAt: nil))).kind == .audiobooks)
        #expect(BrowseTile.recommendation(PodcastSearchResult(title: "S", author: nil, artworkURL: nil, feedURL: "f")).kind == .podcasts)
    }

    @Test("the row marks its tiles only where it mixes kinds")
    @MainActor func theRowAsksTheRule() {
        let music = BrowseTile.music(Maer.LibraryItem(id: "jam:7", media: nil, addedAt: nil))
        let more = BrowseTile.music(Maer.LibraryItem(id: "jam:8", media: nil, addedAt: nil))
        let book = BrowseTile.catalog(.item(Maer.LibraryItem(id: "lv:123", media: nil, addedAt: nil)))
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        func marks(_ tiles: [BrowseTile]) -> Bool {
            BrowseRow(tiles: tiles, reason: { _ in "" }, playerCoordinator: coordinator).marksKinds
        }
        #expect(!marks([music, more]), "a pure row marks its tiles")
        #expect(marks([music, book]), "a mixed row leaves its tiles without their kind")
    }

    @Test("the page splits its sections at the fold: the first half before it, the rest after it, in sequence")
    func thePageSplitsAtTheFold() {
        let all: (String) -> Bool = { _ in true }
        let music = BrowseSection.columns(BrowseSection.shown(in: .music, isAllowed: all))
        #expect(music.leading == [.classical, .netlabels, .oldRecords] && music.trailing == [.jamendo, .musopen, .gutenbergMusic])
        let three = BrowseSection.columns([.librivox, .gutenberg, .archiveBooks])
        #expect(three.leading == [.librivox, .gutenberg] && three.trailing == [.archiveBooks])
        let start = BrowseSection.columns(BrowseSection.allCases)
        #expect(start.leading + start.trailing == BrowseSection.allCases, "nothing lost, nothing twice")
        #expect(BrowseSection.columns([]).leading.isEmpty && BrowseSection.columns([]).trailing.isEmpty)
    }

    /// The areas of the page in a window of their own, beside a side column
    /// that reaches 60 points over the content. Each source is a block.
    @MainActor private static func areas(_ sections: [BrowseSection], size: CGSize) -> ViewWindow {
        ViewWindow(BrowseColumns(sections: sections) { _ in Color.clear.frame(width: 120, height: 150) }
            .environment(\.sideColumnReach, 60)
            .environment(\.verticalSizeClass, .regular), size: size)
    }

    @Test("the page stands in two columns in a wide window and in one in a narrow one, nothing lies over the fold")
    @MainActor func thePageLiesInTwoColumns() async throws {
        let wide = Self.areas(BrowseSection.allCases, size: CGSize(width: 1000, height: 700))
        defer { wide.close() }
        let halves = BrowseSection.columns(BrowseSection.allCases)
        func areas(_ sections: [BrowseSection]) -> Int { Set(sections.map(\.group)).count }
        guard await eventually("two columns with their rows", {
            wide.scrolls.map(\.rows.count) == [areas(halves.leading), areas(halves.trailing)]
        }) else { return }
        let (leading, trailing) = (wide.scrolls[0], wide.scrolls[1])
        #expect(leading.frame.maxX < 500 && trailing.frame.minX > 500, "a column lies over the fold")
        #expect(leading.rows.allSatisfy { $0.maxX <= leading.frame.maxX + 0.5 }, "a row of the leading column reaches over the fold")
        #expect(trailing.rows.allSatisfy { $0.maxX > trailing.frame.maxX + 50 },
                "the precondition: a row of the trailing column runs under the side column")

        let narrow = Self.areas(BrowseSection.allCases, size: CGSize(width: 390, height: 800))
        defer { narrow.close() }
        await eventually("one column with a row per area") { narrow.scrolls.map(\.rows.count) == [3] }
    }

    /// What the steps of a load noted, in order.
    @MainActor private final class Noted {
        var began: Set<String> = []
        var answered: [String] = []
    }

    /// No clock: every step answers only once all have begun, and the first
    /// one only after the others answered. Loads one after the other, or a
    /// lane that waits for another, never get there.
    @Test("the page loads its areas at the same time, and each comes with its own answer")
    @MainActor func theLoadsRunSideBySide() async {
        let noted = Noted()
        let others: Set<String> = ["recommendations", "charts"]
        func step(_ name: String, after earlier: Set<String> = []) -> BrowseLoad.Step {
            {
                noted.began.insert(name)
                await eventually("\(name): every load began and \(earlier.sorted()) answered") {
                    noted.began == others.union(["catalogs"]) && earlier.isSubset(of: noted.answered)
                }
                noted.answered.append(name)
            }
        }
        await BrowseLoad.together([step("catalogs", after: others), step("recommendations"), step("charts")])
        #expect(noted.answered.count == 3 && noted.answered.last == "catalogs", "\(noted.answered)")
        await BrowseLoad.together([])
    }

    @Test("a page loads what its sections need and it does not hold yet")
    func whatAPageLoads() {
        func wanted(_ sections: [BrowseSection], active: Bool = true, records: Bool = false,
                    charts: Bool = false, genre: Bool = true) -> [BrowseLoad.Lane] {
            BrowseLoad.wanted(sections, oldRecordsActive: active, holdsOldRecords: records, holdsCharts: charts, hasChartGenre: genre)
        }
        #expect(wanted(BrowseSection.allCases) == [.sources, .recommendations, .oldRecords, .charts])
        for section in [BrowseSection.librivox, .gutenberg, .archiveBooks, .oldTimeRadio] {
            #expect(wanted([section]) == [.sources], "\(section.rawValue)")
        }
        #expect(wanted([.oldRecords], active: false).isEmpty, "the old records are switched off")
        #expect(wanted([.oldRecords], records: true).isEmpty, "the page holds the old records")
        #expect(wanted([.charts], charts: true).isEmpty, "the page holds the charts")
        #expect(wanted([.charts], genre: false).isEmpty, "there is no genre to ask")
        #expect(wanted([.jamendo, .musopen, .publicFeeds]).isEmpty)
        #expect(wanted([]).isEmpty)
    }

    /// That the page starts them together holds
    /// `CatalogPassageFenceTests/theBrowsePageLoadsTogether`.
    @Test("the Browse page hands the loads of its area to the simultaneous loading", .ownStores)
    @MainActor func thePageLoadsItsSectionsTogether() async {
        let store = FreeCatalogStore(online: { false })
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        func wanted(_ area: BrowseSection.Group?) -> [BrowseLoad.Lane] {
            BrowsePage(freeCatalogStore: store, playerCoordinator: coordinator, area: area).wanted
        }
        #expect(wanted(.books) == [.sources])
        #expect(wanted(.music) == [.oldRecords])
        #expect(wanted(.podcasts) == [.recommendations, .charts])
        #expect(wanted(nil) == [.sources, .recommendations, .oldRecords, .charts])
        // What the page holds it does not load again.
        #expect(await Self.page().wanted == [.sources, .recommendations])
    }

    @Test("a switched-on, empty share names its reason, a switched-off one does not")
    func aDroppedShareSaysWhy() {
        #expect(BrowseMix.dropReason(.music, enabled: true, isEmpty: true, failure: "Jamendo: 429") == "music: Jamendo: 429")
        #expect(BrowseMix.dropReason(.books, enabled: true, isEmpty: true, failure: nil) == "books: no tiles")
        #expect(BrowseMix.dropReason(.music, enabled: false, isEmpty: true, failure: "x") == nil)
        #expect(BrowseMix.dropReason(.recommended, enabled: true, isEmpty: false, failure: nil) == nil)
    }

    @Test("the page holds every source except the radio catalog")
    func thePageHoldsEverySourceButRadio() {
        let keys = Set(BrowseSection.allCases.flatMap(\.sourceKeys))
        for key in keys { #expect(ExternalSources.source(key: key) != nil, "\(key) is no source") }
        #expect(!keys.contains("radioBrowser"), "the radio catalog belongs to its tab")
        let browsed = ExternalSources.all.filter { $0.group == .catalogs }.map(\.key)
            + ["appleCatalog", "podcastIndex"]
        for key in browsed { #expect(keys.contains(key), "\(key) has no section") }
        // Every source off: the curated feeds still stand, nothing else.
        #expect(BrowseSection.shown(isAllowed: { _ in false }) == [.publicFeeds, .independentFeeds])
        #expect(BrowseSection.shown(isAllowed: { $0 == "jamendo" }).contains(.jamendo))
    }

    @Test("on the Rows page Browse is one line with three sub-switches that keep their keys")
    func browseIsOneEntryWithThreeSwitches() throws {
        let shares = AppRows.all.filter { $0.group == "home.browse" }
        #expect(shares.map(\.key) == ["home.recommendations", "home.discoverMusic", "home.discoverBooks"])
        #expect(shares.map(\.storageKey) == [AppStorageKeys.homeRecommendations,
                                             AppStorageKeys.rowHomeDiscoverMusicVisible,
                                             AppStorageKeys.rowHomeDiscoverBooksVisible],
                "a share lost its stored choice")
        #expect(AppRows.groupTitle("home.browse") != nil)
        #expect(AppRows.all.filter { $0.group != nil }.allSatisfy { AppRows.groupTitle($0.group!) != nil })
    }

    @Test("every tab has its area of the page, Radio and Start have none")
    func eachTabHasItsArea() {
        #expect(TabBrowse.area(for: .audiobooks) == .books)
        #expect(TabBrowse.area(for: .music) == .music)
        #expect(TabBrowse.area(for: .podcasts) == .podcasts)
        #expect(TabBrowse.area(for: .radio) == nil)
        #expect(TabBrowse.area(for: .home) == nil)
        let all: (String) -> Bool = { _ in true }
        #expect(BrowseSection.shown(in: .books, isAllowed: all) == [.librivox, .gutenberg, .archiveBooks, .oldTimeRadio])
        #expect(BrowseSection.shown(in: .music, isAllowed: all) == [.classical, .netlabels, .oldRecords, .jamendo, .musopen, .gutenbergMusic])
        #expect(BrowseSection.shown(in: .podcasts, isAllowed: all)
                == [.recommendations, .charts, .publicFeeds, .independentFeeds],
                "the feeds of broadcasters and studios are shows to subscribe to")
        #expect(BrowseSection.shown(in: nil, isAllowed: all) == BrowseSection.allCases)
        #expect(BrowseSection.shown(in: .books, isAllowed: { _ in false }).isEmpty)
    }

    @Test("without stock the sections of the area, with stock the one row; books and music count their server")
    func sectionsWithoutServerRowWithServer() {
        #expect(TabBrowse.form(hasStock: false) == .sections)
        #expect(TabBrowse.form(hasStock: true) == .row)
        func form(_ tab: MediaType, abs: Bool = false, music: Bool = false, podcasts: Bool = false) -> TabBrowse.Form {
            TabBrowse.form(hasStock: TabBrowse.hasStock(for: tab, absSignedIn: abs, musicServer: music,
                                                        absPodcasts: podcasts, podcastShows: 0))
        }
        #expect(form(.audiobooks) == .sections)
        #expect(form(.audiobooks, abs: true) == .row)
        #expect(form(.audiobooks, music: true, podcasts: true) == .sections, "another area's server does not count")
        #expect(form(.music) == .sections)
        #expect(form(.music, music: true) == .row)
        #expect(form(.music, abs: true) == .sections)
        #expect(form(.podcasts) == .sections)
        #expect(form(.podcasts, abs: true) == .sections, "an Audiobookshelf without a podcast library")
        #expect(form(.podcasts, podcasts: true) == .sections, "a podcast library without a session")
        #expect(form(.podcasts, abs: true, podcasts: true) == .row)
    }

    /// Start as it stands once its rows are computed, over a store of its
    /// own and some recommended shows.
    @MainActor private static func start(_ settings: HomeTabSettings = HomeTabSettings(), over store: FreeCatalogStore,
                                         shows: Int = 1) -> HomeView {
        HomeView(playerCoordinator: CoordinatorRig.make(provider: MockProvider()),
                 libraryViewModel: LibraryViewModel(provider: MockProvider(), database: OwnDatabase.make()),
                 settings: settings, freeCatalogStore: store,
                 discoverShown: (0..<shows).map {
                     PodcastSearchResult(title: "Show \($0)", author: nil, artworkURL: nil, feedURL: "https://shows.test/feed\($0)")
                 },
                 ready: true)
    }

    @Test("Start draws Browse from the three shares, a share switched off is missing, without any there is no Browse", .ownStores)
    @MainActor func startDrawsBrowse() async throws {
        let store = await Self.store()
        /// The kinds of the first tiles, and every kind that stands.
        func browse(_ settings: HomeTabSettings) -> StartBrowse? {
            let drawn = ViewParts.parts(of: StartBrowse.self, in: Self.start(settings, over: store).body)
            #expect(drawn.count < 2, "Browse stands twice")
            return drawn.first
        }
        func share(_ tile: BrowseTile) -> BrowseMix.Share {
            switch tile {
            case .recommendation: .recommended
            case .music: .music
            case .catalog: .books
            }
        }
        let whole = try #require(browse(HomeTabSettings()), "Start draws no Browse")
        #expect(whole.tiles.prefix(3).map(share) == [.books, .recommended, .music], "the shares do not mix rank by rank")
        let long = try #require(ViewParts.parts(of: StartBrowse.self, in: Self.start(over: store, shows: 40).body).first)
        #expect(long.tiles.count == RowPreview.limit * 2, "the row does not end at its limit")
        #expect(whole.dropReasons.isEmpty, "a share with tiles counts as dropped: \(whole.dropReasons)")
        let without: [(WritableKeyPath<HomeTabSettings, Bool>, BrowseMix.Share)] = [
            (\.recommendationsEnabled, .recommended), (\.discoverMusicRowVisible, .music), (\.discoverBooksRowVisible, .books),
        ]
        var none = HomeTabSettings()
        for (key, missing) in without {
            var settings = HomeTabSettings()
            settings[keyPath: key] = false
            none[keyPath: key] = false
            let shown = try #require(browse(settings), "one switch takes the whole row")
            #expect(Set(shown.tiles.map(share)) == Set(BrowseMix.Share.allCases).subtracting([missing]), "\(missing.rawValue)")
        }
        #expect(browse(none) == nil, "Browse stands with every share switched off")
    }

    @Test("a share of Start that stands empty is said in the log with its reason, and no row stands without tiles", .ownStores)
    @MainActor func aDroppedShareIsSaid() async throws {
        let problem = "witness-\(UUID().uuidString)"
        let store = await Self.store(musicProblem: problem)
        let browse = try #require(ViewParts.parts(of: StartBrowse.self, in: Self.start(over: store).body).first)
        #expect(browse.dropReasons == ["music: \(problem)"])
        #expect(ViewParts.parts(of: BrowseRow.self, in: browse.body).map { $0.tiles.map(\.id) } == [browse.tiles.map(\.id)])

        let began = Date()
        let silent = StartBrowse(tiles: [], dropReasons: browse.dropReasons, reason: { _ in "" },
                                 playerCoordinator: CoordinatorRig.make(provider: MockProvider()))
        #expect(ViewParts.parts(of: BrowseRow.self, in: silent.body).isEmpty, "an empty row stands")
        let shown = ViewWindow(silent, size: CGSize(width: 390, height: 600))
        defer { shown.close() }
        var lines: [String] = []
        // One read of the log took 22 s on iOS 18.6, late in a long run, and
        // holds the main thread the row writes its line on: the limit leaves
        // room for a second read.
        await eventually("the line of the dropped share", within: .seconds(90)) {
            do { lines = try AppLogLines.library(since: began, prefix: "BROWSE share dropped music: \(problem)") } catch {
                Issue.record("the log cannot be read: \(error)")
                return true
            }
            return !lines.isEmpty
        }
        #expect(lines.count == 1)
    }

    /// The type of Start's body names every view that stands in it in some
    /// state; the tiles of the catalogues stand inside Browse alone.
    @Test("no row of a catalogue stands on Start beside Browse")
    @MainActor func noRowBesideBrowse() {
        #expect(ViewParts.holds(HomeView.self, StartBrowse.self), "the precondition: the type names the views of Start")
        #expect(!ViewParts.holds(HomeView.self, BrowseRow.self))
        #expect(!ViewParts.holds(HomeView.self, RecommendationTile.self))
        #expect(!ViewParts.holds(HomeView.self, FreeCatalogBookTile.self))
        #expect(!ViewParts.holds(HomeView.self, CatalogMixTile.self))
        #expect(!ViewParts.holds(HomeView.self, CatalogMixRow.self), "the row of the podcast tab stands on Start")
    }

    @Test("the rows page draws the three shares of Browse under one title", .ownStores)
    @MainActor func theRowsPageTitlesTheShares() throws {
        let title = try #require(AppRows.groupTitle("home.browse"))
        let drawn = ViewParts.drawn(in: RowsSettingsView().body) { value in
            (value as? AppRow)?.key ?? ((value as? String) == title ? "title" : nil)
        }
        var expected = AppRow.Tab.allCases.flatMap { tab in AppRows.all.filter { $0.tab == tab }.map(\.key) }
        let first = try #require(expected.firstIndex(of: "home.recommendations"))
        #expect(Array(expected[first..<first + 3]) == ["home.recommendations", "home.discoverMusic", "home.discoverBooks"])
        expected.insert("title", at: first)
        #expect(drawn == expected)
    }

    /// Per section the surface its tile opens. A new section does not
    /// compile without one, and has to name it here.
    @Test("every source on Browse opens the surface its covers come from")
    @MainActor func everyHeadingLeadsWhereItsTilesComeFrom() {
        let surfaces: [BrowseSection: BrowseDestination] = [
            .recommendations: .podcasts(.recommendations), .charts: .podcasts(.charts),
            .classical: .music(.archiveMusic(ArchiveMusicCatalog.classical)),
            .netlabels: .music(.archiveMusic(ArchiveMusicCatalog.netlabels)),
            .oldRecords: .music(.shellacArea), .jamendo: .music(.freeJamendo), .musopen: .music(.musopen),
            .gutenbergMusic: .music(.gutenbergMusic(classical: false)),
            .librivox: .books(.source(.librivox)), .gutenberg: .books(.source(.gutenberg)),
            .archiveBooks: .books(.source(.archiveBooks)), .oldTimeRadio: .books(.source(.oldTimeRadio)),
            .publicFeeds: .books(.oerrCountries), .independentFeeds: .books(.source(.independents)),
        ]
        for section in BrowseSection.allCases {
            #expect(BrowseDestination.of(section) == surfaces[section], "\(section.rawValue) opens \(BrowseDestination.of(section))")
        }
    }

    /// The covers of a source come from its own store. The recommendations
    /// and the Gutenberg music read stores the page does not take from
    /// outside: the first is held by `CatalogPassageFenceTests/browseLeavesOwnShowsOut`,
    /// the second by its fill (`GutenbergMusicTests`).
    @Test("every source on Browse shows the tiles of its own store", .ownStores)
    @MainActor func everySourceShowsItsOwnTiles() async {
        let page = await Self.page()
        let own: [BrowseSection: [String]] = [
            .charts: ["rec:https://charts.test/feed"],
            .classical: ["music:lva:classical"], .netlabels: ["music:lva:netlabels"], .oldRecords: ["music:lva:oldRecords"],
            .jamendo: ["music:jam:jamendo"], .musopen: ["music:mso:musopen"],
            .librivox: [Maer.LibraryItem(id: "lv:librivox", media: nil, addedAt: nil)].map { BrowseTile.catalog(.item($0)).id },
            .gutenberg: [Maer.LibraryItem(id: "gut:gutenberg", media: nil, addedAt: nil)].map { BrowseTile.catalog(.item($0)).id },
            .archiveBooks: [Maer.LibraryItem(id: "lva:archiveBooks", media: nil, addedAt: nil)].map { BrowseTile.catalog(.item($0)).id },
            .oldTimeRadio: [Maer.LibraryItem(id: "lva:oldTimeRadio", media: nil, addedAt: nil)].map { BrowseTile.catalog(.item($0)).id },
        ]
        for (section, ids) in own { #expect(page.tiles(section).map(\.id) == ids, "\(section.rawValue)") }
        let languages = SuggestionLanguages.current()
        for (section, source) in [(BrowseSection.publicFeeds, CatalogSource.oerr), (.independentFeeds, .independents)] {
            let feeds = OERRLiveStore.feeds(for: source, languages: languages).map { BrowseTile.catalog(.feed($0)).id }
            #expect(page.tiles(section).map(\.id) == feeds, "\(section.rawValue)")
        }
        let open = Set(BrowseSection.allCases).subtracting(own.keys)
        #expect(open == [.recommendations, .gutenbergMusic, .publicFeeds, .independentFeeds], "a section without its tiles here: \(open)")
    }

    /// The loader asks per area and answers each into its own row.
    @Test("the classical and the netlabel row are filled from their own area")
    @MainActor func theMusicRowsComeFromTheirArea() async throws {
        let folder = try OwnFolder(), settings = OwnDefaults()
        defer { folder.remove(); settings.remove() }
        let provider = FreeCatalogProvider(ablage: Ablage(directory: folder.url))
        var clients = CatalogLoaderWitness.answering()
        clients.archive.popularMusic = { area, _, _ in
            [ArchivePopularDoc(identifier: "area-\(area.key)", title: ArchiveStringList(["T"]), creator: nil, downloads: 1,
                               runtime: nil, licenseurl: nil, year: nil, subject: nil, collection: ArchiveStringList(["etree"]))]
        }
        let asked = clients
        let rows = await FreeCatalogProvider.$testShared.withValue(provider) {
            await FreeCatalogLoader.load(using: asked, gates: CatalogLoaderWitness.allOn, dayStore: settings.defaults)
        }
        #expect(rows.classical.map(\.id) == [FreeCatalog.archivePrefix + "area-\(ArchiveMusicCatalog.classical.key)"])
        #expect(rows.netlabels.map(\.id) == [FreeCatalog.archivePrefix + "area-\(ArchiveMusicCatalog.netlabels.key)"])
    }
}
#endif
