// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SwiftUI
@testable import Maer

/// The music works of Project Gutenberg (class M of the Library of
/// Congress) leave the audiobook surfaces and stand in the classical area;
/// the kind of the title stays as it is.
@MainActor
struct GutenbergMusicTests {
    static func entry(_ number: Int, music: Bool?, downloads: Int, authors: String? = nil) -> CatalogStockEntry {
        CatalogStockEntry(id: "gut:\(number)", title: "Work \(number)", creator: authors, subjects: ["Music"],
                          downloads: downloads, licenseurl: nil, year: nil, music: music)
    }

    static func stock(_ entries: [CatalogStockEntry]) -> CatalogStock {
        CatalogStock(surface: CatalogSource.gutenberg.rawValue, takenAt: Date().timeIntervalSince1970,
                     watermark: nil, entries: entries)
    }

    /// Runs `body` while the app knows exactly these works as music, and
    /// puts back what it knew. `body` does not suspend, so no other case
    /// sees it.
    static func knowing<T>(_ ids: Set<String>, _ body: () throws -> T) rethrows -> T {
        func tell(_ ids: Set<String>) {
            GutenbergMusic.note(stock(ids.map {
                CatalogStockEntry(id: $0, title: $0, creator: nil, subjects: [], downloads: nil, licenseurl: nil, year: nil, music: true)
            }))
        }
        let before = GutenbergMusic.known
        tell(ids)
        defer { tell(before) }
        return try body()
    }

    /// A service that holds this stock of Gutenberg, from no file.
    static func service(_ entries: [CatalogStockEntry], defaults: UserDefaults) async -> CatalogStockService {
        let stock = stock(entries)
        let service = CatalogStockService(fetch: CatalogStockRetryTests.FailingFetch(), onWiFi: { true }, retryDefaults: defaults,
                                          decode: { _ in CatalogStockStore.Reading(stock: stock, file: "present") },
                                          fileStands: { _ in true })
        // The load tells the app which works are music.
        let known = GutenbergMusic.known
        _ = await service.awaitStock(CatalogSource.gutenberg.rawValue)
        GutenbergMusic.note(Self.stock(known.map {
            CatalogStockEntry(id: $0, title: $0, creator: nil, subjects: [], downloads: nil, licenseurl: nil, year: nil, music: true)
        }))
        return service
    }

    static func provider(_ own: OwnFolder) -> FreeCatalogProvider {
        FreeCatalogProvider(ablage: Ablage(directory: own.url))
    }

    static func book(_ number: Int) -> GutenbergClient.Book {
        GutenbergClient.Book(id: number, title: "Work \(number)", authors: nil, languages: ["en"],
                             formats: ["audio/mpeg": "https://www.gutenberg.org/files/\(number)/\(number)-m/\(number)-m-001.mp3"], subjects: nil)
    }

    @Test("the rule: one class is exactly M")
    func rule() {
        #expect(GutenbergMusic.isMusic(loCC: "M"))
        #expect(GutenbergMusic.isMusic(loCC: " M "))
        #expect(GutenbergMusic.isMusic(loCC: "M; PS"))
        #expect(!GutenbergMusic.isMusic(loCC: "ML"))
        #expect(!GutenbergMusic.isMusic(loCC: "PR"))
        #expect(!GutenbergMusic.isMusic(loCC: ""))
        #expect(!GutenbergMusic.isMusic(loCC: nil))
    }

    @Test("the dump: the class is read, a music row is music and the others are not", .needsTheTests)
    func dump() throws {
        let csv = try String(contentsOf: SourceTree.root.appendingPathComponent("MaerTests/Fixtures/GutenbergDump/pg_catalog-excerpt.csv"),
                             encoding: .utf8)
        let entries = CatalogStockFetch.gutenbergEntries(fromCSV: csv)
        #expect(entries.first { $0.id == "gut:3002" }?.music == true)
        #expect(entries.first { $0.id == "gut:5884" }?.music == false)
    }

    @Test("a kept stock without the class still reads, and is due for a full fetch once")
    func oldStock() throws {
        let old = #"{"surface":"gutenberg","takenAt":\#(Date().timeIntervalSince1970),"entries":[{"id":"gut:1","title":"T","subjects":[]}]}"#
        let stock = try JSONDecoder().decode(CatalogStock.self, from: Data(old.utf8))
        #expect(stock.entries.first?.music == nil)
        #expect(GutenbergMusic.needsClass(stock))
        #expect(CatalogStockRules.needsRun(stock, isDump: true), "a stock without the class waits up to 30 days")
        let fresh = Self.stock([Self.entry(1, music: false, downloads: 1)])
        #expect(!CatalogStockRules.needsRun(fresh, isDump: true))
    }

