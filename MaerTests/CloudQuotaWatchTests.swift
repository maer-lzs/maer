// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The quota check must hold for the CHANNEL, not for one service.
@Suite struct CloudQuotaWatchTests {

    @Test func onlyTheQuotaReasonCounts() {
        #expect(CloudQuotaWatch.isQuotaViolation(NSUbiquitousKeyValueStoreQuotaViolationChange))
        #expect(!CloudQuotaWatch.isQuotaViolation(NSUbiquitousKeyValueStoreServerChange))
        #expect(!CloudQuotaWatch.isQuotaViolation(NSUbiquitousKeyValueStoreInitialSyncChange))
        #expect(!CloudQuotaWatch.isQuotaViolation(nil))
    }

    /// The app's start path runs more than once (tab switches, settings). The
    /// watch must not stack observers.
    @MainActor
    @Test func theWatchRegistersExactlyOnce() {
        let watch = CloudQuotaWatch(store: InMemoryCloudStore())
        watch.start()
        watch.start()
        watch.start()
        #expect(watch.observerRegistrations == 1)
    }

}
#endif
