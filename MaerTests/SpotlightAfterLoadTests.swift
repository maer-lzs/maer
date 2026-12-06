// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A full list sets the books of the device's search to what is on offer.
/// Only the way that resolved the library did that; the fast way over the
/// stored library, the one of almost every start, never did.
struct SpotlightAfterLoadTests {
    @Test("both ways of a load end in the one step, and that step sets the device's search", .needsTheSources)
    func bothWaysSetTheSearch() throws {
        let model = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/LibraryViewModel.swift"))
        #expect(model.components(separatedBy: "finishLoad(full: full, bookLibraries:").count - 1 == 2)
        let step = model.components(separatedBy: "private func finishLoad(full: Set<String>?, bookLibraries: Int?) {").dropFirst().first?
            .components(separatedBy: "\n    }\n").first ?? ""
        #expect(step.contains("SpotlightIndex.reconcile()"), "the fast way does not set the device's search")
        #expect(model.components(separatedBy: "SpotlightIndex.reconcile()").count - 1 == 1, "a second place sets it")
    }
}
#endif
