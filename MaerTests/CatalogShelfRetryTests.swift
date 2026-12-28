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

/// A source whose first question is held and does not end when it is
/// cancelled, as an answer on its way back; every later one fails.
nonisolated final class HeldFirstQuestion: Sendable {
    private let state = Mutex((asked: 0, cancelled: false))
    private let gate = AsyncStream.makeStream(of: Void.self)

    var asked: Int { state.withLock { $0.asked } }
    var isCancelled: Bool { state.withLock { $0.cancelled } }
    func release() { gate.continuation.finish() }

    var ask: CatalogShelfSource.PageAsk {
        { [self] _, _, _ in
            let isFirst = state.withLock { $0.asked += 1; return $0.asked == 1 }
            guard isFirst else { throw URLError(.notConnectedToInternet) }
            let held = Task { for await _ in gate.stream {} }
            await withTaskCancellationHandler { await held.value } onCancel: { state.withLock { $0.cancelled = true } }
            throw CancellationError()
        }
    }

    /// The page asks, its switch goes off and on again, and only then the
    /// cancelled load ends.
    @MainActor func offAndOnAgain(_ source: ExternalSource, page: some View) async {
        let store = AppStorageKeys.store
        let shown = ViewWindow(NavigationStack { page }, size: CGSize(width: 390, height: 800))
        defer { shown.close() }
        defer { release() }
        guard await eventually("the page asks", { self.asked == 1 }) else { return }
        store.set(false, forKey: source.storageKey)
        guard await eventually("the switch cancels the load", { self.isCancelled }) else { return }
        store.set(true, forKey: source.storageKey)
        for _ in 0..<50 { await Task.yield() }
        release()
        await eventually("the page asks again once the cancelled load has ended") { self.asked > 1 }
    }
}

/// Genre shelves that could not be asked are said on their page, and
/// "Retry" asks them again.
@MainActor
@Suite(.ownStores)
struct CatalogShelfRetryTests {
    /// Counts the questions and fails each of them, so nothing is kept.
    private nonisolated final class Archive: Sendable {
        private let count = Mutex(0)
        var asked: Int { count.withLock { $0 } }
        var ask: CatalogShelfSource.PageAsk {
            { [self] _, _, _ in
                count.withLock { $0 += 1 }
                throw URLError(.notConnectedToInternet)
            }
        }
    }

    private static let title = Maer.LibraryItem(id: "lv:a", media: nil, addedAt: nil)

    /// A music area of the case's own, so no kept stock answers for it.
    private func musicPage(_ archive: Archive, arrived: [String] = [], failed: [String]) -> ArchiveMusicPage {
        let area = ArchiveMusicArea(key: "witness-\(UUID().uuidString)", query: "q", title: "Area", headerNote: "",
                                    placeholderSystemImage: "music.note", hasGenreShelves: true)
        var stock: [String: (items: [Maer.LibraryItem], total: Int?)] = [:]
        for key in arrived { stock[key] = (items: [Self.title], total: nil) }
        var failures: [String: String] = [:]
        for key in failed { failures[key] = "offline" }
        return ArchiveMusicPage(area: area, playerCoordinator: CoordinatorRig.make(provider: MockProvider()), ask: archive.ask,
                                items: [Self.title], shelfStock: stock, shelvesLoaded: true, shelfFailures: failures)
    }

