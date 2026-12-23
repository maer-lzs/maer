// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The addresses of Audiobookshelf and of Jellyfin under which one user went
/// on at another one: both servers named the same id for the one signed in,
/// and it is one made by chance (`ServerAddressSwitch.isRandomId`). What
/// waits under the address before goes on under the new one, also what is
/// laid down later by a write that was still on its way; no access goes
/// along. The new address may be another server, set up from a backup of the
/// first: what is older than the move goes over nothing younger there
/// (`arrived`).
///
/// At Jellyfin the user is named only once the client signed in at the new
/// address, after what the user before kept already waits. So whoever
/// leaves is noted with their id (`leaves`), and the sign-in that names the
/// same one ends the note as a move (`jellyfinSignedIn`).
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
                        nameTo: fields["nameTo"] as? String ?? "", at: fields["at"] as? Double ?? 0)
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
             "nameFrom": $0.nameFrom, "nameTo": $0.nameTo, "at": $0.at]
        }
        defaults.set(raw, forKey: AppStorageKeys.absAddressMoves)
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
        var list = leftUsers.filter { $0["user"] != user || !Self.isSame($0["server"] ?? "", account.server) }
        list.append(["server": account.server, "name": name, "user": user])
        AppStorageKeys.set(list, for: AppStorageKeys.jellyfinLeftUsers, in: defaults)
    }

    private var leftUsers: [[String: String]] {
        defaults.array(forKey: AppStorageKeys.jellyfinLeftUsers) as? [[String: String]] ?? []
    }

    /// The Jellyfin server named the one signed in now
    /// (`AppStorageKeys.jellyfinUserId`). Whether they left another address
    /// before: then they go on here.
    func jellyfinSignedIn(atMs: Double = Date().timeIntervalSince1970 * 1000) -> Bool {
        let list = leftUsers
        guard !list.isEmpty, let user = defaults.string(forKey: AppStorageKeys.jellyfinUserId).flatMap(Self.jellyfinUser),
              let now = AccountStamp.now(.jellyfin, in: defaults), let name = now.user else { return false }
        let new = list.filter { $0["user"] == user }.compactMap { fields -> Move? in
            guard let from = fields["server"], let nameFrom = fields["name"], !Self.isSame(from, now.server) else { return nil }
            return Move(service: .jellyfin, from: from, to: now.server, user: user, nameFrom: nameFrom, nameTo: name, at: atMs)
        }
        // The moves first: an end of the app in between finds them again.
        if !new.isEmpty { note(new) }
        let others = list.filter { $0["user"] != user }
        if others != list { AppStorageKeys.set(others.isEmpty ? nil : others, for: AppStorageKeys.jellyfinLeftUsers, in: defaults) }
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
        guard move.service == .jellyfin else { return move.user == user && present == user }
        func isSameName(_ one: String, _ other: String) -> Bool { one.caseInsensitiveCompare(other) == .orderedSame }
        // may be empty: the server did not name them yet at this sign-in, and the name decides
        let id = defaults.string(forKey: AppStorageKeys.jellyfinUserId) ?? ""
        return isSameName(move.nameFrom, user) && isSameName(move.nameTo, present) && (id.isEmpty || Self.jellyfinUser(id) == move.user)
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
