// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Continue and Recently Added sort the values of a dictionary by a
/// moment, and two titles with the same moment came in a changing order
/// from one rebuild to the next.
struct RowOrderTieTests {
    @Test("newest first, and at the same moment always the same order")
    func theTable() {
        #expect(LibraryViewModel.newestFirst(9, "b", 5, "a"))
        #expect(!LibraryViewModel.newestFirst(5, "a", 9, "b"))
        #expect(LibraryViewModel.newestFirst(5, "a", 5, "b"))
        #expect(!LibraryViewModel.newestFirst(5, "b", 5, "a"))
    }

    @Test("both rows sort by the one order", .needsTheSources)
    func bothRowsUseIt() throws {
        let model = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/LibraryViewModel.swift"))
        #expect(model.components(separatedBy: ".sorted { newestFirst(").count - 1 == 2)
    }
}
#endif
