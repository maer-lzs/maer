// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The services start from a view's task, which runs again when the view
/// comes back. Each run attached one more observer of the first unlock.
@MainActor
struct UnlockObserverOnceTests {
    @Test("the observer of the first unlock is attached once per process")
    func attachedOnce() {
        AppHousekeeping.attachUnlockObserverOnce()
        #expect(!AppHousekeeping.attachUnlockObserverOnce(), "a second run attached another observer")
    }
}
#endif
