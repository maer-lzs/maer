// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Combine
import Foundation
import SwiftUI
import Testing
@testable import Maer

/// A kept catalogue file that does not read is set aside and the collection
/// loaded in its place. While it loads its state says why.
@MainActor
struct CatalogUnreadableTests {
    typealias State = CatalogStockService.State

    private static let surface = "unreadable"

    /// A network that hands out the collection: one entry, whole at once.
    private static var answering: StockWire.Answers {
        var answers = StockWire.Answers()
        answers.slice = { _, _ in .init(entries: [OwnStockService.entry("a")], cursor: nil, total: 1) }
        answers.dump = { _ in [OwnStockService.entry("a")] }
        return answers
    }

    /// Puts a file there that is no stock.
    private static func spoil(_ own: OwnStockService) throws {
        try Data("{ not a stock".utf8).write(to: own.store.file(surface: surface))
    }

    /// What the surface is told during one occasion, in order.
    private static func told(by service: CatalogStockService, query: String? = "collection:test") async -> [State] {
        var told: [State] = []
        let listener = service.$states.dropFirst().sink { states in
            if let state = states[surface] { told.append(state) }
        }
        await service.ensureStock(surface: surface, archiveQuery: query)
        listener.cancel()
        return told
    }

    @Test("a stock file that does not read is loaded again, and the surface is told so until the new one is held",
          arguments: ["collection:test", nil] as [String?])
    func anUnreadableFileIsSaidWhileItLoads(query: String?) async throws {
        let own = try OwnStockService(Self.answering)
        defer { own.remove() }
        try Self.spoil(own)
        let told = await Self.told(by: own.service, query: query)
        #expect(told == [.loading(done: 0, total: 0, again: true), .loading(done: 1, total: 1, again: true), .ready(1)])
        #expect(own.store.load(surface: Self.surface)?.entries.map(\.id) == ["a"], "the collection was not fetched again")
        #expect(await Self.told(by: own.service, query: query) == [.ready(1)], "the next occasion loads again")
    }

    @Test("a load in place of an unreadable file that failed says so again at the next try, also after a restart")
    func theNextTrySaysItToo() async throws {
        let own = try OwnStockService()
        defer { own.remove() }
        try Self.spoil(own)
        #expect(await Self.told(by: own.service).last == .failed, "the precondition: the first load failed")
        try #require(!FileManager.default.fileExists(atPath: own.store.file(surface: Self.surface).path),
                     "the precondition: the file was set aside")
        own.clock.advance(CatalogStockRetry.gap(afterFailures: 1) + 1)
        let restarted = CatalogStockService(fetch: StockWire(Self.answering), store: own.store, onWiFi: { true },
                                            retryDefaults: own.settings.defaults, now: own.clock.date)
        #expect(await Self.told(by: restarted).first == .loading(done: 0, total: 0, again: true))
    }

    @Test("a first load without a file, and the monthly load of a stock that reads, say nothing of the kind",
          arguments: [false, true])
    func aLoadWithoutAnUnreadableFileSaysNothing(keptStock: Bool) async throws {
        let own = try OwnStockService(Self.answering)
        defer { own.remove() }
        if keptStock { try #require(own.store.save(OwnStockService.stock(Self.surface, ["old"]))) }
        #expect(await Self.told(by: own.service)
                == [.loading(done: 0, total: 0), .loading(done: 1, total: 1), .ready(1)])
    }

    @Test("the notice says that the saved catalog is damaged and loads again, only while it does")
    func theNoticeSaysItWhileItLoads() {
        func words(_ state: State) -> [String] {
            ViewParts.words(in: CatalogStockNotice(state: state, collection: "Books").body)
        }
        let sentence = ViewParts.words(of: Text("The saved catalog is damaged. Mär is loading it again."))
        #expect(words(.loading(done: 0, total: 0, again: true)).contains(sentence))
        #expect(!words(.loading(done: 0, total: 0)).contains(sentence), "a first load names a damage")
        #expect(!words(.failed).contains(sentence), "nothing loads and it says so")
    }

    @Test("without Wi-Fi nothing loads, so the surface asks as before and promises no load")
    func withoutWiFiNoLoadIsPromised() async throws {
        var answers = Self.answering
        answers.megabytes = 5
        let own = try OwnStockService(answers, onWiFi: false)
        defer { own.remove() }
        try Self.spoil(own)
        #expect(await Self.told(by: own.service) == [.asksForCellular(megabytes: 5, overHotspot: false)])
        #expect(own.wire.questions.isEmpty)
        #expect(own.service.savedIsDamaged(Self.surface))
        func words(damaged: Bool) -> [String] {
            ViewParts.words(in: CatalogStockNotice(state: own.service.state(Self.surface), collection: "Books", savedIsDamaged: damaged).body)
        }
        let sentence = ViewParts.words(of: Text("The saved catalog is damaged. Mär will load it again on Wi-Fi."))
        #expect(words(damaged: true).contains(sentence) && !words(damaged: false).contains(sentence))
    }
}
#endif
