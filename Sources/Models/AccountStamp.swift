// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Whose something is that waits on this device or runs through a wait: the
/// account signed in at one server when it was made. It is written once and
/// lies beside the entry as a property; an entry's own identity is another
/// field. Right before anything is written, sent or kept for good,
/// `verdict` is asked: only `.same` goes on. `.unknown` waits, and is never
/// read as the same person; `.another` is not for the one signed in now.
nonisolated struct AccountStamp: Codable, Hashable, Sendable {
    enum Service: String, Codable, Sendable, CaseIterable {
        case audiobookshelf, jellyfin, subsonic, gpodder
    }

    let service: Service
    /// The server in its one name (`ABSServerScope.identity`), without a
    /// sign-in in it.
    let server: String
    /// The id Audiobookshelf names, or the name typed at the others; nil
    /// while nobody knows it.
    let user: String?
    /// How often the account at this Audiobookshelf server may have changed
    /// (`AppStorageKeys.absAccountChanges`): it tells one sign-in from the
    /// next where no user is named. Nil at the others.
    let change: Int?
    /// The name typed at Audiobookshelf with a password: it tells two people
    /// apart where the server names no id. Nil at the others.
    let name: String?

    init(service: Service, server: String, user: String?, change: Int? = nil, name: String? = nil) {
        self.service = service
        self.server = ABSServerScope.identity(of: server)
        self.user = user.flatMap { $0.isEmpty ? nil : $0 }
        self.change = change
        self.name = name.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The account signed in at `service` now; nil while no server is.
    static func now(_ service: Service, in defaults: UserDefaults = AppStorageKeys.store) -> AccountStamp? {
        let (address, name) = switch service {
        case .audiobookshelf: (AppStorageKeys.absSignedInServer, AppStorageKeys.absSignedInUser)
        case .jellyfin: (AppStorageKeys.jellyfinServerURL, AppStorageKeys.jellyfinUsername)
        case .subsonic: (AppStorageKeys.subsonicServerURL, AppStorageKeys.subsonicUsername)
        case .gpodder: (AppStorageKeys.gpodderServerURL, AppStorageKeys.gpodderUsername)
        }
        guard let server = defaults.string(forKey: address), !server.isEmpty else { return nil }
        guard service == .audiobookshelf else { return AccountStamp(service: service, server: server, user: defaults.string(forKey: name)) }
        return AccountStamp(service: service, server: server, user: defaults.string(forKey: name),
                            change: AppStorageKeys.absAccountChanges(at: server, in: defaults),
                            name: defaults.string(forKey: AppStorageKeys.absSignedInName))
    }

    /// The account at the server a title belongs to; nil for a title of no
    /// server (a feed, a file, a free catalog), which is the device's.
    static func now(of itemId: String, in defaults: UserDefaults = AppStorageKeys.store) -> AccountStamp? {
        service(of: itemId).flatMap { now($0, in: defaults) }
    }

    static func service(of itemId: String) -> Service? {
        switch MusicSourceRule.owner(itemId) {
        case .subsonic: .subsonic
        case .jellyfin: .jellyfin
        case nil: ItemNamespace.isAudiobookshelf(itemId) ? .audiobookshelf : nil
        }
    }

    /// The one question, asked right before the write: is this account the
    /// one signed in now? Unknown while its server is not the one signed in,
    /// and while nobody can tell the two people apart. An address under
    /// another spelling or scheme is the same server.
    func verdict(in defaults: UserDefaults = AppStorageKeys.store) -> ServerAddressSwitch.Verdict {
        guard let now = Self.now(service, in: defaults),
              !ServerAddressSwitch.isSwitch(from: server, to: now.server) else { return .unknown }
        if let user, let present = now.user {
            return ServerAddressSwitch.isAccountSwitch(fromAddress: server, fromUser: user, toAddress: server, toUser: present) ? .another : .same
        }
        guard service == .audiobookshelf else { return user == now.user ? .same : .unknown }
        // Nobody's stamp: an old entry nothing could prove (`HeldStands.judgeOld`).
        guard user != nil || change != nil || name != nil else { return .unknown }
        // The same sign-in, also when its user got a name since.
        if let change, change == now.change { return .same }
        // Another sign-in since: whoever left then is noted with the count,
        // with what their access told of them.
        let (left, own) = (LeftAccounts(defaults: defaults), ServerAddressSwitch.Person(id: user ?? "", name: name ?? ""))
        // may be nil: no note is kept of a person known to be another one
        let noted = left.person(change: change, id: user, at: server)
        return left.verdict(noted.flatMap { $0.isKnown ? $0 : nil } ?? own, at: now.server)
    }

    /// Whether it may be written now.
    func isCurrent(in defaults: UserDefaults = AppStorageKeys.store) -> Bool { verdict(in: defaults) == .same }
}
