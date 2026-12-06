// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The advance asks after each open whether the title started. An open that
/// refused before it took the old title down left that title active, and
/// the probe said „started“: the advance stopped on a title that never
/// played instead of trying the next one.
struct AdvanceStartedTests {
    @Test("started: the title itself, a load on its way, or a newer title that took over; not the old one left standing")
    func theTable() {
        #expect(PlayerCoordinator.started("b", activeBefore: "a", activeAfter: "b", loading: false))
        #expect(PlayerCoordinator.started("b", activeBefore: "a", activeAfter: "a", loading: true))
        #expect(PlayerCoordinator.started("b", activeBefore: "a", activeAfter: "c", loading: false), "a newer open owns the session")
        #expect(!PlayerCoordinator.started("b", activeBefore: "a", activeAfter: "a", loading: false), "the old title left standing counted as started")
        #expect(!PlayerCoordinator.started("b", activeBefore: nil, activeAfter: nil, loading: false))
    }
}
#endif
