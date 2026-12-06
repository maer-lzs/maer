// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The loops of the sync tick, the sleep timer and the retried reconcile
/// bound the model with `while let self` and held it through every sleep:
/// only `stop()` ended them, and a model nobody used any more lived on.
/// Each loop binds the model per pass, after its sleep.
struct LoopsLetGoTests {
    @Test("no loop of the player holds the model through its sleep", .needsTheSources)
    func noLoopHoldsTheModel() throws {
        for file in ["PlayerViewModel+Sync.swift", "PlayerViewModel+SleepTimer.swift"] {
            let text = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/\(file)"))
            #expect(!text.contains("while let self"), "\(file) holds the model through a sleep")
        }
    }
}
#endif
