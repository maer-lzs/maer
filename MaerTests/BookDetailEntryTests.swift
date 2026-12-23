// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The one audiobook detail page has two doors: a title of the server comes
/// with its library, a catalog title without one. What differs hangs on the
/// title's id.
@MainActor
struct BookDetailEntryTests {
    private func entry(_ id: String) -> LibraryEntry {
        LibraryEntry(item: LibraryItem(id: id, media: nil, addedAt: nil),
                     progress: BookProgress(fraction: 0.5, isFinished: false, lastUpdate: 0, currentTime: 50))
    }

    /// That the server door cannot be called without its library is the
    /// compiler's promise: no initializer takes an entry alone.
    @Test("the server door hands the page its library and its progress, the catalog door comes without both")
    func bothDoorsStand() {
        let provider = MockProvider()
        let coordinator = CoordinatorRig.make(provider: provider)
        let library = LibraryViewModel(provider: provider, database: OwnDatabase.make())
        let server = BookDetailScreen(entry: entry("b1"), coordinator: coordinator, libraryViewModel: library)
        #expect(server.libraryViewModel === library)
        #expect(server.entry.progress?.fraction == 0.5)
        let catalog = BookDetailScreen(catalogItem: entry("lva:secret_garden").item, coordinator: coordinator)
        #expect(catalog.libraryViewModel == nil)
        #expect(catalog.entry.id == "lva:secret_garden" && catalog.entry.progress == nil)
    }

    @Test("a catalog title gets no download button, a title of the server does", arguments: [
        ("lva:secret_garden", false), ("b1", true), ("0f2c-server", true),
    ])
    func aCatalogTitleGetsNoDownloadButton(id: String, offered: Bool) {
        #expect(BookPageItem.offersDownload(id) == offered)
    }
}
#endif
