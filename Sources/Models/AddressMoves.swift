// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The addresses of a server under which one user went on at another one. It
/// is so where the person entered the address the app named for their server
/// (`NamedAddress`), at Subsonic too (`noteNamed`), and at Audiobookshelf and
/// Jellyfin also where both servers prove it. There one user went
/// on at another one: both servers named the same id for the one signed in,
/// and it is one made by chance (`ServerAddressSwitch.isRandomId`). What
/// waits under the address before goes on under the new one, also what is
/// laid down later by a write that was still on its way; no access goes
/// along. The new address may be another server, set up from a backup of the
/// first: what is older than the move goes over nothing younger there
/// (`arrived`).
///
/// Where somebody else signed in at the new address first, whoever left is
/// noted with their id (`leaves`), and the sign-in that names them at
/// another address ends the note as a move (`signedIn`).
///
/// At Jellyfin the user is named only once the client signed in at the new
/// address, after what the user before kept already waits. So everybody who
/// leaves is noted there, also for the next sign-in (`jellyfinSignedIn`).
nonisolated struct AddressMoves {
    private struct Move: Equatable {
        var service = AccountStamp.Service.audiobookshelf
        var from: String
        var to: String
        /// The id the servers named.
        var user: String
        /// The names typed at the two addresses, where a stamp holds the
        /// name (`AccountStamp.user`): at Jellyfin.
        var nameFrom = ""
        var nameTo = ""
        /// The moment (ms) of the move.
        var at: Double
        /// The person entered the address the app named.
        var isNamed = false
    }

    private let defaults: UserDefaults
    private let moves: [Move]

    init(defaults: UserDefaults) {
        self.defaults = defaults
        let raw = defaults.array(forKey: AppStorageKeys.absAddressMoves) as? [[String: Any]] ?? []
        moves = raw.compactMap { fields in
            guard let from = fields["from"] as? String, let to = fields["to"] as? String, let user = fields["user"] as? String else { return nil }
            // An entry without a service is of the time before Jellyfin had any.
            let service = (fields["service"] as? String).flatMap(AccountStamp.Service.init(rawValue:)) ?? .audiobookshelf
            return Move(service: service, from: from, to: to, user: user, nameFrom: fields["nameFrom"] as? String ?? "",
                        nameTo: fields["nameTo"] as? String ?? "", at: fields["at"] as? Double ?? 0,
                        isNamed: fields["named"] as? Bool ?? false)
        }
    }

    private static func isSame(_ one: String, _ other: String) -> Bool { !ServerAddressSwitch.isSwitch(from: one, to: other) }

    /// `user` goes on at `new`. What followed to `old` follows on, and
    /// nothing of theirs leaves `new` any more.
    func note(from old: String, to new: String, user: String, atMs: Double) {
        note([Move(from: ABSServerScope.identity(of: old), to: ABSServerScope.identity(of: new), user: user, at: atMs)])
    }

    private func note(_ new: [Move]) {
        var list = moves
        for move in new {
            func isTheirs(_ other: Move) -> Bool { other.service == move.service && other.user == move.user }
            list.removeAll { isTheirs($0) && (Self.isSame($0.from, move.to) || Self.isSame($0.from, move.from)) }
            for index in list.indices where isTheirs(list[index]) && Self.isSame(list[index].to, move.from) {
                (list[index].to, list[index].nameTo) = (move.to, move.nameTo)
            }
            list.append(move)
        }
        let raw: [[String: Any]] = list.map {
            ["service": $0.service.rawValue, "from": $0.from, "to": $0.to, "user": $0.user,
             "nameFrom": $0.nameFrom, "nameTo": $0.nameTo, "at": $0.at, "named": $0.isNamed]
        }
        defaults.set(raw, forKey: AppStorageKeys.absAddressMoves)
    }

    // MARK: The address the app named

    /// Whether the user of a music server goes on at the address named for it.
    static func isNamed(_ new: String, user: String, for old: String, of former: String) -> Bool {
        NamedAddress.isNamed(new, for: old)
            && !ServerAddressSwitch.isAccountSwitch(fromAddress: old, fromUser: former, toAddress: old, toUser: user)
    }

    /// `account` goes on at `new`, before that address is stored: noted alone
    /// it moves nothing. `id` is the one a Jellyfin server named, if any.
    func noteNamed(_ account: AccountStamp, to new: String, id: String = "", atMs: Double = Date().timeIntervalSince1970 * 1000) {
        guard let name = account.user else { return }
        let user = account.service == .jellyfin ? Self.jellyfinUser(id) ?? "" : name.lowercased()
        note([Move(service: account.service, from: account.server, to: ABSServerScope.identity(of: new), user: user,
                   nameFrom: name, nameTo: name, at: atMs, isNamed: true)])
        NamedAddress.taken(new, for: account.server, in: defaults)
    }

    /// The addresses named for the server of `service` stored now that were
    /// left for it.
    func namedBefore(_ service: AccountStamp.Service) -> [String] {
        guard let now = AccountStamp.now(service, in: defaults)?.server else { return [] }
        return moves.filter { $0.isNamed && $0.service == service && Self.isSame($0.to, now) }.map(\.from)
    }

    /// Whether two accounts at a music server, by their names
    /// (`ServerAddressSwitch.accountName`), are one before and after such a move.
    func isGoneOn(from old: String, to new: String) -> Bool {
        moves.contains {
            $0.isNamed && ServerAddressSwitch.accountName(address: $0.from, user: $0.nameFrom) == old
                && ServerAddressSwitch.accountName(address: $0.to, user: $0.nameTo) == new
        }
    }

    // MARK: Who left while somebody else signed in

    /// `user`, whom the Audiobookshelf at `server` named itself, leaves it.
    /// Without an id made by chance nobody can be found again.
    func leaves(_ server: String, user: String) {
        guard ServerAddressSwitch.isRandomId(user) else { return }
        let left = ["server": ABSServerScope.identity(of: server), "user": user]
        keep(users(AppStorageKeys.absLeftUsers).filter { $0["user"] != user || !Self.isSame($0["server"] ?? "", server) } + [left],
             AppStorageKeys.absLeftUsers)
    }

    /// The Audiobookshelf at `new` named the one who signs in as `user`:
    /// every other address they left is a move here now, `atMs` of it the
    /// moment. Says whether there was one.
    func signedIn(_ user: String, at new: String, atMs: (String) -> Double) -> Bool {
        let list = users(AppStorageKeys.absLeftUsers)
        let theirs = list.filter { $0["user"] == user }
        guard !theirs.isEmpty else { return false }
        let to = ABSServerScope.identity(of: new)
        let left = theirs.compactMap { $0["server"] }.filter { !Self.isSame($0, to) }
        // The moves first: an end of the app in between finds them again.
        if !left.isEmpty { note(left.map { Move(from: $0, to: to, user: user, at: atMs($0)) }) }
        keep(list.filter { $0["user"] != user }, AppStorageKeys.absLeftUsers)
        return !left.isEmpty
    }

    private func users(_ key: String) -> [[String: String]] { defaults.array(forKey: key) as? [[String: String]] ?? [] }

    private func keep(_ list: [[String: String]], _ key: String) {
        AppStorageKeys.set(list.isEmpty ? nil : list, for: key, in: defaults)
    }

    // MARK: Jellyfin

    /// The id of a Jellyfin user in one spelling, where it was made by
    /// chance; nil for every other. The server writes it without dashes.
    static func jellyfinUser(_ id: String) -> String? {
        let digits = id.replacingOccurrences(of: "-", with: "").lowercased()
        guard digits.utf8.count == 32 else { return nil }
        var parts: [Substring] = [], rest = digits[...]
        for length in [8, 4, 4, 4, 12] {
            parts.append(rest.prefix(length))
            rest = rest.dropFirst(length)
        }
        return ServerAddressSwitch.isRandomId(parts.joined(separator: "-")) ? digits : nil
    }

    /// The user the server knew as `id` leaves `account`. Without an id made
    /// by chance nobody can be found again, and nothing is noted.
    func leaves(_ account: AccountStamp, id: String) {
        guard account.service == .jellyfin, let name = account.user, let user = Self.jellyfinUser(id) else { return }
        var list = users(AppStorageKeys.jellyfinLeftUsers).filter { $0["user"] != user || !Self.isSame($0["server"] ?? "", account.server) }
        list.append(["server": account.server, "name": name, "user": user])
        keep(list, AppStorageKeys.jellyfinLeftUsers)
    }

    /// The Jellyfin server named the one signed in now
    /// (`AppStorageKeys.jellyfinUserId`). Whether they left another address
    /// before: then they go on here.
    func jellyfinSignedIn(atMs: Double = Date().timeIntervalSince1970 * 1000) -> Bool {
        let list = users(AppStorageKeys.jellyfinLeftUsers)
        guard !list.isEmpty, let user = defaults.string(forKey: AppStorageKeys.jellyfinUserId).flatMap(Self.jellyfinUser),
              let now = AccountStamp.now(.jellyfin, in: defaults), let name = now.user else { return false }
        let new = list.filter { $0["user"] == user }.compactMap { fields -> Move? in
            guard let from = fields["server"], let nameFrom = fields["name"], !Self.isSame(from, now.server) else { return nil }
            return Move(service: .jellyfin, from: from, to: now.server, user: user, nameFrom: nameFrom, nameTo: name, at: atMs)
        }
        // The moves first: an end of the app in between finds them again.
        if !new.isEmpty { note(new) }
        let others = list.filter { $0["user"] != user }
        if others != list { keep(others, AppStorageKeys.jellyfinLeftUsers) }
        return !new.isEmpty
    }

    // MARK: Who goes on

    /// The account signed in now, where `account` is the same user under an
    /// address they left; else nil.
    func next(_ account: AccountStamp) -> AccountStamp? {
        guard let user = account.user, moves.contains(where: { $0.service == account.service }),
              let now = AccountStamp.now(account.service, in: defaults), let present = now.user,
              moves.contains(where: {
                  $0.service == account.service && Self.isSame($0.from, account.server) && Self.isSame($0.to, now.server)
                      && isOf($0, user, present: present)
              }) else { return nil }
        return now
    }

    /// Whether `move` is the one of `user`, as a stamp names them, who is
    /// `present` now.
    private func isOf(_ move: Move, _ user: String, present: String) -> Bool {
        guard move.service != .audiobookshelf else { return move.user == user && present == user }
        func isSameName(_ one: String, _ other: String) -> Bool { one.caseInsensitiveCompare(other) == .orderedSame }
        // may be empty: the server did not name them yet at this sign-in, and the name decides
        let id = defaults.string(forKey: AppStorageKeys.jellyfinUserId) ?? ""
        return isSameName(move.nameFrom, user) && isSameName(move.nameTo, present)
            && (move.service == .subsonic || move.user.isEmpty || id.isEmpty || Self.jellyfinUser(id) == move.user)
    }

    /// The Audiobookshelf addresses the user signed in now left for the one
    /// of now.
    var left: [AccountStamp] {
        moves.filter { $0.service == .audiobookshelf }.map { AccountStamp(service: .audiobookshelf, server: $0.from, user: $0.user) }.filter { next($0) != nil }
    }

    /// The moment (ms) somebody last went on at the server of `service`
    /// signed in now. What waits from before it is weighed by time alone
    /// there.
    func arrived(at service: AccountStamp.Service) -> Double? {
        guard let server = AccountStamp.now(service, in: defaults)?.server else { return nil }
        return moves.filter { $0.service == service && Self.isSame($0.to, server) }.map(\.at).max()
    }
}
