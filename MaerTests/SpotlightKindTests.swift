// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Each kind of the Spotlight index holds its seam, its prints and its
/// name in one place (`SpotlightIndex.Kind`); the pass takes the kind.
struct SpotlightKindTests {
    @Test("the prints belong to their kind: no set of its own per kind in the index", .needsTheSources)
    func thePrintsBelongToTheKind() throws {
        let text = SyncContractFenceTests.stripped(try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/AppShortcuts.swift")))
        let own = ["private static var indexed:", "private static var showsIndexed:"].filter { text.contains($0) }
        #expect(own.isEmpty, "a kind keeps its prints beside the others: \(own)")
    }
}
#endif
