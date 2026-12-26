// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The sign-in of a station whose address was entered with a name and a
/// password (`https://name:password@host/stream`): it stands in the keychain
/// of this device alone, under the station's id. The lists and what travels
/// carry the bare address; another device asks once the server refuses.
nonisolated enum StationAccess {
    static func account(_ stationId: String) -> String { "stationAuth." + stationId }

    /// The station as a list keeps it: its sign-in goes to the keychain,
    /// its address stays bare. A keychain that does not take it leaves the
    /// station as it is, and the next write or start tries again.
    static func kept(_ station: RadioStation) -> RadioStation {
        guard let found = StationSignIn.of(station.streamURL) else { return station }
        guard set(station.id, user: found.user, password: found.password) else { return station }
        return StationSignIn.bare(station)
    }

    /// Says whether the keychain holds it as written.
    static func set(_ stationId: String, user: String, password: String) -> Bool {
        let line = CredentialLine.line(user: user, password: password)
        guard KeychainStore.save(line, forKey: account(stationId)),
              KeychainStore.read(forKey: account(stationId)) == .value(Secret(line)) else {
            Logger.library.error("RADIO sign-in of a station not taken by the keychain id=\(LogId.of(stationId), privacy: .public)")
            return false
        }
        return true
    }

    /// Whether a sign-in entered now for this address asks first.
    static func asksFirst(_ address: String, user: String, password: String) -> Bool { false }

    /// A list as it is written over the one that lies there. A sign-in that
    /// still stands in an address there goes to the keychain before a bare
    /// station of another device takes its place, and the address stays while
    /// the keychain takes nothing. The sign-in of a station that leaves its
    /// last list is forgotten.
    static func list(_ given: [RadioStation], over there: [RadioStation],
                     standsElsewhere: (_ stationId: String) -> Bool) -> [RadioStation] {
        let held = there.filter(\.isManual)
        for gone in held where !given.contains(where: { $0.id == gone.id }) && !standsElsewhere(gone.id) { forget(gone.id) }
        return given.map { station in
            guard station.isManual else { return station }
            if StationSignIn.of(station.streamURL) == nil,
               let here = held.first(where: { $0.id == station.id }), StationSignIn.of(here.streamURL) != nil,
               StationSignIn.of(kept(here).streamURL) != nil { return here }
            return kept(station)
        }
    }

    static func isHeld(_ stationId: String) -> Bool { KeychainStore.read(forKey: account(stationId)) != .missing }

    /// The station stands in no list any more.
    static func forget(_ stationId: String) { KeychainStore.delete(forKey: account(stationId)) }

    /// The headers of a stream of the station for one address: the sign-in
    /// at the station's own host and never from https down to http, none for
    /// every other address, nil while it cannot be read.
    static func headers(for station: RadioStation, to url: URL) -> [String: String]? {
        guard SignInReach.mayCarry(own: URL(string: station.streamURL), target: url) else { return [:] }
        switch KeychainStore.read(forKey: account(station.id)) {
        case .unreadable: return nil
        // A damaged one never heals: the station asks for its sign-in anew.
        case .missing, .undecodable: return [:]
        case .value(let secret):
            guard let login = CredentialLine.split(secret.reveal()) else { return [:] }
            return ["Authorization": "Basic " + Data("\(login.user):\(login.password)".utf8).base64EncodedString()]
        }
    }

    /// The step of an update: the sign-ins of the stations kept before.
    /// `restate` gets every station whose statement went out with one.
    static func takeOut(defaults: UserDefaults = AppStorageKeys.store,
                        restate: (_ prefix: String, _ station: RadioStation) -> Void) {
        for (key, prefix) in [(RadioStore.manualKey, UserChoiceCatalog.manualStationPrefix),
                              (RadioStore.favoritesKey, UserChoiceCatalog.favoritePrefix),
                              (RadioStore.recentsKey, UserChoiceCatalog.recentStationPrefix),
                              (RadioStore.mostPlayedKey, "")] {
            RadioStore.takeOutSignIns(key, defaults: defaults) { station in
                if !prefix.isEmpty { restate(prefix, station) }
            }
        }
    }
}
