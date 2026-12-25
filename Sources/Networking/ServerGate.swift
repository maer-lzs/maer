// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The sign-in of a guard in front of the music server, typed into its
/// address (`https://name:password@host`). It lies in the keychain of this
/// device alone, under the one key of the server, and the settings hold the
/// address without it. The requests carry it as a header
/// (`ServerHeaders.outgoing`), so no address in memory holds it either, and
/// what lies in a kept address, a picture or a log line never does.
///
/// It guards the host, so it goes to that server alone, on every way out and
/// over every redirect, by the rules of the server headers; a request with
/// an `Authorization` of its own keeps its own. It goes with the server: a
/// new address forgets it, the way up to https keeps it.
///
/// Audiobookshelf and Jellyfin have none: their own sign-in travels in the
/// same header, so such a guard refuses them either way.
nonisolated enum ServerGate {
    static let accountPrefix = "serverGate|"

    private static func key(of address: String) -> String? { ServerAddressSwitch.address(of: address).flatMap(ServerHeaderRule.key) }

    /// The servers with such a sign-in, without it.
    static var bases: [String] { AppStorageKeys.stringArray(AppStorageKeys.serverGateBases) ?? [] }

    private static func note(_ key: String, isHeld: Bool) {
        let now = bases.filter { $0 != key } + (isHeld ? [key] : [])
        AppStorageKeys.set(now.isEmpty ? nil : now, for: AppStorageKeys.serverGateBases)
    }

    /// The address as it is kept: its sign-in goes to the keychain. One the
    /// keychain does not take stays in the address, and the next start tries
    /// again.
    private static func kept(_ address: String) -> String {
        guard let url = ServerAddressSwitch.address(of: address), let login = StationSignIn.of(url.absoluteString),
              let key = ServerHeaderRule.key(url) else { return address }
        guard hold(CredentialLine.line(user: login.user, password: login.password), under: key) else {
            Logger.library.error("SERVERGATE a sign-in stays in the address host=\(url.host ?? "-", privacy: .public): the keychain did not take it")
            return address
        }
        return KnownServers.withoutSignIn(address)
    }

    private static func hold(_ line: String, under key: String) -> Bool {
        guard KeychainStore.save(line, forKey: accountPrefix + key),
              KeychainStore.read(forKey: accountPrefix + key) == .value(Secret(line)) else { return false }
        note(key, isHeld: true)
        return true
    }

    /// A new address of the music server, on its way into the settings.
    static func keep(_ address: String) {
        let former = AppStorageKeys.string(AppStorageKeys.subsonicServerURL) ?? ""
        let bare = kept(address)
        AppStorageKeys.set(bare, for: AppStorageKeys.subsonicServerURL)
        left(former, for: bare)
    }

    /// `former` made way for `address`, both as they are kept. The same
    /// server under https takes the sign-in along; everywhere else it is
    /// forgotten.
    private static func left(_ former: String, for address: String) {
        guard let old = key(of: former), old != key(of: address), bases.contains(old) else { return }
        if let new = key(of: address), !bases.contains(new),
           !ServerAddressSwitch.isSwitch(from: former, to: address), !ServerAddressSwitch.dropsEncryption(from: former, to: address) {
            // One that cannot be read or laid down now stays where it is.
            guard let line = KeychainStore.read(forKey: accountPrefix + old).secret, hold(line.reveal(), under: new) else { return }
        }
        KeychainStore.delete(forKey: accountPrefix + old)
        note(old, isHeld: false)
    }

    /// Each server with its sign-in as the header it travels in; nil while
    /// one of them cannot be read.
    static func entries() -> [ServerHeaderRule.Entry]? {
        var out: [ServerHeaderRule.Entry] = []
        for name in bases {
            switch KeychainStore.read(forKey: accountPrefix + name) {
            case .unreadable: return nil
            // A damaged one never heals: the server asks again.
            case .missing, .undecodable: continue
            case .value(let line):
                guard let login = CredentialLine.split(line.reveal()), let base = URL(string: name) else { continue }
                let value = "Basic " + Data("\(login.user):\(login.password)".utf8).base64EncodedString()
                out.append(.init(base: base, headers: [.init(name: "Authorization", value: value)]))
            }
        }
        return out
    }

    /// The step of an update: the sign-in out of the address kept before,
    /// ahead of the first client that reads it.
    static func takeFromAddress() {
        guard let typed = AppStorageKeys.string(AppStorageKeys.subsonicServerURL) else { return }
        let bare = kept(typed)
        guard bare != typed else { return }
        // The covers learned of the songs lie under the address as it stood.
        // They go first: an end in between repeats the step.
        let user = AppStorageKeys.subsonicUsernameValue
        SongCoverArtMemo.follow(to: "\(bare)|\(user)") { $0 == "\(typed)|\(user)" }
        AppStorageKeys.set(bare, for: AppStorageKeys.subsonicServerURL)
    }
}