    @Test("a music page of the archive whose shelves all failed says so, and Retry asks them again")
    func theMusicPageSaysItAndAsksAgain() async throws {
        let archive = Archive()
        let page = musicPage(archive, failed: CatalogGenreAxis.musicShelves.map(\.key))
        let line = try #require(ViewParts.parts(of: ShelvesFailedLine.self, in: page.body).first,
                                "the shelves are missing without a word")
        line.retry()
        await eventually("Retry asks the shelves") { archive.asked > 0 }
    }

    @Test("a music page with a shelf that came beside one that failed says so, one with none that failed says nothing")
    func theMusicPageSaysAPartToo() throws {
        let keys = CatalogGenreAxis.musicShelves.map(\.key)
        try #require(keys.count > 1)
        let partly = musicPage(Archive(), arrived: [keys[0]], failed: [keys[1]])
        #expect(ViewParts.parts(of: ShelvesFailedLine.self, in: partly.body).map(\.someArrived) == [true], "the missing shelf is not named")
        #expect(ViewParts.parts(of: ShelvesFailedLine.self, in: musicPage(Archive(), failed: []).body).isEmpty)
    }

    @Test("Retry under the failed shelves of a source page asks them again")
    func theSourcePageAsksAgain() async throws {
        let archive = Archive()
        let store = FreeCatalogStore(online: { false })
        let page = CatalogSourcePage(source: .librivox, playerCoordinator: CoordinatorRig.make(provider: MockProvider()), store: store,
                                     ask: archive.ask, shelvesLoaded: true, shelfFailures: ["fiction": "offline"])
        let line = try #require(ViewParts.parts(of: ShelvesFailedLine.self, in: page.catalogGrid).first,
                                "the precondition: the page says its shelves failed")
        line.retry()
        await eventually("Retry asks the shelves") { archive.asked > 0 }
    }

    /// The page stays open in its tab while the switch goes off in the
    /// settings, and opens its shelves again when the person comes back.
    @Test("a source page left open asks no shelf once its source is switched off", arguments: [true, false])
    func theSourcePageKeepsToTheSwitch(isOn: Bool) async {
        AppStorageKeys.store.set(isOn, forKey: ExternalSources.librivox.storageKey)
        let archive = Archive()
        let store = FreeCatalogStore(online: { false })
        let page = CatalogSourcePage(source: .librivox, playerCoordinator: CoordinatorRig.make(provider: MockProvider()), store: store,
                                     ask: archive.ask)
        await page.loadShelves(by: "open")
        #expect((archive.asked > 0) == isOn, "asked \(archive.asked) shelves with the source \(isOn ? "on" : "off")")
    }

    // MARK: The music pages of a source that is off

    /// The music pages that stay open while the switch of their source goes off.
    enum MusicPage: CaseIterable {
        case jamendo, jamendoShelf, musopen
        var source: ExternalSource { self == .musopen ? ExternalSources.musopen : ExternalSources.jamendo }
    }

    /// The page with its titles and what its load asks; `asked` counts the
    /// questions that reach the source.
    private func musicPage(_ kind: MusicPage, holding items: [Maer.LibraryItem] = [], asked: Archive,
                           held: HeldFirstQuestion? = nil) -> (body: Any, view: AnyView, load: () async -> Void) {
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        var clients = CatalogClients.live
        let ask = held?.ask ?? asked.ask
        clients.jamendo.popularTracks = { _, _, _, _ in
            _ = try await ask("", 1, 1)
            return []
        }
        clients.musopen = MusopenSeam(row: { _, _ in MusopenCatalog.Page() }, next: { cursor in
            _ = try await ask("", 1, 1)
            return (MusopenCatalog.Page(), cursor)
        })
        switch kind {
        case .jamendo:
            let page = FreeJamendoPage(playerCoordinator: coordinator, clients: clients, items: items)
            return (page.body, AnyView(page), { await page.loadAll() })
        case .jamendoShelf:
            // With a filter chosen the empty page would speak of the filter.
            let page = JamendoShelfPage(shelfKey: CatalogGenreAxis.musicShelves.first?.key ?? "", playerCoordinator: coordinator,
                                        clients: clients, items: items, filter: JamendoFilter(instrumentalOnly: true))
            return (page.body, AnyView(page), { await page.load() })
        case .musopen:
            var reading = MusopenPageReading()
            reading.items = items
            let page = MusopenPage(playerCoordinator: coordinator, clients: clients, reading: reading)
            return (page.body, AnyView(page), { await page.readAll() })
        }
    }

    @Test("a music page without titles says that its source is off, and asks it nothing", arguments: MusicPage.allCases, [true, false])
    func theMusicPageKeepsToTheSwitch(_ kind: MusicPage, isOn: Bool) async {
        // The catalog of Musopen counts as read after a full reading.
        let before = MusopenLoader.musopenReadToEnd
        defer { MusopenLoader.musopenReadToEnd = before }
        AppStorageKeys.store.set(isOn, forKey: kind.source.storageKey)
        let archive = Archive()
        let page = musicPage(kind, asked: archive)
        #expect(ViewParts.parts(of: SourceOffPage.self, in: page.body).isEmpty == isOn,
                "the page says the wrong thing with the source \(isOn ? "on" : "off")")
        if !isOn {
            #expect(ViewParts.parts(of: LoadFailedView.self, in: page.body).isEmpty, "the page speaks of an answer it never asked for")
            #expect(ViewParts.parts(of: ProgressView<EmptyView, EmptyView>.self, in: page.body).isEmpty, "the page waits for a source that is off")
            #expect(ViewParts.parts(of: EmptyStateView<Button<Text>>.self, in: page.body).isEmpty, "the filter is blamed for the switch")
        }
        await page.load()
        #expect((archive.asked > 0) == isOn, "asked \(archive.asked) times with the source \(isOn ? "on" : "off")")
    }

    /// The settings lie over the page: it does not appear again when they close.
    @Test("an open music page whose source is switched on again loads without appearing anew", arguments: MusicPage.allCases)
    func theOpenPageHearsTheSwitch(_ kind: MusicPage) async {
        let before = MusopenLoader.musopenReadToEnd
        defer { MusopenLoader.musopenReadToEnd = before }
        let store = AppStorageKeys.store
        store.set(false, forKey: kind.source.storageKey)
        let archive = Archive()
        // Made here: the page takes the settings of the case when it is made.
        let page = musicPage(kind, asked: archive).view
        let shown = ViewWindow(NavigationStack { page }, size: CGSize(width: 390, height: 800))
        defer { shown.close() }
        for _ in 0..<50 { await Task.yield() }
        #expect(archive.asked == 0, "the precondition: a page whose source is off asks nothing")
        store.set(true, forKey: kind.source.storageKey)
        await eventually("the page asks once its source is on again") { archive.asked > 0 }
    }

    @Test("a music page whose switch goes off and on again before the cancelled load has ended loads anew", arguments: MusicPage.allCases)
    func theMusicPageLoadsAfterTheCancelledLoad(_ kind: MusicPage) async {
        let before = MusopenLoader.musopenReadToEnd
        defer { MusopenLoader.musopenReadToEnd = before }
        AppStorageKeys.store.set(true, forKey: kind.source.storageKey)
        let held = HeldFirstQuestion()
        await held.offAndOnAgain(kind.source, page: musicPage(kind, asked: Archive(), held: held).view)
    }

    @Test("a music page whose source is off keeps the titles it holds and says why no more come",
          arguments: MusicPage.allCases, [true, false])
    func theMusicPageKeepsItsTitles(_ kind: MusicPage, isOn: Bool) throws {
        AppStorageKeys.store.set(isOn, forKey: kind.source.storageKey)
        let page = musicPage(kind, holding: [Self.title], asked: Archive())
        #expect(ViewParts.parts(of: SourceOffPage.self, in: page.body).isEmpty, "the switch took the titles off the page")
        let sentence = try #require(FreeCatalog.SourceSwitchedOff().errorDescription)
        #expect(ViewParts.words(in: page.body).contains(sentence) != isOn,
                "the line under the titles is wrong with the source \(isOn ? "on" : "off")")
    }

    @Test("the page of a source that is off says the one sentence and offers the way to its switch, no retry")
    func theSourceOffPageSaysIt() throws {
        let body = SourceOffPage(title: Text(verbatim: "Musopen"), systemImage: "music.note").body
        let said = try #require(ViewParts.parts(of: EmptyStateView<SourcesLink>.self, in: body).first, "the page offers something else")
        let sentence = try #require(FreeCatalog.SourceSwitchedOff().errorDescription)
        #expect(said.description.map(ViewParts.words(of:)) == sentence)
    }

    @Test("a source page says a failed shelf or decade beside those that came", arguments: [true, false])
    func theSourcePageSaysAPart(aShelfCame: Bool) {
        let one = (items: [Self.title], total: Int?.none)
        let page = CatalogSourcePage(source: .oldTimeRadio, playerCoordinator: CoordinatorRig.make(provider: MockProvider()),
                                     store: FreeCatalogStore(online: { false }),
                                     shelfStock: aShelfCame ? [CatalogGenreAxis.pageShelves(of: .oldTimeRadio).first?.key ?? "": one] : [:],
                                     shelvesLoaded: true, shelfFailures: ["1940s": "offline"],
                                     decadeStock: aShelfCame ? [:] : [CatalogGenreAxis.decadeShelves.first?.key ?? "": one])
        #expect(ViewParts.parts(of: ShelvesFailedLine.self, in: page.catalogGrid).map(\.someArrived) == [true])
    }

    @Test("a pass is due until one is booked, and again while one of its shelves failed", arguments: [
        (booked: false, failed: 0, due: true), (booked: false, failed: 2, due: true),
        (booked: true, failed: 0, due: false), (booked: true, failed: 2, due: true),
    ])
    func whenAPassIsDue(booked: Bool, failed: Int, due: Bool) {
        #expect(CatalogShelfSource.passIsDue(booked: booked, failed: failed) == due)
    }
}
#endif
