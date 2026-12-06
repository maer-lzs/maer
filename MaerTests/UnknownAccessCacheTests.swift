// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// When the stored access cannot be read (the keychain before the first
/// unlock), the client has no token and counts as unavailable. The library
/// then built with no titles, as for a device without a server, and the
/// books were gone until the access read again.
struct UnknownAccessCacheTests {
    @Test("an unknown access keeps the cache, a missing source builds empty as before")
    func theTable() {
        #expect(LibraryViewModel.keepsCacheWhileUnavailable(accessUnknown: true))
        #expect(!LibraryViewModel.keepsCacheWhileUnavailable(accessUnknown: false))
    }
}
#endif
