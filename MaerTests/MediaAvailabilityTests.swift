// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The canonical offline-unavailable predicate shared by every downloadable
/// media row (queue, browse deck, book/podcast rows).
struct MediaAvailabilityTests {
    @Test("offline + not downloaded → unavailable; any other combination → available")
    func offlineUnavailable() {
        #expect(MediaAvailability.offlineUnavailable(isConnected: false, isDownloaded: false))
        #expect(!MediaAvailability.offlineUnavailable(isConnected: false, isDownloaded: true))
        #expect(!MediaAvailability.offlineUnavailable(isConnected: true, isDownloaded: false))
        #expect(!MediaAvailability.offlineUnavailable(isConnected: true, isDownloaded: true))
    }

    /// The same fact the other way round. The display asks „dimmen?", the
    /// play gates ask „geht das jetzt?", and that MUST be the same answer:
    /// a row that dims as unplayable while a menu
    /// next to it offers playing is a contradiction on one screen.
    @Test("The positive form is exactly the negation in all four cases")
    func canPlayNowIsExactlyTheNegation() {
        for connected in [true, false] {
            for downloaded in [true, false] {
                #expect(MediaAvailability.canPlayNow(isConnected: connected, isDownloaded: downloaded)
                        == !MediaAvailability.offlineUnavailable(isConnected: connected,
                                                                 isDownloaded: downloaded),
                        "verbunden=\(connected) geladen=\(downloaded)")
            }
        }
        // And the one case that matters, written out.
        #expect(!MediaAvailability.canPlayNow(isConnected: false, isDownloaded: false))
    }
}
#endif
