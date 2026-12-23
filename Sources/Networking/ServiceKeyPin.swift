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
    /// retypes it with a capital would otherwise be meeting a stranger.
    static func account(for baseURL: URL) -> String? {
        guard let host = baseURL.host?.lowercased(), !host.isEmpty else { return nil }
        let port = baseURL.port.map { ":\($0)" } ?? ""
        return "serviceKeyPin:\(host)\(port)"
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
        return reading(KeychainStore.read(forKey: account))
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
    /// `adding` is the keychain's add, handed in so a witness can let it
    /// refuse; the app passes nothing.
    static func hold(_ fingerprint: String, for baseURL: URL,
                     adding: (CFDictionary) -> OSStatus = { KeychainCalls.current.add($0) }) -> Bool {
        guard let account = account(for: baseURL), !fingerprint.isEmpty else { return false }
        guard KeychainStore.save(fingerprint, forKey: account,
                                 accessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, adding: adding) else {
            let code = failedStatus(for: baseURL)
            Logger.library.error("service key not pinned status=\(code.map(String.init) ?? "-", privacy: .public)")
            return false
        }
        Logger.library.log("service key pinned")
        return true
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
