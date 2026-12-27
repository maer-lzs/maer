// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The secret of a sign-in form, one place for the forms of Subsonic,
/// Jellyfin and gPodder: what the field shows of the stored secret, and
/// the sentence of a write the keychain did not take, for every key the
/// form writes. A form that named fewer keys than it writes said nothing
/// when the others failed: the Subsonic form wrote the API key and asked
/// only about the password.
nonisolated struct FormSecret: Sendable {
    let keys: [String]
    private let stored: @Sendable () -> Secret?

    init(keys: [String], stored: @escaping @Sendable () -> Secret?) {
        self.keys = keys
        self.stored = stored
    }

    var field: String { stored()?.reveal() ?? "" }
    var notStoredSentence: String? { KeychainStore.notStoredSentence(forKeys: keys) }

    /// Whether the stored sign-in still stands although it was to go before
    /// another account, or the same server without encryption, is stored
    /// (`from`, `fromUser`: as stored now). Then the new address is not
    /// stored: the old secret would go there with the next request. The
    /// form says why through `notStoredSentence`.
    func outlives(from stored: String, fromUser: String, to new: String, toUser: String) -> Bool {
        guard ServerAddressSwitch.isAccountSwitch(fromAddress: stored, fromUser: fromUser, toAddress: new, toUser: toUser)
                || ServerAddressSwitch.dropsEncryption(from: stored, to: new) else { return false }
        return keys.contains { KeychainStore.read(forKey: $0) != .missing }
    }

    static let subsonic = FormSecret(keys: [KeychainKey.subsonicPassword, KeychainKey.subsonicApiKey],
                                     stored: { AppStorageKeys.subsonicStoredPassword })
    static let jellyfin = FormSecret(keys: [KeychainKey.jellyfinPassword, KeychainKey.jellyfinToken],
                                     stored: { AppStorageKeys.jellyfinStoredPassword })
    static let gpodder = FormSecret(keys: [KeychainKey.gpodderPassword], stored: { AppStorageKeys.gpodderStoredPassword })
}

/// A secret field of a form: what stands in it, and whether the person typed
/// it or the page filled it in from the keychain. What was only filled in
/// belongs to the stored account and goes to no other; what the person typed
/// goes where they sign in, also when it is the same word.
nonisolated struct SecretField {
    private(set) var text: String
    private(set) var isTyped = false
    /// The page emptied the field because its secret stayed with the account
    /// before: it says so until the person types.
    private(set) var wasLeft = false

    init(_ stored: String) { text = stored }

    /// What the field on the page is bound to. A field hands back what stands
    /// in it when it loses the focus: that is no typing.
    var typing: String {
        get { text }
        set {
            guard newValue != text else { return }
            text = newValue
            isTyped = true
            wasLeft = false
        }
    }

    mutating func fill(_ stored: String) {
        text = stored
        isTyped = false
    }

    /// After a save: `kept` is what the rule of a switch left of the field,
    /// `stored` what the keychain holds now. A word it did not take is still
    /// the person's. `saysWhy`: nothing else on the page says why it went.
    mutating func settle(_ kept: String, stored: String, saysWhy: Bool) {
        wasLeft = saysWhy && kept.isEmpty && !text.isEmpty
        text = kept
        isTyped = isTyped && !kept.isEmpty && kept != stored
    }

    static var leftSentence: String {
        String(localized: "The saved sign-in belongs to the previous account. Enter the one for the new account.")
    }
}
