// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog
import Security

/// Where this device holds on to a service's static key, and why it holds it
/// HERE and nowhere else.
///
/// **It never travels, and that is the invariant the whole point stands on.**
/// A pin that travelled over the very channel it protects would cancel
/// itself: whoever could plant a document in the sync could plant the pin
/// beside it, and the device would trust exactly the key the attacker wanted.
/// So nothing here is `synchronizable`, and a fence holds that the word never
/// appears in this file.
///
/// **And it does not move to other hardware through a backup**, which is
/// what `ThisDeviceOnly` promises: a backup restored onto a new device
/// leaves the pin behind, and that device meets the service again. The
/// device link code takes the ordinary accessibility on purpose: it is a
/// RECOVERY key, and losing it with a broken phone would lose the feed
/// credentials for good. A pin is the opposite kind of thing, a memory of a
/// MEETING; a memory carried onto new hardware would make a device trust a
/// key it never saw offered, which is the one thing first use is supposed
/// to establish.
///
/// **Per service address**, because a person can point the app at a different
/// service, and the second one is not the first one changing its key.
nonisolated enum ServiceKeyPin {
    /// The keychain account for one service address.
    ///
    /// The HOST and the port, not the whole address: a path or a query does
    /// not make it a different service, and a trailing slash certainly does
    /// not. Lowercased, because a host is case insensitive and a person who
    /// retypes it with a capital would otherwise be meeting a stranger. The
    /// port a scheme has anyway is left out for the same reason.
    static func account(for baseURL: URL) -> String? {
        account(for: baseURL, port: baseURL.port == defaultPort(of: baseURL) ? nil : baseURL.port)
    }

    /// The account a pin was held under when the address spelled out the
    /// port of its scheme, for an address that spells it and for one that
    /// leaves it out; nil for every other port. Read when the account above
    /// holds nothing, so a pin held there still counts.
    static func spelledAccount(for baseURL: URL) -> String? {
        guard let own = defaultPort(of: baseURL), baseURL.port == nil || baseURL.port == own else { return nil }
        return account(for: baseURL, port: own)
    }

    private static func account(for baseURL: URL, port: Int?) -> String? {
        guard let host = baseURL.host?.lowercased(), !host.isEmpty else { return nil }
        return "serviceKeyPin:\(host)" + (port.map { ":\($0)" } ?? "")
    }

    private static func defaultPort(of baseURL: URL) -> Int? {
        switch baseURL.scheme?.lowercased() {
        case "https": 443
        case "http": 80
        default: nil
        }
    }

    /// What the keychain says about the pin: held, none, or there but not
    /// readable now (a locked device, an error). Unreadable is not none:
    /// reading it as none would hold the key on offer over the pin.
    enum PinRead: Equatable {
        case held(String), none, unreadable, damaged

        var held: String? { if case .held(let value) = self { value } else { nil } }
    }

    static func reading(_ read: KeychainRead) -> PinRead {
        switch read {
        case .value(let value): value.isEmpty ? .none : .held(value.reveal())
        case .missing: .none
        case .unreadable: .unreadable
        // There but not decodable: reading again does not heal it.
        case .undecodable: .damaged
        }
    }

    /// The pin as the keychain reads it now.
    static func read(for baseURL: URL) -> PinRead {
        guard let account = account(for: baseURL) else { return .none }
        let held = reading(KeychainStore.read(forKey: account))
        guard held == .none, let spelled = spelledAccount(for: baseURL) else { return held }
        return reading(KeychainStore.read(forKey: spelled))
    }

    /// Hold on to a fingerprint for that service.
    ///
    /// Deliberately blunt: it overwrites. The guard against overwriting by
    /// accident is not here but in `ServiceKeyTrust`, which is pure and
    /// testable, and in the one caller that has a changed key in hand and a
    /// person's answer to go with it.
    ///
    /// Says whether it wrote. Nothing held is not held: an empty
    /// fingerprint, an address without a host and a keychain that refuses
    /// all say false, and every caller stops on it, because a key never
    /// held lets every key count as the first one.
    ///
    /// The stocks of the service's accounts keep their name first
    /// (`keepsItsStocks`); without that no key is held.
    ///
    /// `adding` is the keychain's add, handed in so a witness can let it
    /// refuse; the app passes nothing.
    static func hold(_ fingerprint: String, for baseURL: URL,
                     adding: (CFDictionary) -> OSStatus = { KeychainCalls.current.add($0) }) -> Bool {
        guard let account = account(for: baseURL), !fingerprint.isEmpty else { return false }
        guard keepsItsStocks(under: fingerprint, at: baseURL) else { return false }
        guard KeychainStore.save(fingerprint, forKey: account,
                                 accessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, adding: adding) else {
            let code = failedStatus(for: baseURL)
            Logger.library.error("service key not pinned status=\(code.map(String.init) ?? "-", privacy: .public)")
            return false
        }
        Logger.library.log("service key pinned")
        return true
    }

    /// The name the service's stocks go by stays what it was under the key
    /// held here before, or under the address where a device was signed in
    /// before it met a key (`StockService`). False when that cannot be kept
    /// now. A held key that is damaged names no service to go on from.
    private static func keepsItsStocks(under fingerprint: String, at baseURL: URL) -> Bool {
        let before: String
        let pin = read(for: baseURL)
        switch pin {
        case .held(let held): before = held
        case .none: before = "address:\(baseURL.absoluteString)"
        case .unreadable: return false
        case .damaged: return true
        }
        let defaults = AppStorageKeys.store
        let shelf = AppStorageKeys.identityShelf(for: defaults)
        return StockService.note(fingerprint, succeeds: before, onlyIfStanding: pin == .none, isAnother: { isHeld(fingerprint, besides: baseURL) },
                                 owner: AppStorageKeys.maerSyncOwnerValue.trimmingCharacters(in: .whitespacesAndNewlines),
                                 in: defaults, shelf: shelf) { name in
            if StockOwner.owner(in: defaults, shelf: shelf) == name { return true }
            return try MaerDatabase.restingShelf?.holdsStock(of: name) ?? false
        }
    }

    /// Whether this device holds `fingerprint` for another address. A
    /// listing that does not read says no: the pin of this address read just
    /// before, so an item of another one is damaged, and that must not keep
    /// a person from accepting a key for good.
    private static func isHeld(_ fingerprint: String, besides baseURL: URL) -> Bool {
        let own = [account(for: baseURL), spelledAccount(for: baseURL)]
        return (KeychainStore.values(withPrefix: "serviceKeyPin:") ?? [:]).contains { $0.value == fingerprint && !own.contains($0.key) }
    }

    /// The status of the last hold for that service that failed, until one
    /// holds: the number its sentence carries.
    static func failedStatus(for baseURL: URL) -> OSStatus? {
        account(for: baseURL).flatMap { KeychainStore.failedStatus(forKey: $0) }
    }

    // There is deliberately no way to let go. A sign out keeps the pin: the
    // pin's whole worth is that a different key is an EVENT, and a sign out
    // is not a reason to forget whom this device has met. A service that
    // really changed its key is accepted through the event, and accepting
    // overwrites.
}

extension ServiceKeyTrust {
    /// The meeting by what the pin reads. A damaged pin (there, not
    /// decodable; reading again does not heal it) asks like a changed key
    /// with not readable as the held side; accepting the offered key holds
    /// it over the damaged one. A pin that cannot be read now stops: it may
    /// read in a moment.
    nonisolated static func meeting(pin: ServiceKeyPin.PinRead, offered: String, accepting: String?) -> Meeting {
        switch pin {
        case .unreadable:
            return .stopUnreadable
        case .damaged:
            return accepting == offered ? .hold(offered) : .ask(held: unreadableHeld, offered: offered)
        case .held, .none:
            switch standing(held: pin.held, offered: offered) {
            case .first: return .hold(offered)
            case .unchanged: return .proceed
            case .changed(let held, _): return accepting == offered ? .hold(offered) : .ask(held: held, offered: offered)
            }
        }
    }
}
