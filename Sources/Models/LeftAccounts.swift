// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// Whose what still waits for an Audiobookshelf server is, where a sign-in
/// may have brought another person there: on the device, so it outlives the
/// app. A stand is told apart by its moment, a played mark by lying here
/// instead of in its queue. Both go out once the person signed in is known
/// to be the same, and go once it is known to be another; until then they
/// wait and are counted.
nonisolated struct LeftAccounts {
    /// What waited when a sign-in took the place of `person`: the stands
    /// queued up to `until` (ms) and the marks. `change` is the count the
    /// bookmarks of a person without a noted id carry
    /// (`AppStorageKeys.absAccountChanges(at:)`).
    struct Account: Equatable {
        var until: Double
        var person: ServerAddressSwitch.Person
        var marks: [String: Bool] = [:]
        var change: Int?
    }

    let defaults: UserDefaults

    /// By server, the earliest first. What stands there in a foreign form
    /// covers every stand of its server and names nobody, so nothing goes
    /// out by mistake.
    private(set) var byServer: [String: [Account]] {
        get {
            (defaults.dictionary(forKey: AppStorageKeys.syncQueueLeftAccounts) ?? [:]).mapValues { value -> [Account] in
                guard let list = value as? [[String: Any]] else { return [Account(until: .infinity, person: .init())] }
                return list.map { fields in
                    Account(until: fields["until"] as? Double ?? .infinity,
                            person: .init(id: fields["user"] as? String ?? "", name: fields["name"] as? String ?? ""),
                            marks: fields["marks"] as? [String: Bool] ?? [:], change: fields["change"] as? Int)
                }
            }
        }
        nonmutating set {
            let raw: [String: [[String: Any]]] = newValue.filter { !$0.value.isEmpty }.mapValues { list in
                list.map { account in
                    var fields: [String: Any] = ["until": account.until, "user": account.person.id, "name": account.person.name,
                                                 "marks": account.marks]
                    if let change = account.change { fields["change"] = change }
                    return fields
                }
            }
            CorruptStore.setAsideUnlessTable(of: Any.self, defaultsKey: AppStorageKeys.syncQueueLeftAccounts,
                                             defaults: defaults, label: "SYNCQUEUE left accounts")
            defaults.set(raw.isEmpty ? nil : raw, forKey: AppStorageKeys.syncQueueLeftAccounts)
        }
    }

    var isEmpty: Bool { byServer.isEmpty }

    /// The marks in the queue of the app, which the next pass sends.
    private var queuedMarks: [String: Bool] {
        get { defaults.dictionary(forKey: AppStorageKeys.absPendingPlayedWrites) as? [String: Bool] ?? [:] }
        nonmutating set {
            CorruptStore.setAsideUnlessTable(of: Bool.self, defaultsKey: AppStorageKeys.absPendingPlayedWrites,
                                             defaults: defaults, label: "ABS pending played writes")
            defaults.set(newValue, forKey: AppStorageKeys.absPendingPlayedWrites)
        }
    }

    /// Notes whose what waits at `server` until now is, before the next
    /// access holds. `takesMarks` takes the queued marks along: they name no
    /// server, so only where the server stays the same.
    func note(_ person: ServerAddressSwitch.Person, server: String, change: Int?, takesMarks: Bool, answered: Bool = false) {
        let marks = takesMarks ? queuedMarks : [:]
        if !marks.isEmpty { queuedMarks = [:] }
        byServer[ABSServerScope.identity(of: server), default: []]
            .append(Account(until: Date().timeIntervalSince1970 * 1000, person: person, marks: marks, change: change))
        Logger.library.notice("SYNCQUEUE what waited before the sign-in waits until the user is known")
    }

    /// Takes the last note back: the sign-in it was written for did not hold.
    func takeBack(server: String) {
        guard let last = byServer[ABSServerScope.identity(of: server)]?.popLast() else { return }
        queue(last.marks)
    }

    /// Marks back into their queue; one set since is the later word.
    private func queue(_ marks: [String: Bool]) {
        guard !marks.isEmpty else { return }
        queuedMarks = marks.merging(queuedMarks) { _, since in since }
    }

    /// Who was signed in at `server` before, the last one at the end.
    func persons(at server: String) -> [ServerAddressSwitch.Person] {
        (byServer[ABSServerScope.identity(of: server)] ?? []).map(\.person)
    }

    /// Whether `person` is the one signed in at `server` (its identity) now.
    /// Unknown while the question who signed in has no answer, or while
    /// another server is signed in.
    private func verdict(_ person: ServerAddressSwitch.Person, at server: String) -> ServerAddressSwitch.Verdict {
        guard !defaults.bool(forKey: AppStorageKeys.absUserUnanswered),
              defaults.string(forKey: AppStorageKeys.absSignedInServer).map(ABSServerScope.identity(of:)) == server else { return .unknown }
        let id = defaults.string(forKey: AppStorageKeys.absSignedInUser) ?? ""
        return ServerAddressSwitch.verdict(former: person, answer: id.isEmpty ? .carriesNone : .id(id),
                                           name: defaults.string(forKey: AppStorageKeys.absSignedInName) ?? "")
    }

    /// Whether a stand queued for `server` (its identity) at `ms` is of the
    /// person signed in now: always, unless a sign-in came after it.
    func verdict(ofStandAt ms: Double?, server: String) -> ServerAddressSwitch.Verdict {
        guard let account = byServer[server]?.first(where: { (ms ?? 0) <= $0.until }) else { return .same }
        return verdict(account.person, at: server)
    }

    /// The marks whose person is known now go back into their queue, or go
    /// for good with another one.
    func settleMarks() {
        var servers = byServer
        guard servers.values.joined().contains(where: { !$0.marks.isEmpty }) else { return }
        for (server, list) in servers {
            for (index, account) in list.enumerated() where !account.marks.isEmpty {
                let whose = verdict(account.person, at: server)
                if whose == .unknown { continue }
                if whose == .same { queue(account.marks) }
                servers[server]?[index].marks = [:]
            }
        }
        byServer = servers
    }

    /// The episode is marked or unmarked again at the server signed in now:
    /// a mark noted for it is older and must not come back over this one.
    func dropMarks(of itemId: String) {
        guard let server = defaults.string(forKey: AppStorageKeys.absSignedInServer) else { return }
        let name = ABSServerScope.identity(of: server)
        guard var list = byServer[name], list.contains(where: { $0.marks[itemId] != nil }) else { return }
        for index in list.indices { list[index].marks[itemId] = nil }
        byServer[name] = list
    }

    /// The played marks that wait for the server signed in now, in their
    /// queue and here.
    func waitingMarks() -> Int {
        guard let server = defaults.string(forKey: AppStorageKeys.absSignedInServer) else { return 0 }
        let name = ABSServerScope.identity(of: server)
        return (byServer[name] ?? []).filter { verdict($0.person, at: name) != .another }
            .reduce(queuedMarks.count) { $0 + $1.marks.count }
    }

    /// The counts under which the person signed in now, or one nobody can
    /// tell from them (`unknown`), left bookmarks at the server signed in now.
    func changes(_ wanted: ServerAddressSwitch.Verdict) -> [Int] {
        guard let server = defaults.string(forKey: AppStorageKeys.absSignedInServer) else { return [] }
        let name = ABSServerScope.identity(of: server)
        return (byServer[name] ?? []).filter { verdict($0.person, at: name) == wanted }.compactMap(\.change)
    }

    /// Drops the notes nothing needs any more; `moments` are those of the
    /// stands that wait, by server. The last note names the person before
    /// until the question is answered, so none goes before that; one whose
    /// person nobody knows stays, its bookmarks are counted by it, and one
    /// of the person signed in now until its bookmarks are taken over
    /// (`changesTaken`).
    func prune(moments: [String: [Double]]) {
        guard !isEmpty, !defaults.bool(forKey: AppStorageKeys.absUserUnanswered) else { return }
        var servers = byServer
        for (server, list) in servers {
            servers[server] = list.filter { account in
                let whose = verdict(account.person, at: server)
                return !account.marks.isEmpty || whose == .unknown || (whose == .same && account.change != nil)
                    || (moments[server] ?? []).contains { $0 <= account.until }
            }
        }
        byServer = servers
    }

    /// The bookmarks of the person signed in now stand under their own name
    /// again (`BookmarkQueue.rejoin`): their notes hold no count any more.
    func changesTaken() {
        guard let server = defaults.string(forKey: AppStorageKeys.absSignedInServer) else { return }
        let name = ABSServerScope.identity(of: server)
        guard var list = byServer[name], list.contains(where: { $0.change != nil }) else { return }
        for (index, account) in list.enumerated() where verdict(account.person, at: name) == .same { list[index].change = nil }
        byServer[name] = list
    }

    /// The server signed in now under its other scheme is the same one: its
    /// notes go under the name it has now.
    func follow(_ server: String) {
        let name = ABSServerScope.identity(of: server)
        var servers = byServer
        for (other, list) in servers where other != name && !ServerAddressSwitch.isSwitch(from: other, to: name) {
            servers[other] = nil
            servers[name] = (list + (servers[name] ?? [])).sorted { $0.until < $1.until }
        }
        if servers != byServer { byServer = servers }
    }
}
