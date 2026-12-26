// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A full list sets the books of the device's search to what is on offer,
/// on both ways of a load: over the stored library, the way of almost every
/// start, and over the libraries the server names. So does the quiet refresh.
@MainActor
@Suite(.serialized)
struct SpotlightAfterLoadTests {
    /// How often a load of this library asked the pass. The way of a load is
    /// chosen by a setting the model reads from the app's own; every key a
    /// load writes is put back.
    private func passes(stored: String?, failing: Bool = false) async -> Int {
        await Leftover.defaults([:], keeping: [AppStorageKeys.selectedLibraryId, AppStorageKeys.absSignedInServer,
                                               AppStorageKeys.absLastFullLoadServer, AppStorageKeys.absMoreThanOneServer]) {
            // No server: the load judges no book and writes no register.
            AppStorageKeys.set(nil, for: AppStorageKeys.absSignedInServer)
            AppStorageKeys.set(stored, for: AppStorageKeys.selectedLibraryId)
            let provider = MockProvider()
            provider.items = [CatalogDatabaseTests.item("li_after-load", title: "Alpha")]
            if failing { provider.failForLibraryIds = ["mock-lib"] }
            let model = LibraryViewModel(provider: provider, database: OwnDatabase.make())
            var passes = 0
            model.fullListLoaded = { passes += 1 }
            await model.loadLibrary()
            // may be nil: a load that failed asks nothing
            await model.searchAsk?.value
            #expect(model.entries.contains { $0.id == "li_after-load" } != failing, "the precondition: the load brought its list, or failed")
            return passes
        }
    }

    @Test("a full list sets the device's search once, over the stored library and over the ones the server names")
    func bothWaysSetTheSearch() async {
        #expect(await passes(stored: "mock-lib") == 1, "the fast way does not set the device's search")
        #expect(await passes(stored: nil) == 1, "the way over the server's libraries does not set it")
        #expect(await passes(stored: "gone") == 1, "a stored library that is gone sets it twice or never")
    }

    @Test("a load that failed sets nothing")
    func aFailedLoadSetsNothing() async {
        #expect(await passes(stored: "mock-lib", failing: true) == 0)
    }

    /// Holds a write of the rows until the case opens it.
    @MainActor
    private final class Gate {
        private var isOpen = false
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func pass() async {
            if !isOpen { await withCheckedContinuation { waiting.append($0) } }
        }

        func open() {
            isOpen = true
            for one in waiting { one.resume() }
            waiting = []
        }
    }

    /// Runs `body` with a library over rows of its own, without a server.
    private func library(_ body: @MainActor (LibraryViewModel, MockProvider, MaerDatabase) async throws -> Void) async throws {
        try await Leftover.defaults([:], keeping: [AppStorageKeys.selectedLibraryId, AppStorageKeys.absSignedInServer,
                                                   AppStorageKeys.absLastFullLoadServer, AppStorageKeys.absMoreThanOneServer]) {
            AppStorageKeys.set(nil, for: AppStorageKeys.absSignedInServer)
            AppStorageKeys.set("mock-lib", for: AppStorageKeys.selectedLibraryId)
            let (provider, database) = (MockProvider(), OwnDatabase.make())
            try await body(LibraryViewModel(provider: provider, database: database), provider, database)
        }
    }

    /// The app's pass over the rows of `database`, as the end of a load asks
    /// it. `run` waits for the last one asked.
    @available(iOS 27, *)
    @MainActor
    private final class Search {
        let books = SpotlightRecorder()
        private var last: Task<Void, Never>?
        private let stand: SpotlightIndex.Stand
        private let stock: BookStock

        init(over database: MaerDatabase) {
            stand = SpotlightIndex.Stand(books: books.index(), shows: SpotlightRecorder().index(naming: \.id))
            let owners = OutwardSamples.owners(["li_old": OutwardSamples.serverA, "li_new": OutwardSamples.serverA])
            stock = BookStock(rows: { try await LibraryRowStore(connection: try database.connection()) },
                              tags: { OutwardServerTag.tagOf(owners: owners, salt: OutwardSamples.saltA) })
        }

