// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The positions of an earlier sign-in at the server signed in now that
/// nobody can tell whose they are, as the page counted them: by title, their
/// moment in milliseconds. Only the account signed in then may send or remove
/// them, and only what was counted.
nonisolated struct UnplacedStands: Equatable, Sendable {
    let account: AccountStamp
    let moments: [String: Double]
}

nonisolated extension HeldStands {
    /// Whether what `account` names is of a sign-in here nobody can place. One
    /// whose person is known waits for that person and is no question.
    func isUnplaced(_ account: AccountStamp) -> Bool {
        guard account.service == .audiobookshelf, account.user == nil, account.name == nil,
              !defaults.bool(forKey: AppStorageKeys.absUserUnanswered),
              let now = AccountStamp.now(.audiobookshelf, in: defaults), Self.isSame(account.server, now.server),
              account.verdict(in: defaults) == .unknown else { return false }
        guard let change = account.change else { return true }
        return LeftAccounts(defaults: defaults).person(change: change, id: nil, at: now.server)?.isKnown != true
    }

    /// Of two positions of one title the later; the first at a tie.
    static func later(_ one: SyncQueue.PendingUpdate, _ other: SyncQueue.PendingUpdate) -> SyncQueue.PendingUpdate {
        (other.queuedAt ?? 0) > (one.queuedAt ?? 0) ? other : one
    }

    /// Those that lie here and never reached a server, by title the later.
    func unplacedPlaces() -> [String: SyncQueue.PendingUpdate] {
        var places: [String: SyncQueue.PendingUpdate] = [:]
        for entry in entries where isUnplaced(entry.account) {
            places.merge(entry.waiting, uniquingKeysWith: Self.later)
            // Where the one signed in uses them already, they wait no more.
            guard !LeftAccounts(defaults: defaults).usesPlaces(of: entry.account) else { continue }
            for (id, stored) in entry.stands.backups {
                if let place = Self.unsent(stored, flushed: entry.stands.flushed[id], account: entry.account) {
                    places.merge([id: place], uniquingKeysWith: Self.later)
                }
            }
        }
        return places.filter { ItemNamespace.isAudiobookshelf($0.key) }
    }

    /// A kept position as one to send; nil for one that was sent, and for a
    /// mark without a position (`ProgressMark.playedSentinel`).
    private static func unsent(_ stored: [Double], flushed: [Double]?, account: AccountStamp) -> SyncQueue.PendingUpdate? {
        guard stored.allSatisfy(\.isFinite), let position = stored.first, position < ProgressMark.playedSentinel,
              let atMs = ProgressMark.timestamp(stored), atMs > ProgressMark.timestamp(flushed) ?? 0 else { return nil }
        let duration = ProgressMark.markedDuration(stored) ?? 0
        return .init(currentTime: position, duration: duration,
                     isFinished: duration > 0 && ProgressMark.reachedEnd(position: position, duration: duration),
                     queuedAt: atMs, server: account.server, account: account)
    }

    /// The kept positions of `moments` begin their titles for the one signed
    /// in now; they lie here until `dropUnplaced`.
    func giveBackUnplaced(_ moments: [String: Double]) {
        var back = ListeningStore.Resting()
        for entry in entries where isUnplaced(entry.account) {
            back.add(entry.stands.filter { id in
                moments[id].map { (ProgressMark.timestamp(entry.stands.backups[id]) ?? .infinity) <= $0 } ?? false
            })
        }
        ListeningStore.giveBack(back, in: defaults)
    }

    /// What was counted leaves; one that came later stays.
    func dropUnplaced(_ moments: [String: Double]) {
        var list = entries
        for index in list.indices where isUnplaced(list[index].account) {
            for (id, moment) in moments {
                if let waits = list[index].waiting[id], (waits.queuedAt ?? 0) <= moment { list[index].waiting[id] = nil }
                if let kept = ProgressMark.timestamp(list[index].stands.backups[id]), kept <= moment {
                    list[index].stands.backups[id] = nil
                    list[index].stands.flushed[id] = nil
                }
            }
        }
        guard list != entries else { return }
        _ = save(list.filter { !$0.holdsNothing })
    }
}
