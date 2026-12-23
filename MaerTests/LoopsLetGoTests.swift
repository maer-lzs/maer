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
    @Test("a model nobody holds any more goes, although its sync loop and its sleep timer were never stopped", .ownStores, .ownWidgetFiles)
    @MainActor
    func noLoopHoldsTheModel() async {
        weak var left: PlayerViewModel?
        do {
            let model = PlayerViewModel(provider: MockProvider(), localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
            left = model
            model.startSyncTimer()
            model.startSleepTimer(minutes: 30, remember: false)
            // Both loops reach their sleep before the last hold goes.
            for _ in 0..<20 { await Task.yield() }
            #expect(left != nil, "the precondition: the model lives while it is held")
        }
        await eventually("the model went") { left == nil }
    }
}
#endif
