// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The catalog pages page by one rule.
@MainActor
struct CatalogPagingTests {
    private static func item(_ id: String) -> LibraryItem {
        LibraryItem(id: id, media: nil, addedAt: nil)
    }

    @Test("a loaded page adds what is new, moves on and keeps the language fallback")
    func aLoadedPage() {
        var paging = CatalogPaging(items: [Self.item("a")])
        paging.apply(.loaded(items: [Self.item("a"), Self.item("b")], unfiltered: true, atEnd: false))
        #expect(paging.items.map(\.id) == ["a", "b"])
        #expect(paging.page == 2)
        #expect(paging.languageFallback)
        #expect(paging.failure == nil)
        #expect(!paging.reachedEnd)
    }

    @Test("a failure is named and moves nothing else, a cancel changes nothing, an empty page ends")
    func failureCancelAndEnd() {
        var paging = CatalogPaging(items: [Self.item("a")])
        paging.apply(.failed("x"))
        #expect(paging.failure == "x")
        #expect(paging.items.map(\.id) == ["a"] && paging.page == 1 && !paging.reachedEnd)
        paging.apply(.cancelled)
        #expect(paging.failure == "x" && paging.page == 1)
        paging.apply(.loaded(items: [], unfiltered: false, atEnd: false))
        #expect(paging.reachedEnd)
        #expect(paging.failure == nil)
    }
}
#endif
