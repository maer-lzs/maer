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

    @Test("the pass of the sources empties the rows of the sources switched off first", .needsTheSources)
    func thePassClearsFirst() throws {
        let store = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/FreeCatalogStore.swift"))
        #expect(store.contains("publish { CatalogRowKeep.clearOff(&$0, allowed: \\.isAllowed) }"))
    }
}
#endif
