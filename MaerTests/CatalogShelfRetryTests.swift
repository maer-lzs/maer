// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization
import Testing
@testable import Maer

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

    @Test("a music page with a shelf that came, or with none that failed, says nothing")
    func theMusicPageStaysSilent() throws {
        let keys = CatalogGenreAxis.musicShelves.map(\.key)
        try #require(keys.count > 1)
        let partly = musicPage(Archive(), arrived: [keys[0]], failed: [keys[1]])
        #expect(ViewParts.parts(of: ShelvesFailedLine.self, in: partly.body).isEmpty, "a shelf that came speaks for the page")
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

    @Test("a pass is due until one is booked, and again while one of its shelves failed", arguments: [
        (booked: false, failed: 0, due: true), (booked: false, failed: 2, due: true),
        (booked: true, failed: 0, due: false), (booked: true, failed: 2, due: true),
    ])
    func whenAPassIsDue(booked: Bool, failed: Int, due: Bool) {
        #expect(CatalogShelfSource.passIsDue(booked: booked, failed: failed) == due)
    }
}
#endif
