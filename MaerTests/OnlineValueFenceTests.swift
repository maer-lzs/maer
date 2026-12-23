// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import SwiftUI
@testable import Maer

/// GOAL 3.0 point 3, first slice: „bin ich online" is a VALUE, no
/// reach into a guard. The seam comes with its fence: it pins down that
/// the value is set at exactly ONE place (a forgotten handover
/// would otherwise be silent, because the default value is „online"), and it
/// inventories the places that still ask the guard themselves; the
/// stock is the count, in both directions.
struct OnlineValueFenceTests {
    /// The root observes the monitor, and an observer hangs on the OBJECT,
    /// not on the field: a second published field (the kind of connection, a
    /// counter) would evaluate the whole tree again on each of its changes,
    /// although the online answer stands still. Whoever needs one takes the
    /// observer out of the root first.
    @Test("the monitor publishes exactly one answer, or its observer at the root costs the whole tree")
    func theMonitorPublishesExactlyOneAnswer() {
        let published = Mirror(reflecting: NetworkMonitor.shared).children
            .filter { String(describing: type(of: $0.value)).hasPrefix("Published<") }.compactMap(\.label)
        #expect(published == ["_isConnected"], "the monitor publishes \(published)")
    }

    @Test("The default value is ONLINE, because the gates only dim")
    func theDefaultIsOnline() {
        // A surface that never receives the value behaves as today,
        // instead of dimming everything. The opposite direction would be the worse one:
        // a library that shows itself as offline for no reason.
        #expect(EnvironmentValues().isOnline)
        // And the rule behind it stays the old, pure one: offline AND not
        // downloaded means not playable, everything else is available.
        #expect(MediaAvailability.offlineUnavailable(isConnected: false, isDownloaded: false))
        #expect(!MediaAvailability.offlineUnavailable(isConnected: false, isDownloaded: true))
        #expect(!MediaAvailability.offlineUnavailable(isConnected: true, isDownloaded: false))
    }
}
#endif
