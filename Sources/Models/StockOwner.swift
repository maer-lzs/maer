// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// Whose the device's own stock is: the identity (`MaerSyncIdentity.scope`)
/// the local listening stands, playlists, choices and feed access belong
/// to. Kept on the device, so a change of account counts across a sign-out
/// and a restart: A, signed out, then B is a switch; A, signed out, then A
/// again is none. The first sign-in of a device without an owner takes the
/// stock over, as it always did.
nonisolated enum StockOwner {
    static let key = "maerSyncStockOwner"

    enum Change: Equatable {
        /// Nothing changes hands: signed out, or the owner signed in again.
        case none
        /// The first sign-in of the device: its stock becomes this account's.
        case first(String)
        /// Another account than the stock's owner.
        case switched(from: String, to: String)

        var isSwitch: Bool {
            if case .switched = self { return true }
            return false
        }
    }

    /// `owner`: whose the stock is; `now`: the identity signed in, nil when
    /// signed out. Signing out keeps the owner.
    static func change(owner: String?, now: String?) -> Change {
        guard let now else { return .none }
        guard let owner else { return .first(now) }
        return owner == now ? .none : .switched(from: owner, to: now)
    }

    /// What the device knows of the owner now.
    enum Read: Equatable {
        case owner(String)
        /// No owner in either place: the next sign-in takes the stock.
        case none
        /// Nothing reads now (before the first unlock, or a value that is no
        /// text): no owner is written and no switch is judged.
        case held
    }

    /// The owner, also from its second place in the keychain
    /// (`StoredIdentity`); before, a nil read made the signed-in account the
    /// owner without a switch. The shelf comes from the caller
    /// (`AppStorageKeys.identityShelf(for:)`, beside the keychain).
    static func read(in defaults: UserDefaults, shelf: IdentityShelf) -> Read {
        switch StoredIdentity.settled(defaultsKey: key, shelfKey: StoredIdentity.ShelfKey.stockOwner, label: "stock owner",
                                      defaults: defaults, shelf: shelf) {
        case .use(let owner), .restore(let owner): return .owner(owner)
        case .hold: return .held
        case .create: return .none
        }
    }

    /// The owner, nil when there is none or it is held; for the callers
    /// that only name the former owner.
    static func owner(in defaults: UserDefaults, shelf: IdentityShelf) -> String? {
        if case .owner(let owner) = read(in: defaults, shelf: shelf) { return owner }
        return nil
    }

    static func setOwner(_ scope: String, in defaults: UserDefaults, shelf: IdentityShelf) {
        StoredIdentity.store(scope, defaultsKey: key, shelfKey: StoredIdentity.ShelfKey.stockOwner,
                             defaults: defaults, shelf: shelf)
    }
}

/// The name an account's stock goes by on this device.
nonisolated enum StockService {
    static let key = "maerSyncStockServices"

    static func name(of identity: MaerSyncIdentity, in defaults: UserDefaults, shelf: IdentityShelf) -> String? { identity.scope }

    static func note(_ next: String, succeeds held: String, onlyIfStanding: Bool = false, isAnother: () -> Bool = { false }, owner: String,
                     in defaults: UserDefaults, shelf: IdentityShelf, stands: (String) throws -> Bool) -> Bool { true }
}
