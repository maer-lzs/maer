// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The new address the app named for a server that redirects to another host
/// (`ForeignRedirect.moved`), kept on this device. A person who enters it
/// answers the sentence, so it is the same server; every other address is
/// another one (`ServerAddressSwitch`). The name stays when the server is away
/// or the app starts anew: the person read it before.
nonisolated enum NamedAddress {
    /// The name of a server (`ServerAddressSwitch.serverKey`) → the one it
    /// moved to, with the folder it lives in there.
    private static func names(_ defaults: UserDefaults) -> [String: String] {
        defaults.dictionary(forKey: AppStorageKeys.namedServerAddresses) as? [String: String] ?? [:]
    }

    private static func keep(_ name: String, of server: String, in defaults: UserDefaults) {
        var all = names(defaults)
        guard all[server] != name else { return }
        all[server] = name
        CorruptStore.setAsideUnlessTable(of: String.self, defaultsKey: AppStorageKeys.namedServerAddresses, defaults: defaults, label: "SERVER named addresses")
        defaults.set(all, forKey: AppStorageKeys.namedServerAddresses)
    }

    static func note(_ finding: ForeignRedirect?, server: URL, in defaults: UserDefaults = AppStorageKeys.store) {
        guard case .moved(let address) = finding, let old = ServerAddressSwitch.serverKey(of: server.absoluteString),
              let new = ServerAddressSwitch.serverKey(of: "https://" + address) else { return }
        keep(new, of: old, in: defaults)
    }

    /// Whether `new` is the address named for the server at `old`: as the
    /// sentence says it, its host alone, or, where it names no folder, with
    /// the one the server had before.
    static func isNamed(_ new: String, for old: String, in defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        guard let old = ServerAddressSwitch.serverKey(of: old), let typed = ServerAddressSwitch.serverKey(of: new), old != typed,
              let named = names(defaults)[old] else { return false }
        let host = named.prefix { $0 != "/" }
        return typed == named || typed == host || (named == host && typed == host + old.drop { $0 != "/" })
    }

    /// The person entered it: whoever left the folder out may still add it.
    static func taken(_ new: String, for old: String, in defaults: UserDefaults = AppStorageKeys.store) {
        guard let old = ServerAddressSwitch.serverKey(of: old), let typed = ServerAddressSwitch.serverKey(of: new),
              let named = names(defaults)[old], typed != named else { return }
        keep(named, of: typed, in: defaults)
    }
}
