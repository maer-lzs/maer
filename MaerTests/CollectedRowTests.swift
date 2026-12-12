// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A new API key is a draft like a new password: leaving stores none of
/// it, and the button signs in with what the form holds.
struct ApiKeyDraftTests {
    private func leaves(key: String) -> Bool {
        SourcePageWrite.savesOnLeaving(addressField: "https://music.example.org", userField: "hoerer",
                                       keyField: key,
                                       storedAddress: "https://music.example.org", storedUser: "hoerer",
                                       storedKey: "alt")
    }

    @Test("a new key: a draft, leaving stores nothing")
    func aNewKeyIsADraft() {
        #expect(!leaves(key: "neu"))
    }

    @Test("the stored key or an empty field: no draft")
    func theStoredKeyIsNone() {
        #expect(leaves(key: "alt"))
        #expect(leaves(key: ""))
    }
}
#endif
