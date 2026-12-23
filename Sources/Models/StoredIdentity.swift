// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// A name this device keeps for itself (the device id a server knows it by,
/// the account that owns the stock), read from the defaults and from its
/// second place in the keychain. The defaults cannot say whether they could
/// not read: before the first unlock they read empty. A name made new then
/// is a new device for the server, or the stock of another account; so a
/// name that reads nowhere now is held, never made new.
nonisolated enum StoredIdentity {
    enum Decision: Equatable {
        /// The defaults hold it.
        case use(String)
        /// Only the keychain holds it: it goes back into the defaults.
        case restore(String)
        /// Nothing reads now: nothing is written, the way waits.
        case hold
        /// Neither place holds one: a new one is made.
        case create
    }

    /// The names of the second places, one per name.
    enum ShelfKey {
        static let gpodderDeviceId = "gpodderDeviceId"
        static let jellyfinDeviceId = "jellyfinDeviceId"
        static let stockOwner = "maerSyncStockOwner"
        static let stockServices = "maerSyncStockServices"
    }

    /// `defaultsValue`: the text in the defaults; `defaultsHoldsOther`: the
    /// key stands but holds no text; `keychainValue`, `keychainReadable`:
    /// the second place. Pure.
    static func decide(defaultsValue: String?, defaultsHoldsOther: Bool,
                       keychainValue: String?, keychainReadable: Bool) -> Decision {
        if let defaultsValue, !defaultsValue.isEmpty { return .use(defaultsValue) }
        if let keychainValue, !keychainValue.isEmpty { return .restore(keychainValue) }
        // A value that is no text is not "none": made new over it, the name
        // it was meant to hold would be gone.
        if defaultsHoldsOther || !keychainReadable { return .hold }
        return .create
    }

    /// The name under `defaultsKey`, kept on `shelf` under `shelfKey` as
    /// well; nil while it is held. `make` gives a new one. The label names
    /// the name in the log, never its value.
    static func resolve(defaultsKey: String, shelfKey: String, label: String,
                        defaults: UserDefaults, shelf: IdentityShelf,
                        make: () -> String) -> String? {
        switch settled(defaultsKey: defaultsKey, shelfKey: shelfKey, label: label,
                       defaults: defaults, shelf: shelf) {
        case .use(let value), .restore(let value):
            return value
        case .hold:
            return nil
        case .create:
            let value = make()
            store(value, defaultsKey: defaultsKey, shelfKey: shelfKey, defaults: defaults, shelf: shelf)
            return value
        }
    }

    /// Reads both places and settles them: a name in the defaults goes onto
    /// the shelf where it is missing there, a name only on the shelf goes
    /// back into the defaults. `.create` writes nothing: making a name is
    /// the caller's (the stock owner never makes one).
    static func settled(defaultsKey: String, shelfKey: String, label: String,
                        defaults: UserDefaults, shelf: IdentityShelf) -> Decision {
        let text = defaults.string(forKey: defaultsKey)
        let holdsOther = text == nil && defaults.object(forKey: defaultsKey) != nil
        let kept = shelf.read(shelfKey)
        let keptValue: String? = if case .value(let value) = kept { value } else { nil }
        let readable = kept != .unreadable
        let decision = decide(defaultsValue: text, defaultsHoldsOther: holdsOther,
                              keychainValue: keptValue, keychainReadable: readable)
        switch decision {
        case .use(let value):
            if readable, keptValue != value { _ = shelf.write(value, shelfKey) }
        case .restore(let value):
            defaults.set(value, forKey: defaultsKey)
            Logger.library.notice("IDENTITY \(label, privacy: .public) restored from the keychain")
        case .hold:
            Logger.library.notice("IDENTITY \(label, privacy: .public) held: nothing reads now (other=\(holdsOther))")
        case .create:
            break
        }
        return decision
    }

    /// Writes a name to both places.
    static func store(_ value: String, defaultsKey: String, shelfKey: String,
                      defaults: UserDefaults, shelf: IdentityShelf) {
        defaults.set(value, forKey: defaultsKey)
        _ = shelf.write(value, shelfKey)
    }
}

/// What the second place says of a name.
nonisolated enum ShelfRead: Equatable, Sendable {
    case value(String)
    case missing
    /// It cannot be read now (before the first unlock).
    case unreadable
}

/// The second place of a stored name, handed in so a witness keeps its own.
/// The app's shelf is the keychain behind the settings door
/// (`AppStorageKeys.identityShelf(for:)`).
nonisolated struct IdentityShelf: Sendable {
    var read: @Sendable (String) -> ShelfRead
    var write: @Sendable (_ value: String, _ key: String) -> Bool

    /// No second place: reads nothing, keeps nothing.
    static let absent = IdentityShelf(read: { _ in .missing }, write: { _, _ in true })
}
