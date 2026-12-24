// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Synchronization

/// Whether a sign-in that waited for its server is still the person's last
/// word. A sign-in begins a turn before it asks, a sign-out ends whichever
/// runs, and a newer sign-in overtakes the older one. Right before its first
/// write, with no wait in between, a sign-in asks whether its turn holds;
/// one that is over stores nothing and says nothing.
nonisolated final class SignInTurns: Sendable {
    /// The services whose page may go while its sign-in still runs.
    enum Service: Hashable, Sendable { case maerSync, pinchflat }

    private let latest = Mutex(0)

    /// The turn of a sign-in that starts now.
    func begin() -> Int {
        latest.withLock { latest in
            latest += 1
            return latest
        }
    }

    /// The person signed out.
    func end() { latest.withLock { $0 += 1 } }

    func holds(_ turn: Int) -> Bool { latest.withLock { $0 == turn } }

    // MARK: One per service

    /// The settings are part of the place: a sign-in in other settings is
    /// another device's.
    private struct Place: Hashable {
        let service: Service
        let settings: ObjectIdentifier
    }
    private static let all = Mutex<[Place: SignInTurns]>([:])

    /// The turns of a service for the whole app, whichever page asks.
    static func of(_ service: Service) -> SignInTurns {
        let place = Place(service: service, settings: ObjectIdentifier(AppStorageKeys.store))
        return all.withLock { all in
            if let turns = all[place] { return turns }
            let turns = SignInTurns()
            all[place] = turns
            return turns
        }
    }
}