    @Test("out: the audiobook surfaces of the stock and of gutendex leave the music works out")
    func out() throws {
        let stock = Self.stock([Self.entry(1, music: true, downloads: 9), Self.entry(2, music: false, downloads: 8),
                                Self.entry(3, music: nil, downloads: 7)])
        guard case .archive(let docs, _) = try #require(CatalogShelfSource.localBrowse(rows: 10, stock: stock, source: .gutenberg)) else {
            Issue.record("no answer"); return
        }
        #expect(docs.compactMap(\.identifier).sorted() == ["gut:2", "gut:3"])
        guard case .archive(let shelf, _) = try #require(CatalogShelfSource.localShelf(terms: ["Music"], shelf: "x", rows: 10, stock: stock)) else {
            Issue.record("no shelf"); return
        }
        #expect(!shelf.compactMap(\.identifier).contains("gut:1"))
        let own = try OwnFolder()
        defer { own.remove() }
        let provider = Self.provider(own)
        Self.knowing(["gut:1"]) {
            #expect(provider.remember(gutenberg: Self.book(1)) == nil, "a known music work came as an audiobook")
            #expect(provider.remember(gutenberg: Self.book(2)) != nil, "a book left the audiobooks")
        }
    }

    @Test("in: the classical lane holds only the music works, in popularity order")
    func lane() {
        let stock = Self.stock([Self.entry(1, music: true, downloads: 5), Self.entry(2, music: false, downloads: 99),
                                Self.entry(3, music: true, downloads: 50)])
        #expect(GutenbergMusic.lane(stock, rows: 10, on: Date(), classical: nil).map(\.id) == ["gut:3", "gut:1"])
    }

    @Test("the tile: the composer is the author, the performers are the narrators")
    func parts() throws {
        let liszt = GutenbergMusic.parts(authors: "Edison Concert Band; Liszt, Franz, 1811-1886 [Composer]")
        #expect(liszt == .init(composer: "Franz Liszt", performer: "Edison Concert Band"))
        let sousa = GutenbergMusic.parts(authors: "United States Marine Band [Performer]; Sousa, John Philip, 1854-1932 [Composer]")
        #expect(sousa == .init(composer: "John Philip Sousa", performer: "United States Marine Band"))
        let ian = GutenbergMusic.parts(authors: "Ian, Janis, 1951- [Performer]")
        #expect(ian == .init(composer: "Janis Ian", performer: nil))
        #expect(GutenbergMusic.parts(authors: nil) == .init(composer: nil, performer: nil))
        let own = try OwnFolder()
        defer { own.remove() }
        let item = Self.provider(own).remember(gutenbergMusic: Self.entry(10173, music: true, downloads: 1,
            authors: "Edison Concert Band; Liszt, Franz, 1811-1886 [Composer]"))
        #expect(item?.media?.metadata?.authorName == "Franz Liszt")
        #expect(item?.media?.metadata?.narratorName == "Edison Concert Band")
    }

    @Test("the kind stays: a Gutenberg title is a book for the player, Continue and history")
    func kindStays() {
        #expect(MediaFamily.booksTabMember("gut:10173", markedForm: nil))
        #expect(!MediaFamily.isMusicByForm("gut:10173", markedForm: nil))
    }

    @Test("the classical page carries the Gutenberg row")
    func theClassicalPage() {
        #expect(ViewParts.holds(ArchiveMusicPage.self, GutenbergMusicRow.self))
        #expect(!ViewParts.holds(ArchiveMusicShelfPage.self, GutenbergMusicRow.self), "the precondition: the type tells a page without the row")
    }

    @Test("the search finds a music work and says where it stands, a book carries the source alone")
    func theSearch() throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let results = Self.knowing(["gut:1"]) {
            GlobalSearchModel.gutenbergResults([Self.book(1), Self.book(2)], provider: Self.provider(own))
        }
        #expect(results.map(\.id) == ["gut:1", "gut:2"], "the search left a work out")
        #expect(results.map(\.sourceLabel) == ["Project Gutenberg · " + String(localized: "Classical"), "Project Gutenberg"])
    }

    @Test("all the music works, for the page behind the row, in popularity order")
    func all() {
        let stock = Self.stock([Self.entry(1, music: true, downloads: 5), Self.entry(2, music: false, downloads: 99),
                                Self.entry(3, music: true, downloads: 50), Self.entry(4, music: true, downloads: 7)])
        #expect(GutenbergMusic.all(stock, classical: nil).map(\.id) == ["gut:3", "gut:4", "gut:1"])
    }

    @Test("the row leads to the page of its own half and shows the sentence of the rights", arguments: [true, false])
    func rowLeadsToPage(classical: Bool) async throws {
        let own = OwnDefaults()
        defer { own.remove() }
        let row = GutenbergMusicRow(playerCoordinator: CoordinatorRig.make(provider: MockProvider()),
                                    stockService: await Self.service([], defaults: own.defaults), classical: classical)
        let drawn = row.row(of: [Maer.LibraryItem(id: "gut:1", media: nil, addedAt: nil)])
        #expect(ViewParts.parts(of: RowHeading<MusicRoute>.self, in: drawn).map(\.destination) == [.gutenbergMusic(classical: classical)])
        #expect(GutenbergMusic.rightsNotice.contains("Project Gutenberg"), "the sentence names no source")
        #expect(ViewParts.parts(of: String.self, in: drawn).contains(GutenbergMusic.rightsNotice), "the row says nothing about the rights")
    }

    @Test("the route opens the page of the half it names", arguments: [true, false])
    func theRouteOpensThePage(classical: Bool) {
        let page = MusicRoute.gutenbergMusic(classical: classical).page(playerCoordinator: CoordinatorRig.make(provider: MockProvider()))
        #expect(ViewParts.parts(of: GutenbergMusicPage.self, in: page).map(\.classical) == [classical])
    }

    @Test("the rule of art music: the 132 music works of the dump, 28 art music, each as measured", .needsTheSources)
    func artMusicVectors() throws {
        let url = SourceTree.root.appendingPathComponent("MaerTests/Fixtures/GutenbergMusic/art-music.json")
        let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let cases = try #require(object["faelle"] as? [[String: Any]])
        #expect(cases.count == 132)
        var art = 0
        for item in cases {
            let subjects = item["subjects"] as? [String] ?? []
            let authors = item["authors"] as? String
            let expected = item["kunstmusik"] as? Bool ?? false
            let rule = GutenbergMusic.isArtMusic(subjects: subjects, authors: authors)
            if rule { art += 1 }
            #expect(rule == expected, "\(item["id"] as? String ?? "?")")
        }
        #expect(art == 28)
    }

    @Test("the edges: a song of both lists is not art music; a composer before 1900 alone is; one after 1900 is not")
    func artMusicEdges() {
        #expect(!GutenbergMusic.isArtMusic(subjects: ["Operas", "Popular music"], authors: nil))
        #expect(GutenbergMusic.isArtMusic(subjects: ["Band music"], authors: "Band [Performer]; Liszt, Franz, 1811-1886 [Composer]"))
        #expect(!GutenbergMusic.isArtMusic(subjects: ["Band music"], authors: "Sousa, John Philip, 1854-1932 [Composer]"))
        #expect(GutenbergMusic.isArtMusic(subjects: ["Operas -- Excerpts"], authors: nil))
    }

    @Test("the classical row holds only art music, the row of the music page the rest")
    func twoRows() {
        let stock = Self.stock([
            CatalogStockEntry(id: "gut:1", title: "Aria", creator: nil, subjects: ["Operas"], downloads: 3, licenseurl: nil, year: nil, music: true),
            CatalogStockEntry(id: "gut:2", title: "Song", creator: nil, subjects: ["Popular music"], downloads: 9, licenseurl: nil, year: nil, music: true),
            CatalogStockEntry(id: "gut:3", title: "Book", creator: nil, subjects: ["Fiction"], downloads: 99, licenseurl: nil, year: nil, music: false)])
        #expect(GutenbergMusic.lane(stock, rows: 10, on: Date(), classical: true).map(\.id) == ["gut:1"])
        #expect(GutenbergMusic.lane(stock, rows: 10, on: Date(), classical: false).map(\.id) == ["gut:2"])
        #expect(GutenbergMusic.all(stock, classical: true).map(\.id) == ["gut:1"])
        #expect(GutenbergMusic.all(stock, classical: false).map(\.id) == ["gut:2"])
    }

    @Test("the Browse row of the music page takes in the Gutenberg works that are not art music; its lane belongs to the music", .ownStores)
    func musicPageRow() async throws {
        #expect(BrowseSection.gutenbergMusic.group == .music)
        #expect(BrowseSection.gutenbergMusic.sourceKeys == ["gutenberg"])
        try #require(AppStorageKeys.gutenbergSourceActive, "the precondition: the source is on, as it is by default")
        let own = OwnDefaults()
        defer { own.remove() }
        let service = await Self.service([
            CatalogStockEntry(id: "gut:900001", title: "Aria", creator: nil, subjects: ["Operas"], downloads: 3, licenseurl: nil, year: nil, music: true),
            CatalogStockEntry(id: "gut:900002", title: "Song", creator: nil, subjects: ["Popular music"], downloads: 9, licenseurl: nil, year: nil, music: true)],
            defaults: own.defaults)
        let view = MusicView(playerCoordinator: CoordinatorRig.make(provider: MockProvider()),
                             freeCatalogStore: FreeCatalogStore(online: { false }), stockService: service)
        let row = try #require(ViewParts.parts(of: BrowseRow.self, in: view.browseRow).first, "the music page draws no Browse row")
        #expect(row.tiles.map(\.id) == ["music:gut:900002"])
    }

    @Test("a Gutenberg shelf of the books counts what it shows, without the music works")
    func shelfTotal() throws {
        let stock = CatalogStock(surface: CatalogSource.gutenberg.rawValue, takenAt: Date().timeIntervalSince1970, watermark: nil,
                                 entries: [Self.entry(1, music: true, downloads: 9), Self.entry(2, music: false, downloads: 8),
                                           Self.entry(3, music: false, downloads: 7)])
        guard case .archive(let docs, let total) = try #require(CatalogShelfSource.localShelf(terms: ["Music"], shelf: "x", rows: 10, stock: stock)) else {
            Issue.record("no shelf"); return
        }
        #expect(docs.count == 2)
        #expect(total == 2, "the shelf counts the music works it leaves out: \(String(describing: total))")
    }

    @Test("the row and the page draw the one Gutenberg music tile, whose menu has details and Up Next and no download")
    func oneTileWithMenu() {
        #expect(ViewParts.mentions(type(of: Self.drawnRow()), GutenbergMusicTile.self), "the row draws another tile")
        #expect(ViewParts.holds(GutenbergMusicPage.self, GutenbergMusicTile.self), "the page draws another tile")
        #expect(ViewParts.holds(GutenbergMusicTile.self, FreeCatalogBookTile.self))
        #expect(ViewParts.holds(GutenbergMusicTile.self, CatalogDetailsButton.self), "the menu has no details")
        #expect(ViewParts.holds(GutenbergMusicTile.self, CatalogQueueButtons.self), "the menu has no Up Next")
        #expect(!ViewParts.holds(GutenbergMusicTile.self, MusicDownloadMenuItems.self), "a book by its kind offers the download of music")
        #expect(ViewParts.holds(MusopenItemTile.self, MusicDownloadMenuItems.self), "the precondition: the type tells a menu with the download")
    }

    private static func drawnRow() -> some View {
        GutenbergMusicRow(playerCoordinator: CoordinatorRig.make(provider: MockProvider()), stockService: CatalogStockService.shared).row(of: [])
    }

    @Test("the music page in its sections carries Musopen and the Gutenberg works that are not art music, in this order", .ownStores)
    func musicSections() async throws {
        let own = OwnDefaults()
        defer { own.remove() }
        let view = MusicView(playerCoordinator: CoordinatorRig.make(provider: MockProvider()),
                             freeCatalogStore: FreeCatalogStore(online: { false }),
                             stockService: await Self.service([], defaults: own.defaults))
        let sections = view.catalogSections
        #expect(ViewParts.parts(of: GutenbergMusicRow.self, in: sections).map(\.classical) == [false],
                "the music page shows no Gutenberg row of the rest in its sections")
        #expect(ViewParts.order(of: [GutenbergMusicRow.self, MusopenRow.self], in: sections) == ["MusopenRow", "GutenbergMusicRow"])
    }
}
#endif
