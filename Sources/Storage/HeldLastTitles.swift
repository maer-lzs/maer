// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The two titles the idle mini player names are of the user of their server
/// like the places are: the one that waits (`AppStorageKeys.lastPlayedItemId`,
/// the standby pointer) and the one heard last (`heardLastItemId`). They lie
/// with the places for a user who left (`HeldStands`) and return with them.
/// Whoever calls `take` or `settle` calls the one here right before: both
/// need to know which title an earlier user left playing.
///
/// Nothing of it is noted for the other devices: nobody chose anything. The
/// moment of the pointer stays, so the same statement in the document does
/// not bring the title back.
nonisolated extension HeldStands {
    /// A title and the account signed in at its server when it was read; no
    /// account for a title of no server, which is the device's.
    struct UsersTitle {
        let id: String
        let user: AccountStamp?
        init(_ id: String) {
            self.id = id
            user = AccountStamp.now(of: id)
        }
        /// Its user is not known to be the one signed in there now.
        var isHeld: Bool { user.map { !$0.isCurrent() } ?? false }
    }

    private func stored(_ key: String) -> String? { defaults.string(forKey: key) }

    /// Both titles leave with `account` where they are its own
    /// (`titles(of:among:)`). `playing` is the title that plays on: it keeps
    /// its pointer, or the player would end.
    func takeLastTitles(from account: AccountStamp, playing: String?, owns: ((String) -> Bool)? = nil) {
        let owns = titles(of: account, among: owns)
        func theirs(_ key: String) -> String? { stored(key).flatMap { owns($0) ? $0 : nil } }
        // may be nil: nothing waits, or it is not this account's
        let waiting = theirs(AppStorageKeys.lastPlayedItemId).flatMap { $0 == playing ? nil : $0 }
        let heard = theirs(AppStorageKeys.heardLastItemId)
        guard waiting != nil || heard != nil, keepLastTitles(waiting: waiting, heardLast: heard, for: account) else { return }
        if waiting != nil { AppStorageKeys.set(nil, for: AppStorageKeys.lastPlayedItemId, in: defaults) }
        if heard != nil { AppStorageKeys.set(nil, for: AppStorageKeys.heardLastItemId, in: defaults) }
    }

    /// The titles given are what `account` left, and somebody else may be
    /// signed in now. One an earlier account left playing is still that
    /// one's.
    @discardableResult
    func keepLastTitles(waiting: String?, heardLast: String?, for account: AccountStamp) -> Bool {
        var list = entries
        func place(of id: String) -> Int {
            list.firstIndex {
                $0.playing == id && $0.account.service == account.service && Self.isSame($0.account.server, account.server)
            } ?? Self.place(of: account, in: &list)
        }
        if let waiting {
            let index = place(of: waiting)
            list[index].waitingTitle = waiting
        }
        if let heardLast {
            let index = place(of: heardLast)
            list[index].heardLast = heardLast
        }
        guard save(list) else { return false }
        Logger.library.notice("STAND the last titles are held for the account before")
        return true
    }

    /// The titles of the account signed in now stand again, each unless
    /// another came since. One that played on for another person goes to that
    /// one first. The same user under a new address is signed in too
    /// (`AddressMoves`): the entry itself moves with the places.
    func settleLastTitles() {
        let before = entries
        guard !before.isEmpty else { return }
        var list = before
        settle(AppStorageKeys.lastPlayedItemId, \.waitingTitle, in: &list)
        settle(AppStorageKeys.heardLastItemId, \.heardLast, in: &list)
        guard list != before else { return }
        // may be ignored: what stands again and lies here too is let go at the next change
        _ = save(list.filter { !$0.holdsNothing })
    }

    private func settle(_ key: String, _ held: WritableKeyPath<Entry, String?>, in list: inout [Entry]) {
        let before = stored(key)
        var live = before
        if let id = live, let index = list.firstIndex(where: { $0.playing == id && $0.account.verdict(in: defaults) == .another }) {
            list[index][keyPath: held] = id
            live = nil
        }
        let moves = AddressMoves(defaults: defaults)
        for index in list.indices where list[index][keyPath: held] != nil
            && (list[index].account.isCurrent(in: defaults) || moves.next(list[index].account) != nil
                || LeftAccounts(defaults: defaults).usesPlaces(of: list[index].account)) {
            live = live ?? list[index][keyPath: held]
            list[index][keyPath: held] = nil
        }
        if live != before { AppStorageKeys.set(live, for: key, in: defaults) }
    }
}
