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

    static let subsonic = FormSecret(keys: [KeychainKey.subsonicPassword, KeychainKey.subsonicApiKey],
                                     stored: { AppStorageKeys.subsonicStoredPassword })
    static let jellyfin = FormSecret(keys: [KeychainKey.jellyfinPassword, KeychainKey.jellyfinToken],
                                     stored: { AppStorageKeys.jellyfinStoredPassword })
    static let gpodder = FormSecret(keys: [KeychainKey.gpodderPassword], stored: { AppStorageKeys.gpodderStoredPassword })
}
