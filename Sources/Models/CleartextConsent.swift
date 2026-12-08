// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The person's consent to send to a public address over plain http, kept
/// per exact address on this device. Without it nothing goes to such an
/// address, no sign-in and no request in the background; the consent is
/// given only through the question before a sign-in, a changed address asks
/// anew, and signing out forgets it.
nonisolated enum CleartextConsent {
    /// The key of an address: scheme, host without case, port and path,
    /// without a trailing slash. Nil for an address that does not read.
    static func key(of address: String) -> String? {
        nil
    }

    static func isGiven(_ address: String, defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        false
    }

    static func give(_ address: String, defaults: UserDefaults = AppStorageKeys.store) {}

    static func forget(_ address: String, defaults: UserDefaults = AppStorageKeys.store) {}

    /// Whether a request may go to this address now.
    static func mayReach(_ address: String, defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        true
    }

    /// The step of the update: a source signed in over public http before
    /// this build has the consent, once, so nothing breaks off.
    static func seedFromConfigured(_ addresses: [String], defaults: UserDefaults = AppStorageKeys.store) {}
}

/// A request to a public http address without the person's consent, not sent.
nonisolated struct CleartextRefusal: Error, Equatable {
    let host: String
}
