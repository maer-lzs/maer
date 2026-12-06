// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A reconcile that sends this title's waiting stand first said „synced“
/// also when that stand stayed in the queue, and the player showed a stand
/// as saved that was not.
struct ReconcileStatusTests {
    @Test("synced only when nothing of the title waits, otherwise queued")
    func theTable() {
        #expect(PlayerViewModel.statusAfterReconcile(stillQueued: false) == .synced)
        #expect(PlayerViewModel.statusAfterReconcile(stillQueued: true) == .queued)
    }
}
#endif
