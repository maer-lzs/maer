// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Red stub: the secret of a sign-in form, the Subsonic entry names only
/// the password.
nonisolated struct FormSecret: Sendable {
    let keys: [String]
    private let stored: @Sendable () -> Secret?

    init(keys: [String], stored: @escaping @Sendable () -> Secret?) {
        self.keys = keys
        self.stored = stored
    }

    var field: String { stored()?.reveal() ?? "" }
    var notStoredSentence: String? { KeychainStore.notStoredSentence(forKeys: keys) }

    static let subsonic = FormSecret(keys: [KeychainKey.subsonicPassword], stored: { AppStorageKeys.subsonicStoredPassword })
    static let jellyfin = FormSecret(keys: [KeychainKey.jellyfinPassword, KeychainKey.jellyfinToken],
                                     stored: { AppStorageKeys.jellyfinStoredPassword })
    static let gpodder = FormSecret(keys: [KeychainKey.gpodderPassword], stored: { AppStorageKeys.gpodderStoredPassword })
}
