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
/// start, and over the libraries the server names.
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
}
#endif
