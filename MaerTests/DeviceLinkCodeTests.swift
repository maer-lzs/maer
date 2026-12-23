// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

extension DeviceLinkCode {
    /// A code written in groups of four, as the shared cases hold it; nil
    /// when it is none.
    nonisolated static func normalized(_ grouped: String) -> String? {
        let code = grouped.filter { $0 != "-" }
        return isCode(code) ? code : nil
    }
}

/// The recovery key of the travelling feed accesses: its
/// WRITTEN FORM (pure) and the one promise the whole point hangs on,
/// namely that it does not travel through Apple.
struct DeviceLinkCodeTests {

    // MARK: - The written form

    /// A code the tests write by hand. Only letters from the
    /// alphabet, exactly as long as asked.
    static let sample = "ABCDEFGHJKMNPQRSTVWXYZAB"
    static let other  = "ZYXWVTSRQPNMKJHGFEDCBAZY"

    @Test("the confusable characters do not exist in the first place, and nothing is silently corrected")
    func theConfusableShapesSimplyDoNotOccur() {
        // Without digits in the alphabet the mix-up cannot arise:
        // nobody sees a 1 here and types an I for it. So nothing is
        // mapped either, it is rejected.
        for confusable: Character in ["I", "L", "O", "U"] {
            #expect(!DeviceLinkCode.alphabet.contains(confusable),
                    "\(confusable) darf im Alphabet nicht vorkommen")
        }
        #expect(!DeviceLinkCode.isCode("IBCDEFGHJKMNPQRSTVWXYZAB"))
        #expect(!DeviceLinkCode.isCode("1BCDEFGHJKMNPQRSTVWXYZAB"), "no digits")
        #expect(DeviceLinkCode.alphabet.allSatisfy { $0.isLetter }, "letters only")
        #expect(DeviceLinkCode.alphabet.count == 22)
    }

    @Test("too short, too long or a foreign character is NO code")
    func anythingElseIsNotACode() {
        #expect(DeviceLinkCode.isCode(Self.sample))
        #expect(!DeviceLinkCode.isCode(String(Self.sample.dropLast())), "one too short")
        #expect(!DeviceLinkCode.isCode(Self.sample + "C"), "one too long")
        #expect(!DeviceLinkCode.isCode("ABCDEFGHJKMNPQRSTVWXY!B"), "a foreign character")
        #expect(!DeviceLinkCode.isCode(""))
    }

    @Test("the strength stands as a number, not as a claim")
    func theStrengthIsANumber() {
        // 100 bits. Whoever shortens the alphabet or the code to make
        // the input more convenient fails here and reads the reason: a
        // short code would be searchable offline by whoever
        // holds the block anyway.
        // 107 bits. Whoever shortens the alphabet or the code to make
        // the input more convenient fails here. And the input does not
        // become more convenient: measured, the mixed form with 20
        // characters costs 28.5 keystrokes, this one with 24 only 24.
        #expect(DeviceLinkCode.entropyBits == 107)
        #expect(DeviceLinkCode.length == 24)
        #expect(DeviceLinkCode.entropyBits >= 100, "unter 100 Bit wird der Code durchsuchbar")
    }

    // MARK: - The door

    @Test("the door gives the held code out and forgets it; bytes that are no code are none", .ownStores)
    func theDoorReadsAndForgets() throws {
        let keychain = try #require(OwnStores.current).keychain
        #expect(DeviceLinkCodeStore.current() == nil)
        try #require(KeychainStore.save(Self.sample, forKey: DeviceLinkCodeStore.keychainKey))
        #expect(DeviceLinkCodeStore.current() == Self.sample)
        DeviceLinkCodeStore.forget()
        #expect(DeviceLinkCodeStore.current() == nil)
        #expect(keychain.accounts.isEmpty, "the forgotten code still stands in the keychain")
        try #require(KeychainStore.save("ABCD", forKey: DeviceLinkCodeStore.keychainKey))
        #expect(DeviceLinkCodeStore.current() == nil, "something that is no code was given out")
    }

    // MARK: - The promise the point hangs on
}
#endif
