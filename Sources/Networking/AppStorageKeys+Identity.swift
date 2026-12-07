// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Security

/// The keychain's side of the settings door for the names this device keeps
/// for itself (`StoredIdentity`). It stands in Networking, beside the
/// keychain, so the models name no layer above them.
extension AppStorageKeys {
    /// The second place of those names: the keychain, for the app's own
    /// store only. A store of its own (a witness's suite) has none, so it
    /// never reaches the device's keychain. The items never leave this
    /// device (`ThisDeviceOnly`): a device id that travelled by backup would
    /// make two devices one for the server. A name is no secret; the
    /// keychain's door hands it out as one, so it is revealed here.
    nonisolated static func identityShelf(for defaults: UserDefaults) -> IdentityShelf {
        defaults === UserDefaults.standard ? keychainShelf : .absent
    }

    nonisolated private static let keychainShelf = IdentityShelf(
        read: { key in
            switch KeychainStore.read(forKey: key) {
            case .value(let secret): .value(secret.reveal())
            case .missing, .undecodable: .missing
            case .unreadable: .unreadable
            }
        },
        write: { KeychainStore.save($0, forKey: $1, accessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly) })

    /// Stable device id for gpodder sync (created once, then fixed), kept
    /// in the keychain as well; nil while it reads nowhere (before the first
    /// unlock), and the sync waits instead of showing the server a new device.
    static var gpodderDeviceIdValue: String? {
        StoredIdentity.resolve(defaultsKey: "gpodderDeviceId", shelfKey: StoredIdentity.ShelfKey.gpodderDeviceId,
                               label: "gpodder device id", defaults: .standard,
                               shelf: identityShelf(for: .standard)) {
            "maer-" + UUID().uuidString.prefix(8).lowercased()
        }
    }

    /// Stable per-install device id (Jellyfin session identity), kept in the
    /// keychain as well; nil while it reads nowhere (before the first
    /// unlock), and no client is built instead of a new device.
    static var jellyfinDeviceIdValue: String? {
        StoredIdentity.resolve(defaultsKey: jellyfinDeviceId, shelfKey: StoredIdentity.ShelfKey.jellyfinDeviceId,
                               label: "jellyfin device id", defaults: .standard,
                               shelf: identityShelf(for: .standard)) {
            UUID().uuidString
        }
    }
}
