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

/// The name an account's stock goes by on this device, across a change of
/// the service's key. An identity names its service by the key's
/// fingerprint, so a new key the person accepts would name the same account
/// anew, and every family would lay its stock aside as at a change of
/// account. The services whose key changed are kept here with the first name
/// they were known by, and the holders, the rests, the stamps of the
/// choices, the resting sign-ins and the holding of gpodder all stay under
/// the one name made from it: nothing is moved. One value, written before
/// the new key is held (`ServiceKeyPin.hold`): a run that ends in between
/// finds the same name under either key, and a value that cannot be kept
/// holds the key back. Another account, or another service, is another name
/// as before.
nonisolated enum StockService {
    static let key = "maerSyncStockServices"

    /// The first name by each later fingerprint; empty when no key changed,
    /// nil while neither place reads (`StoredIdentity`) or both are damaged.
    private static func firsts(in defaults: UserDefaults, shelf: IdentityShelf) -> [String: String]? {
        // A damaged value here is not settled: that would write it over the
        // one of the second place.
        if let text = defaults.string(forKey: key), !text.isEmpty, table(text) == nil {
            guard case .value(let kept) = shelf.read(StoredIdentity.ShelfKey.stockServices), let known = table(kept) else { return nil }
            defaults.set(kept, forKey: key)
            Logger.library.notice("IDENTITY stock services taken from the keychain")
            return known
        }
        switch StoredIdentity.settled(defaultsKey: key, shelfKey: StoredIdentity.ShelfKey.stockServices, label: "stock services",
                                      defaults: defaults, shelf: shelf) {
        case .use(let text), .restore(let text): return table(text)
        case .hold: return nil
        case .create: return [:]
        }
    }

    private static func table(_ text: String) -> [String: String]? {
        do {
            return try JSONDecoder().decode([String: String].self, from: Data(text.utf8))
        } catch {
            Logger.library.error("IDENTITY stock services do not decode: \(FailureReason.of(error), privacy: .public)")
            return nil
        }
    }

    /// The name of the stock of `identity`; nil while it cannot be told.
    static func name(of identity: MaerSyncIdentity, in defaults: UserDefaults, shelf: IdentityShelf) -> String? {
        firsts(in: defaults, shelf: shelf).map { name(service: identity.service, owner: identity.owner, firsts: $0) }
    }

    /// The names of the same account under the keys its service had before.
    static func earlier(than identity: MaerSyncIdentity, in defaults: UserDefaults, shelf: IdentityShelf) -> [MaerSyncIdentity] {
        guard let known = firsts(in: defaults, shelf: shelf), let first = known[identity.service] else { return [] }
        return Set(known.filter { $0.value == first }.keys).union([first]).subtracting([identity.service]).sorted()
            .map { MaerSyncIdentity(service: $0, owner: identity.owner) }
    }

    private static func name(service: String, owner: String, firsts: [String: String]) -> String {
        MaerSyncIdentity(service: firsts[service] ?? service, owner: owner).scope
    }

    /// `next` takes the place of the name `held` for the service at one
    /// address. False when that cannot be kept now: the key is then not to
    /// be held. A service `owner` has a stock with already (`stands`, by
    /// name) keeps its own name: the two were two services here, and their
    /// stocks stay apart. `onlyIfStanding`: only where a stock stands under
    /// `held`, for a first key, which names a service this device may know
    /// by no other name. `isAnother`: whether this device holds `next` for
    /// another address already; that is a service of its own here, and its
    /// other accounts, whose stocks cannot be asked for by name, keep theirs.
    static func note(_ next: String, succeeds held: String, onlyIfStanding: Bool = false, isAnother: () -> Bool = { false }, owner: String,
                     in defaults: UserDefaults, shelf: IdentityShelf, stands: (String) throws -> Bool) -> Bool {
        guard var known = firsts(in: defaults, shelf: shelf) else { return false }
        let first = known[held] ?? held
        guard (known[next] ?? next) != first else { return true }
        do {
            if onlyIfStanding, try !stands(name(service: held, owner: owner, firsts: known)) { return true }
            guard !isAnother(), try !stands(name(service: next, owner: owner, firsts: known)) else {
                Logger.library.notice("IDENTITY the key now held has a stock of its own here; the stocks stay apart")
                return true
            }
            known[next] = first
            StoredIdentity.store(String(decoding: try JSONEncoder().encode(known), as: UTF8.self), defaultsKey: key,
                                 shelfKey: StoredIdentity.ShelfKey.stockServices, defaults: defaults, shelf: shelf)
            return true
        } catch {
            Logger.library.error("IDENTITY the new key is not kept with its service: \(FailureReason.of(error), privacy: .public)")
            return false
        }
    }
}