        func ask() {
            last = Task { @MainActor [stand, stock] in
                await SpotlightIndex.$ownStand.withValue(stand) {
                    await BookStock.$own.withValue(stock) { await SpotlightIndex.reconcile(signedIn: { true }) }
                }
            }
        }

        func run() async { await last?.value }
    }

    /// The write is held until the load is over, so a pass asked by the load
    /// itself reads the rows from before.
    @Test("the search is asked after the new list is written")
    @available(iOS 27, *)
    func theSearchFollowsTheWrite() async throws {
        try await library { model, provider, database in
            let (gate, search) = (Gate(), Search(over: database))
            model.testBeforeRowsWrite = { await gate.pass() }
            model.fullListLoaded = { search.ask() }
            provider.items = [CatalogDatabaseTests.item("li_new", title: "Neu")]
            await model.loadLibrary()
            // Nothing to wait for unless the pass was asked too early.
            await search.run()
            #expect(search.books.calls.isEmpty, "the search is set before the list is written: \(search.books.calls)")
            gate.open()
            // may be nil: what the search holds then says it
            await model.searchAsk?.value
            await model._testAwaitCacheWrite()
            await search.run()
            #expect(search.books.calls == ["remove", "add li_new"], "the new list is not in the search: \(search.books.calls)")
        }
    }

    @Test("a write that fails leaves the search as it was, and the next list that is written sets it")
    @available(iOS 27, *)
    func aFailedWriteLeavesTheSearch() async throws {
        try await library { model, provider, database in
            let search = Search(over: database)
            model.fullListLoaded = { search.ask() }
            func load() async {
                await model.loadLibrary()
                // may be nil: what the search holds then says it
                await model.searchAsk?.value
                await model._testAwaitCacheWrite()
                await search.run()
            }
            provider.items = [CatalogDatabaseTests.item("li_old", title: "Alt")]
            await load()
            // Asked once more: the precondition holds whenever the write landed.
            search.ask()
            await search.run()
            #expect(search.books.calls == ["remove", "add li_old"], "the precondition: \(search.books.calls)")

            provider.items = [CatalogDatabaseTests.item("li_new", title: "Neu")]
            model.testBeforeRowsWrite = { throw URLError(.cannotWriteToFile) }
            await load()
            #expect(search.books.calls == ["remove", "add li_old"], "a list that was not written changes the search: \(search.books.calls)")

            model.testBeforeRowsWrite = nil
            await load()
            #expect(search.books.calls.last == "add li_new", "the search does not follow the next write: \(search.books.calls)")
        }
    }

    @Test("a server that leaves before its list is written asks no pass")
    func aServerThatLeftAsksNothing() async throws {
        try await library { model, provider, _ in
            let gate = Gate()
            var asked = 0
            model.testBeforeRowsWrite = { await gate.pass() }
            model.fullListLoaded = { asked += 1 }
            provider.items = [CatalogDatabaseTests.item("li_old", title: "Alt")]
            await model.loadLibrary()
            await model.forgetServer()
            gate.open()
            // may be nil: an asking that came at once has been counted
            await model.searchAsk?.value
            await model._testAwaitCacheWrite()
            #expect(asked == 0, "the list of the server left sets the search")
        }
    }

    /// The quiet refresh on the return to the app writes a list too.
    @Test("a refresh that brings a list asks the search, after its write")
    func aRefreshSetsTheSearch() async throws {
        try await library { model, provider, _ in
            var events: [String] = []
            model.testBeforeRowsWrite = { events.append("write") }
            model.fullListLoaded = { events.append("ask") }
            provider.items = [CatalogDatabaseTests.item("li_old", title: "Alt")]
            await model.loadLibrary()
            try await TaskWait.required(model.searchAsk, "the asking of the search")
            #expect(events == ["write", "ask"], "the precondition: \(events)")

            events = []
            provider.items.append(CatalogDatabaseTests.item("li_new", title: "Neu"))
            await model.refreshProgress()
            #expect(model.entries.contains { $0.id == "li_new" }, "the precondition: the refresh brought its list")
            await model._testAwaitCacheWrite()
            try await TaskWait.required(model.searchAsk, "the asking of the search")
            #expect(events == ["write", "ask"], "the books a refresh found are not set after their write: \(events)")
        }
    }

