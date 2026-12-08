// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The step of the update to the own API key field. Before it, a server
/// signed in with the key had the key in the password field and the choice
/// stored per server; the field takes the key, the password field is
/// emptied (`SubsonicSignIn.moved`). Once: a mark keeps it from running
/// again. A keychain that cannot be read now (before the first unlock)
/// leaves the step for the next start.
enum SubsonicApiKeyMove {
    static func run(defaults: UserDefaults = AppStorageKeys.store) {
        guard !defaults.bool(forKey: AppStorageKeys.subsonicKeyFieldMoved) else { return }
        guard let url = SubsonicClient.address(AppStorageKeys.subsonicServerURLValue),
              SubsonicClient.negotiatedSignIn(server: SubsonicClient.serverKey(for: url)) == .apiKey else {
            defaults.set(true, forKey: AppStorageKeys.subsonicKeyFieldMoved)
            return
        }
        let stored: Secret
        switch KeychainStore.read(forKey: KeychainKey.subsonicPassword) {
        case .value(let secret): stored = secret
        case .missing:
            defaults.set(true, forKey: AppStorageKeys.subsonicKeyFieldMoved)
            return
        default: return
        }
        let key: Secret?
        switch KeychainStore.read(forKey: KeychainKey.subsonicApiKey) {
        case .value(let secret): key = secret
        case .missing: key = nil
        default: return
        }
        // The one place this step takes the two secrets out: it moves one
        // from the password's place to the key's.
        let (inField, inKeyField) = (stored.reveal(), key?.reveal())
        let after = SubsonicSignIn.moved(keyChosen: true, password: inField, key: inKeyField)
        if after.key != inKeyField {
            // The key stands in its field before the password field is
            // emptied: a write that failed keeps both where they were.
            guard AppStorageKeys.setSubsonicApiKey(after.key ?? "") else { return }
            guard AppStorageKeys.setSubsonicPassword(after.password ?? "") else {
                Logger.music.error("SUBSONIC the key moved, the password field could not be emptied; it stays")
                return
            }
            Logger.music.notice("SUBSONIC the key moved from the password field to its own field")
        }
        defaults.set(true, forKey: AppStorageKeys.subsonicKeyFieldMoved)
    }
}
