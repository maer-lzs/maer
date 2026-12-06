// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// While a rebuild of the library runs, a newer one waits parked. A
/// listening event rebuilt from the items of the running one and replaced
/// the parked newer list with the older one. Now it keeps the parked items
/// and only merges its progress, the newer entry winning.
struct ParkedRebuildTests {
    private func progress(_ fraction: Double, at ms: Double) -> BookProgress {
        BookProgress(fraction: fraction, isFinished: false, lastUpdate: ms, currentTime: fraction * 100)
    }

    @Test("progress merges entry by entry, the newer one winning")
    func theNewerEntryWins() {
        let parked = ["a": progress(0.1, at: 10), "b": progress(0.5, at: 50)]
        let local = ["a": progress(0.3, at: 30), "b": progress(0.2, at: 20), "c": progress(0.9, at: 90)]
        let merged = LibraryViewModel.progressMerged(parked, newer: local)
        #expect(merged["a"]?.lastUpdate == 30)
        #expect(merged["b"]?.lastUpdate == 50)
        #expect(merged["c"]?.lastUpdate == 90)
    }

    @Test("a listening event keeps a parked rebuild's items and merges only its progress", .needsTheSources)
    func theParkedItemsStay() throws {
        let model = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/LibraryViewModel.swift"))
        let body = model.components(separatedBy: "func refreshContinueRows() async {").dropFirst().first?
            .components(separatedBy: "\n    }\n").first ?? ""
        #expect(body.contains("pendingRebuild = (parked.items, Self.progressMerged(parked.progress, newer: lastProgress))"))
    }
}
#endif
