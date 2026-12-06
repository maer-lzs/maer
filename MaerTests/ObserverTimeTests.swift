// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The time observer read the time it was called with and wrote it after
/// its hop to the main actor. A jump in between had already set the new
/// place, and the observer's older time pulled it back.
struct ObserverTimeTests {
    @Test("the observer reads the player's time on the main actor, not the time it was called with", .needsTheSources)
    func theTimeIsReadAfterTheHop() throws {
        let model = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/PlayerViewModel.swift"))
        let observer = model.components(separatedBy: "private func addTimeObserver() {").dropFirst().first?
            .components(separatedBy: "\n    }\n").first ?? ""
        #expect(!observer.contains("let seconds = time.seconds"), "the time from before the hop is written")
        #expect(observer.contains("let seconds = currentItem.currentTime().seconds"))
    }
}
#endif
