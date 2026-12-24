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
    /// (`AppStorageKeys.absAccountChanges(at:)`), `moments` what stood when
    /// each mark was set (`ABSPlayedWriteRetry.Moment`).
    struct Account: Equatable {
        var until: Double
        var person: ServerAddressSwitch.Person
        var marks: [String: Bool] = [:]
        var moments: [String: [Double]] = [:]
        var change: Int?
        /// The bookmarks under `change` stand under their person's name; the
        /// count stays, other entries are told by it (`AccountStamp`).
        var taken = false
        /// The person is known to be another one than the next: the note only
        /// keeps what waits for them, and no longer asks who signed in.
        var answered = false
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
                            marks: fields["marks"] as? [String: Bool] ?? [:],
                            moments: fields["moments"] as? [String: [Double]] ?? [:], change: fields["change"] as? Int,
                            taken: fields["taken"] as? Bool ?? false, answered: fields["answered"] as? Bool ?? false)
                }
            }
        }
        nonmutating set {
            let raw: [String: [[String: Any]]] = newValue.filter { !$0.value.isEmpty }.mapValues { list in
                list.map { account in
                    var fields: [String: Any] = ["until": account.until, "user": account.person.id, "name": account.person.name,
                                                 "marks": account.marks, "moments": account.moments]
                    if let change = account.change { fields["change"] = change }
                    if account.taken { fields["taken"] = true }
                    if account.answered { fields["answered"] = true }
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

    /// What stood when each mark of that queue was set.
    private var queuedMoments: [String: [Double]] {
        get { defaults.dictionary(forKey: AppStorageKeys.absPendingPlayedMoments) as? [String: [Double]] ?? [:] }
        nonmutating set {
            CorruptStore.setAsideUnlessTable(of: [Double].self, defaultsKey: AppStorageKeys.absPendingPlayedMoments,
                                             defaults: defaults, label: "ABS moments of played marks")
            defaults.set(newValue, forKey: AppStorageKeys.absPendingPlayedMoments)
        }
    }

    /// Notes whose what waits at `server` until now is, before the next
    /// access holds. `takesMarks` takes the queued marks along: they name no
    /// server, and are of the one that is left. `latest` is the
    /// moment of the latest stand that waits there: a stand dated ahead of
    /// this device's clock is covered too. `answered` where the one who signs
    /// in is known to be another person.
    func note(_ person: ServerAddressSwitch.Person, server: String, change: Int?, takesMarks: Bool, latest: Double = 0,
              answered: Bool = false) {
        let marks = takesMarks ? queuedMarks : [:]
        let moments = ABSPlayedWriteRetry.moments(queuedMoments, of: marks)
        if !marks.isEmpty {
            queuedMarks = [:]
            queuedMoments = [:]
        }
        byServer[ABSServerScope.identity(of: server), default: []]
            .append(Account(until: max(Date().timeIntervalSince1970 * 1000, latest), person: person, marks: marks, moments: moments,
                            change: change, answered: answered))
        Logger.library.notice("SYNCQUEUE what waited before the sign-in waits until the user is known")
    }

    /// Takes the last note back: the sign-in it was written for did not hold.
    func takeBack(server: String) {
        guard let last = byServer[ABSServerScope.identity(of: server)]?.popLast() else { return }
        queue(last)
    }

    /// The marks of `account` back into their queue, each with its moment;
    /// one set since is the later word and keeps its own.
    private func queue(_ account: Account) {
        let queued = queuedMarks
        let back = account.marks.filter { queued[$0.key] == nil }
        guard !back.isEmpty else { return }
        let moments = ABSPlayedWriteRetry.moments(queuedMoments, of: queued)
            .merging(ABSPlayedWriteRetry.moments(account.moments, of: back)) { own, _ in own }
        queuedMarks = queued.merging(back) { own, _ in own }
        queuedMoments = moments
    }

    /// Who was signed in at `server` before and may be the one signed in
    /// now, the last one at the end.
    func persons(at server: String) -> [ServerAddressSwitch.Person] {
        (byServer[ABSServerScope.identity(of: server)] ?? []).filter { !$0.answered }.map(\.person)
    }

    /// Who left `server`, under either scheme, with the count `change`, or
    /// by the id where no count is known.
    func person(change: Int?, id: String?, at server: String) -> ServerAddressSwitch.Person? {
        let notes = byServer.filter { !ServerAddressSwitch.isSwitch(from: $0.key, to: server) }.values.joined()
        if let change { return notes.first { $0.change == change }?.person }
        guard let id else { return nil }
        return notes.first { $0.person.id == id }?.person
    }

    /// Whether `person` is the one signed in at `server` (its identity) now.
    /// Unknown while the question who signed in has no answer, or while
    /// another server is signed in.
    func verdict(_ person: ServerAddressSwitch.Person, at server: String) -> ServerAddressSwitch.Verdict {
        guard !defaults.bool(forKey: AppStorageKeys.absUserUnanswered),
              defaults.string(forKey: AppStorageKeys.absSignedInServer).map(ABSServerScope.identity(of:)) == server else { return .unknown }
        return verdictByName(person)
    }

    /// Whether the one signed in now uses the places of `stamp`, a person
    /// nobody ever named, although nobody can tell who that was: they have a
    /// name themselves, and nothing tells of another person here. Only the
    /// places kept on the device. What waits to be sent stays `unknown` and
    /// goes into nobody's account by itself.
    func usesPlaces(of stamp: AccountStamp) -> Bool {
        guard stamp.service == .audiobookshelf, stamp.user == nil, stamp.name == nil, stamp.change != nil,
              !defaults.bool(forKey: AppStorageKeys.absUserUnanswered),
              let now = AccountStamp.now(.audiobookshelf, in: defaults), now.user != nil,
              !ServerAddressSwitch.isSwitch(from: stamp.server, to: now.server) else { return false }
        return person(change: stamp.change, id: nil, at: now.server)?.isKnown != true && otherPersonUntil(at: now.server) == nil
    }

    private func verdictByName(_ person: ServerAddressSwitch.Person) -> ServerAddressSwitch.Verdict {
        let id = defaults.string(forKey: AppStorageKeys.absSignedInUser) ?? ""
        return ServerAddressSwitch.verdict(former: person, answer: id.isEmpty ? .carriesNone : .id(id),
                                           name: defaults.string(forKey: AppStorageKeys.absSignedInName) ?? "")
    }

    /// The moment (ms) up to which somebody was signed in at `server` who is
    /// not known to be the person of now; nil where no note names one. A note
    /// in a foreign form names nobody and covers everything.
    func otherPersonUntil(at server: String) -> Double? {
        byServer.filter { !ServerAddressSwitch.isSwitch(from: $0.key, to: server) }.values.joined()
            .filter { ($0.person.isKnown || $0.until == .infinity) && verdictByName($0.person) != .same }.map(\.until).max()
    }

    /// Whether a stand queued for `server` (its identity) at `ms` is of the
    /// person signed in now: always, unless a sign-in came after it. The one
    /// place that says whose something is that names no account.
    func verdict(ofStandAt ms: Double?, server: String) -> ServerAddressSwitch.Verdict {
        account(ofStandAt: ms, server: server).map { verdict($0.person, at: server) } ?? .same
    }

    /// The note of whoever was signed in at `server` (its identity) at `ms`.
    func account(ofStandAt ms: Double?, server: String) -> Account? {
        byServer[server]?.first { (ms ?? 0) <= $0.until }
    }

    /// The queued marks that came along to a new address (`AddressMoves`):
    /// it may be another server, so a younger place there wins over them.
    /// One made since is not among them.
    var movedMarks: Set<String> {
        get { Set(AppStorageKeys.stringArray(AppStorageKeys.absMovedMarks, defaults: defaults) ?? []) }
        nonmutating set {
            guard newValue != movedMarks else { return }
            AppStorageKeys.set(newValue.isEmpty ? nil : Array(newValue).sorted(), for: AppStorageKeys.absMovedMarks, in: defaults)
        }
    }

    /// Those no note took along, where the address before was gone from
    /// the sign-in already.
    func queuedMarksMove() { movedMarks.formUnion(queuedMarks.keys) }

    /// The marks whose person is known to be the one signed in now go back
    /// into their queue; those of another one wait here for them.
    func settleMarks() {
        var servers = byServer
        guard servers.values.joined().contains(where: { !$0.marks.isEmpty }) else { return }
        let moves = AddressMoves(defaults: defaults)
        for (server, list) in servers {
            for (index, account) in list.enumerated() where !account.marks.isEmpty {
                // The same user under a new address: theirs go on there.
                let wentOn = moves.next(AccountStamp(service: .audiobookshelf, server: server, user: account.person.id)) != nil
                switch wentOn ? .same : verdict(account.person, at: server) {
                case .same:
                    if wentOn { movedMarks.formUnion(Set(account.marks.keys).subtracting(queuedMarks.keys)) }
                    queue(account)
                    servers[server]?[index].marks = [:]
                    servers[server]?[index].moments = [:]
                case .another: servers[server]?[index].answered = true
                case .unknown: break
                }
            }
        }
        byServer = servers
    }

    /// The marks the server took for the account of `stamp`, or refused for
    /// good, wait with its person no more. One noted with another value, or
    /// set at another moment than `stood` (when the marks sent were set), is
    /// a later word and stays.
    func landed(_ marks: [String: Bool], stood: [String: Double], for stamp: AccountStamp) {
        guard !marks.isEmpty else { return }
        var servers = byServer
        for (server, list) in servers where !ServerAddressSwitch.isSwitch(from: server, to: stamp.server) {
            for index in list.indices where Self.isNote(list[index], of: stamp) {
                let (noted, moments) = (list[index].marks, list[index].moments)
                let waiting = noted.filter { marks[$0.key] != $0.value || moments[$0.key]?.first != stood[$0.key] }
                servers[server]?[index].marks = waiting
                servers[server]?[index].moments = ABSPlayedWriteRetry.moments(moments, of: waiting)
            }
        }
        if servers != byServer { byServer = servers }
    }

    /// Whether `account` is the note of the person of `stamp`: by the id, or
    /// by the count where one of the two has none.
    private static func isNote(_ account: Account, of stamp: AccountStamp) -> Bool {
        guard let user = stamp.user, !account.person.id.isEmpty else { return account.change != nil && account.change == stamp.change }
        return account.person.id == user
    }

    /// A mark whose request ended after the account of `stamp` left lies with
    /// its person, over an older one of theirs; nil once it landed. Where no
    /// note names them any more it gets one that covers no stand and stands
    /// before the others, so it is never the last who left. `moment` is what
    /// stood when the mark was set (`ABSPlayedWriteRetry.Moment`); a mark
    /// noted there that was set after it is the later word and stays.
    func keep(_ mark: Bool?, of itemId: String, for stamp: AccountStamp, moment: [Double]? = nil) {
        var servers = byServer
        let server = servers.keys.first { !ServerAddressSwitch.isSwitch(from: $0, to: stamp.server) } ?? stamp.server
        var list = servers[server] ?? []
        let own = list.indices.filter { Self.isNote(list[$0], of: stamp) }
        if let at = moment?.first, own.contains(where: { (list[$0].moments[itemId]?.first ?? 0) > at }) { return }
        for index in own {
            list[index].marks[itemId] = nil
            list[index].moments[itemId] = nil
        }
        if let mark, let last = own.last {
            list[last].marks[itemId] = mark
            list[last].moments[itemId] = moment
        } else if let mark {
            list.insert(Account(until: -1, person: .init(id: stamp.user ?? "", name: stamp.name ?? ""), marks: [itemId: mark],
                                moments: moment.map { [itemId: $0] } ?? [:],
                                answered: stamp.verdict(in: defaults) == .another), at: 0)
        }
        servers[server] = list
        if servers != byServer { byServer = servers }
    }

    /// The episode is marked or unmarked again at the server signed in now:
    /// a mark noted for it is older and must not come back over this one.
    func dropMarks(of itemId: String) {
        movedMarks.remove(itemId)
        guard let server = defaults.string(forKey: AppStorageKeys.absSignedInServer) else { return }
        let name = ABSServerScope.identity(of: server)
        guard var list = byServer[name], list.contains(where: { $0.marks[itemId] != nil }) else { return }
        // Those of another person wait for them.
        for index in list.indices where verdict(list[index].person, at: name) != .another {
            list[index].marks[itemId] = nil
            list[index].moments[itemId] = nil
        }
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
        return (byServer[name] ?? []).filter { !$0.taken && verdict($0.person, at: name) == wanted }.compactMap(\.change)
    }

    /// Drops the notes nothing needs any more; `moments` are those of the
    /// stands that wait, by server. The last note names the person before
    /// until the question is answered, so none goes before that; one whose
    /// person nobody knows stays, its bookmarks are counted by it, and so
    /// does every other beside it, which tells of another person; one of the
    /// person signed in now until its bookmarks are taken over
    /// (`changesTaken`).
    func prune(moments: [String: [Double]]) {
        guard !isEmpty, !defaults.bool(forKey: AppStorageKeys.absUserUnanswered) else { return }
        var servers = byServer
        for (server, list) in servers {
            let someoneUnknown = list.contains { verdict($0.person, at: server) == .unknown }
            servers[server] = list.filter { account in
                let whose = verdict(account.person, at: server)
                return !account.marks.isEmpty || someoneUnknown || (whose == .same && account.change != nil && !account.taken)
                    || (moments[server] ?? []).contains { $0 <= account.until }
            }
        }
        byServer = servers
    }

    /// The bookmarks of the person signed in now stand under their own name
    /// again (`BookmarkQueue.rejoin`): their notes wait for them no more.
    func changesTaken() {
        guard let server = defaults.string(forKey: AppStorageKeys.absSignedInServer) else { return }
        let name = ABSServerScope.identity(of: server)
        guard var list = byServer[name], list.contains(where: { $0.change != nil && !$0.taken }) else { return }
        for (index, account) in list.enumerated() where verdict(account.person, at: name) == .same { list[index].taken = true }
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
