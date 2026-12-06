// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// After a 401 the app probes the server. When the person signed in again
/// while the probe waited, its late rejection (of the old token) still
/// asked for a new sign-in over the fresh one.
struct ProbeAfterSignInTests {
    @Test("a rejection offers a sign-in only while the session is still in doubt")
    func theTable() {
        #expect(AuthViewModel.rejectionOffersSignIn(stillSuspect: true))
        #expect(!AuthViewModel.rejectionOffersSignIn(stillSuspect: false))
    }
}
#endif
