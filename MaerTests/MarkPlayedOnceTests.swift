// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Marking the active title as played asked the advance and left both lists,
/// then handed over to the end of a title, which asked and left again: two
/// answers to one question, which could differ.
struct MarkPlayedOnceTests {
    @Test("marking as played asks the advance once and hands its answer on", .needsTheSources)
    func oneAnswer() throws {
        let coordinator = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/PlayerCoordinator.swift"))
        let body = coordinator.components(separatedBy: "func markPlayedAndAdvance(itemId: String) {").dropFirst().first?
            .components(separatedBy: "\n    }\n").first ?? ""
        #expect(body.components(separatedBy: "resolveAdvance(after:").count - 1 == 1)
        #expect(body.contains("advanceAfterFinish(finishedItemId: itemId, resolved: .some(next), leftLists: true)"))
    }
}
#endif
