// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// LibriVox has two rows, the new readings and the popular ones, and both
/// booked their failure under the one key of the source: a failed row of
/// new readings marked LibriVox as failed while its popular row had come.
struct LibriVoxRowFailureTests {
    @Test("a failed row of new readings is its own failure, the source stands")
    func theNewRowFailsAlone() async {
        var clients = CatalogLoaderWitness.answering()
        clients.librivox.newBooks = { _, _ in throw CatalogLoaderWitness.offline }
        let rows = await CatalogSourceLoader.load(using: clients, gates: CatalogLoaderWitness.allOn, keptStock: { _ in nil })
        #expect(!rows.librivoxPopular.isEmpty, "the precondition: the popular row came")
        #expect(rows.failures[.librivox] == nil, "the failure of the new readings marked the whole source")
        #expect(rows.librivoxNewFailure == CatalogLoaderWitness.offlineSentence)
    }

    /// How often a store loaded.
    @MainActor
    private final class Loads { var count = 0 }

    /// The LibriVox page over a store whose load hands out `rows`.
    @MainActor
    private static func page(_ rows: CatalogSourceLoader.SourceRows, loads: Loads) async -> CatalogSourcePage {
        let store = FreeCatalogStore(online: { true }, loadRows: { FreeCatalogLoader.Rows() },
                                     loadSources: { publish in
                                         loads.count += 1
                                         publish?({ $0 = rows })
                                         return rows
                                     })
        await store.ensureSourcesLoaded()
        await eventually("the store shows its rows") { store.storedSourceRows.librivoxPopular == rows.librivoxPopular }
        var paging = CatalogPaging()
        paging.items = rows.librivoxPopular
        return CatalogSourcePage(source: .librivox, playerCoordinator: CoordinatorRig.make(provider: MockProvider()), store: store,
                                 paging: paging, shelvesLoaded: true)
    }

    @MainActor
    private static func rows(new: [String], failure: String?) -> CatalogSourceLoader.SourceRows {
        var rows = CatalogSourceLoader.SourceRows()
        rows.librivoxPopular = [LibraryItem(id: "lv:popular", media: nil, addedAt: nil)]
        rows.librivoxNew = new.map { LibraryItem(id: $0, media: nil, addedAt: nil) }
        rows.librivoxNewFailure = failure
        return rows
    }

    @Test("the page says that the new readings could not be loaded, and Retry loads again", .ownStores)
    @MainActor func thePageSaysIt() async throws {
        let loads = Loads()
        let page = await Self.page(Self.rows(new: [], failure: "offline"), loads: loads)
        let said = ViewParts.parts(of: LoadFailedView.self, in: page.catalogGrid)
        #expect(said.count == 1, "the row of new readings is missing without a word")
        try #require(said.first).retry()
        await eventually("Retry loads the rows") { loads.count == 2 }
    }

    @Test("the page stays silent when the new readings came, stand from before, or the source has none", .ownStores)
    @MainActor func thePageStaysSilent() async {
        for rows in [Self.rows(new: ["lv:new"], failure: nil), Self.rows(new: ["lv:kept"], failure: "offline"),
                     Self.rows(new: [], failure: nil)] {
            let page = await Self.page(rows, loads: Loads())
            #expect(ViewParts.parts(of: LoadFailedView.self, in: page.catalogGrid).isEmpty)
        }
    }

    /// Only the rows go through the sink of the app's loader; the failures
    /// come with its answer.
    @Test("the store carries the failure of the new readings to the page and drops it once a load has none", .ownStores)
    @MainActor func theStoreCarriesIt() async {
        let answers = [Self.rows(new: [], failure: "offline"), Self.rows(new: [], failure: nil)]
        let loads = Loads()
        let store = FreeCatalogStore(online: { true }, loadRows: { FreeCatalogLoader.Rows() },
                                     loadSources: { _ in
                                         loads.count += 1
                                         return answers[min(loads.count, answers.count) - 1]
                                     })
        await store.ensureSourcesLoaded()
        await eventually("the failure stands") { store.storedSourceRows.librivoxNewFailure == "offline" }
        await store.retrySources()
        await eventually("the failure went") { store.storedSourceRows.librivoxNewFailure == nil }
        #expect(loads.count == 2)
    }

    @Test("the database notes a failure at the row that failed")
    @MainActor func theNoteStandsAtItsRow() {
        #expect(CatalogRowKeep.failed(Self.rows(new: [], failure: "offline")) == [.librivoxNew: "offline"])
        var popular = CatalogSourceLoader.SourceRows()
        popular.failures = [.librivox: "timeout"]
        #expect(CatalogRowKeep.failed(popular) == [.librivoxPopular: "timeout"])
    }
}
#endif