    /// When a load runs beside a refresh.
    nonisolated enum Moment: CaseIterable, Sendable {
        /// It begins and ends while the refresh waits for its answer.
        case duringTheRequest
        /// It began before the refresh, sets its list after it, and ends
        /// while the refresh waits.
        case begunBefore
        /// It begins while the refresh builds its list.
        case duringTheRebuild
    }

    /// The refresh holds the older answer: neither the rows nor the search
    /// take it over the list of the load.
    @Test("a refresh does not lay its list over the one a load brought meanwhile", arguments: Moment.allCases)
    func aRefreshYieldsToALoad(moment: Moment) async throws {
        try await library { model, provider, database in
            var asked = 0
            model.fullListLoaded = { asked += 1 }
            provider.items = [CatalogDatabaseTests.item("li_one", title: "Before")]
            await model.loadLibrary()
            try await TaskWait.required(model.searchAsk, "the asking of the search")

            provider.items = [CatalogDatabaseTests.item("li_one", title: "Refresh")]
            let newer = [CatalogDatabaseTests.item("li_one", title: "Load")]
            switch moment {
            case .duringTheRequest:
                provider.whileItemsTravel = { [weak model] in
                    provider.items = newer
                    await model?.loadLibrary()
                }
                await model.refreshProgress()
            case .begunBefore:
                let (arrived, loaded) = (Gate(), Gate())
                var refresh: Task<Void, Never>?
                provider.whileItemsTravel = {
                    arrived.open()
                    await loaded.pass()
                }
                model.testAfterLoadBegan = { [weak model] in
                    model?.testAfterLoadBegan = nil
                    refresh = Task { [weak model] in await model?.refreshProgress() }
                    await arrived.pass()
                    provider.items = newer
                }
                await model.loadLibrary()
                loaded.open()
                try await TaskWait.required(refresh, "the refresh beside the load")
            case .duringTheRebuild:
                model._testDuringRebuild = { [weak model] in
                    model?._testDuringRebuild = nil
                    provider.items = newer
                    await model?.loadLibrary()
                }
                await model.refreshProgress()
            }
            await model._testAwaitCacheWrite()
            try await TaskWait.required(model.searchAsk, "the asking of the search")
            let rows = try await LibraryRowStore(connection: try database.connection())
            #expect(try await rows.loadAllCounted().cache?.items.map(\.title) == ["Load"], "the older list lies over the one of the load")
            #expect(asked == 2, "the refresh asked the search for its older list")
        }
    }

    @Test("a refresh without a list, or with a smaller one, asks nothing")
    func aRefreshWithoutAListAsksNothing() async throws {
        try await library { model, provider, _ in
            var asked = 0
            model.fullListLoaded = { asked += 1 }
            let books = ["li_old", "li_new"].map { CatalogDatabaseTests.item($0, title: $0) }
            provider.items = books
            await model.loadLibrary()
            try await TaskWait.required(model.searchAsk, "the asking of the search")
            #expect(asked == 1, "the precondition: the load asked")

            provider.failForLibraryIds = ["mock-lib"]
            await model.refreshProgress()
            try await TaskWait.required(model.searchAsk, "the asking of the search")
            #expect(asked == 1, "a list that did not come sets the search")

            provider.failForLibraryIds = []
            provider.items = [books[0]]
            await model.refreshProgress()
            try await TaskWait.required(model.searchAsk, "the asking of the search")
            #expect(asked == 1, "a list that was not taken sets the search")
        }
    }
}
#endif
