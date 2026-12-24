// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// A key of the service the keychain did not take at a first meeting of the
/// rounds, with the status it reported, until a handshake holds one.
nonisolated struct MaerSyncKeyNotStored: Equatable, Sendable {
    let status: Int?
}

/// What the sync service page may say about itself.
///
/// Signed in is the way the runners take: a sign-in or a sign-out moves
/// every runner built so far onto the carrier of the moment at once
/// (`AccessFollowers`), and every runner built later chooses from the same
/// access. So the access and the way cannot drift apart, and the page reads
/// the access, the switch and the session's refusals.
nonisolated enum MaerSyncStanding: Equatable {
    /// The one switch above every carrier is off. Nothing travels, no
    /// matter what is set up here.
    case switchedOff
    /// The service carries, now.
    case carrying
    /// Not signed in. This service is simply not the way here; Apple
    /// carries, as it did before.
    case notInUse
    /// **The access is stored and cannot be read now** (the device not
    /// unlocked since it started, or a held key that does not read). No
    /// round runs, and no other way carries in its place.
    case accessUnread
    /// **The service refused this device's token.** Every round of the
    /// session stops on that until somebody signs in again, and the token
    /// is still in the keychain, so "signed in" read off the keychain was
    /// true while nothing travelled. The one dead end a device cannot
    /// leave on its own; the page shows it.
    case tokenRefused
    /// **The service is older than this app**. The rounds stopped
    /// instead of retrying on every occasion; the remedy is on the service,
    /// not on this device.
    case serviceOlder
    /// **The service shows a key other than the one this device holds.**
    /// The rounds stop until the person decides on the page; signed in
    /// with the switch on read as carrying while nothing travelled.
    case keyChangeOpen
    /// **The service answers a way with the same status again and again**
    /// (`MaerSyncFailing`). The rounds keep running; signed in with the
    /// switch on read as carrying while a way, or every way, failed.
    /// `everyWay`: nothing travels at all.
    case failing(status: Int, since: Date, everyWay: Bool)
    /// **The service does not answer at all** (`MaerSyncFailing.isSilent`).
    /// The rounds keep running and what is new waits here; signed in with
    /// the switch on read as carrying meanwhile.
    case silent
    /// **The keychain did not take the service's key at a first meeting**
    /// of the rounds, with the status it reported. No handshake opens
    /// against a key never held; the rounds keep running and ask again,
    /// and the line stands until a handshake holds. Not a halt: nothing
    /// waits for a person's decision.
    case keyNotStored(status: Int?)

    static func standing(syncAcrossDevices: Bool,
                         signedIn: Bool,
                         accessUnread: Bool = false,
                         tokenRefused: Bool = false,
                         serviceOlder: Bool = false,
                         keyChangeOpen: Bool = false,
                         keyNotStored: MaerSyncKeyNotStored? = nil,
                         failing: MaerSyncFailing = MaerSyncFailing()) -> MaerSyncStanding {
        // The switch stands above everything, as everywhere else.
        guard syncAcrossDevices else { return .switchedOff }
        // An older service answers nothing this app can use, token or not.
        if serviceOlder { return .serviceOlder }
        // A refused token stands above the rest: whatever is set up and
        // whatever a runner holds, the session runs nothing until the
        // person signs in again.
        if tokenRefused { return .tokenRefused }
        if keyChangeOpen { return .keyChangeOpen }
        // Before the question of a sign-in: unknown is not signed out.
        if accessUnread { return .accessUnread }
        guard signedIn else { return .notInUse }
        // Above a failing way: no way opens while the key is not held, and
        // the sentence says why instead of a status.
        if let keyNotStored { return .keyNotStored(status: keyNotStored.status) }
        // The later news than a status: any answer ends the silence.
        if failing.isSilent { return .silent }
        if let failed = failing.failing {
            return .failing(status: failed.status, since: failed.since, everyWay: failing.everyWayFails)
        }
        return .carrying
    }

    /// The sentence under the settings' sync switch.
    enum Footer: Equatable {
        /// What travels over the service, said only while it carries.
        case travelsOverService
        /// The service is set up and travels nothing now; its page says why.
        case serviceStands
        /// No service here: iCloud's budget and what it covers.
        case iCloud
    }

    static func footer(standing: MaerSyncStanding, signedIn: Bool) -> Footer {
        guard signedIn else { return .iCloud }
        switch standing {
        case .carrying: return .travelsOverService
        // A way that fails while others carry: something still travels.
        case .failing(_, _, let everyWay): return everyWay ? .serviceStands : .travelsOverService
        default: return .serviceStands
        }
    }
}
