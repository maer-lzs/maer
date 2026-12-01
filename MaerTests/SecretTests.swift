// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Security
@testable import Maer

/// A secret never shows itself: not in a sentence, a description, the
/// debugger or a dump, nor inside a value that holds it. It comes out only
/// through `reveal()`, and it stores as the plain string it was.
struct SecretTests {
    let plain = "s3cr3t-value"

    /// A value that holds a secret, as a client holds its password.
    private struct Holder { let user: String; let password: Secret }

    @Test("a secret shows itself nowhere: sentence, description, reflection, dump, mirror, a holder")
    func aSecretShowsItselfNowhere() {
        let secret = Secret(plain)
        var dumped = ""
        dump(secret, to: &dumped)
        var dumpedHolder = ""
        dump(Holder(user: "anna", password: secret), to: &dumpedHolder)
        let shown = ["\(secret)", String(describing: secret), String(reflecting: secret), dumped,
                     String(describing: Holder(user: "anna", password: secret)), dumpedHolder]
        for text in shown {
            #expect(!text.contains(plain), "the secret showed itself: \(text)")
        }
        #expect(Mirror(reflecting: secret).children.isEmpty, "a mirror reaches the value")
    }

    @Test("the value comes out through reveal, and a secret compares by its value")
    func revealGivesTheValue() {
        #expect(Secret(plain).reveal() == plain)
        #expect(Secret(plain) == Secret(plain) && Secret(plain) != Secret("other"))
        #expect(Secret("").isEmpty && !Secret(plain).isEmpty)
    }

    @Test("a secret stores as the plain string it was, and reads back from it")
    func aSecretStoresAsItsString() throws {
        let written = try JSONEncoder().encode([Secret(plain)])
        #expect(String(decoding: written, as: UTF8.self) == "[\"\(plain)\"]")
        #expect(try JSONDecoder().decode([Secret].self, from: written) == [Secret(plain)])
    }

    @Test("a read of the keychain carries a secret that does not show itself")
    func aKeychainReadDoesNotShowItsValue() {
        let read = KeychainRead.of(status: errSecSuccess, data: Data(plain.utf8))
        #expect(!String(describing: read).contains(plain), "the keychain read showed its value: \(read)")
        #expect(!String(reflecting: read).contains(plain), "the keychain read showed its value in reflection")
    }
}
#endif
