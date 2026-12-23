// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A source the person switched off starts no load, and nothing emptied its
/// row: it stood until the next start, whose restore filters it out.
@MainActor
struct SourceOffClearsRowTests {
    @Test("the row of a source switched off is emptied, the others stay")
    func theRowOfAnOffSourceGoes() {
        var rows = CatalogSourceLoader.SourceRows()
        rows.librivoxPopular = [ABSServerSwitchTests.Server.book("l")]
        rows.gutenberg = [ABSServerSwitchTests.Server.book("g")]
        CatalogRowKeep.clearOff(&rows, allowed: { $0 != .librivox })
        #expect(rows.librivoxPopular.isEmpty, "the row of a source switched off stayed")
        #expect(rows.gutenberg.map(\.id) == ["g"])
    }

    @Test("a pass empties the row of a source switched off since the last one before it asks the others", .ownStores)
    func thePassClearsFirst() async {
        final class Seen {
            var store: FreeCatalogStore?
            var shown: [[String]] = []
        }
        let seen = Seen()
        let store = FreeCatalogStore(online: { true }, loadSources: { publish in
            let rows = seen.store?.storedSourceRows
            seen.shown.append((rows?.librivoxPopular ?? []).map(\.id) + (rows?.gutenberg ?? []).map(\.id))
            var answer = CatalogSourceLoader.SourceRows()
            answer.librivoxPopular = [ABSServerSwitchTests.Server.book("l")]
            answer.gutenberg = [ABSServerSwitchTests.Server.book("g")]
            let published = answer
            if seen.shown.count == 1 { publish?({ $0 = published }) }
            return answer
        }, runIndex: { _ in })
        seen.store = store
        await store.ensureSourcesLoaded()
        AppStorageKeys.set(false, for: ExternalSources.librivox.storageKey)
        await store.retrySources()
        #expect(seen.shown == [[], ["g"]], "the row of the source switched off stood while the next pass ran")
        #expect(store.storedSourceRows.gutenberg.map(\.id) == ["g"])
    }
}
#endif
