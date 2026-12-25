// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What a music page shows instead of, or as, its content. One answer for
/// every surface that asks the device's music server, so no page says
/// "none" without a server having been asked: without a server the page
/// says so and offers a way out, a failed load on an empty page is an
/// error with retry, and a page that has content keeps it when a later
/// load fails (stale beats empty).
nonisolated enum MusicPageState: Equatable, Sendable {
    case missing
    case content
    case loading
    case failed(String)
    case empty

    /// `asked` is whether the page has started its first run: before that
    /// an empty page knows nothing yet and loads, it never says "none".
    static func of(serverMissing: Bool, asked: Bool, isEmpty: Bool, isLoading: Bool,
                   failure: String?) -> MusicPageState {
        if serverMissing { return .missing }
        if !isEmpty { return .content }
        if !asked || isLoading { return .loading }
        if let failure { return .failed(failure) }
        return .empty
    }

    /// What a page does when the sources change (an address or account
    /// added or removed here).
    enum SourcesChange: Equatable, Sendable {
        /// The server is gone: the way out replaces whatever stood there.
        case showMissing
        /// The page said "no server here" and one is there now: load.
        case reload
        /// Another account answers now: what the page holds is the former
        /// account's, it goes, and the page loads anew.
        case startOver
        /// Nothing to do; a full page is not asked again.
        case keep
    }

    /// The reachability is asked on every change, also on a full page; a
    /// load follows where the page had no server before, or where it never
    /// asked at all (`asked`, its runs have started): a page mounted without
    /// a server and then given one would otherwise load forever, since
    /// before its first run an empty page shows the loading state.
    /// `accountChanged`: a switch of the music account happened since the
    /// page loaded (`MusicAccountSwitch`).
    static func onSourcesChange(reachableNow: Bool, wasMissing: Bool, asked: Bool,
                                accountChanged: Bool = false) -> SourcesChange {
        if !reachableNow { return wasMissing ? .keep : .showMissing }
        if accountChanged { return .startOver }
        return wasMissing || !asked ? .reload : .keep
    }
}

/// Counts the switches of the music account in this process (another
/// server or another user, `forgetAccessOnSwitch` of Subsonic and Jellyfin),
/// so a page that loaded under the former account knows its lists are not
/// the new one's.
enum MusicAccountSwitch {
    static var generation = 0

    /// An account of a server of the person: a music server's address and
    /// user, or how often Audiobookshelf changed its account.
    struct Account {
        var address = ""
        var user = ""
        var turn = 0
    }

    /// Counts the sign-ins that replaced the account of Audiobookshelf. Not
    /// its stored user: that one can be unknown. Counted per store, so a
    /// witness with settings of its own counts alone.
    private static var audiobookshelfTurns: [ObjectIdentifier: Int] = [:]
    /// Counts that turned out to be one person's, each with a later one.
    private static var joinedTurns: [ObjectIdentifier: [Int: Int]] = [:]

    /// Called before the next access holds. Returns the count before.
    @discardableResult
    static func noteAudiobookshelfSwitch(in defaults: UserDefaults = AppStorageKeys.store) -> Int {
        let before = audiobookshelfTurns[ObjectIdentifier(defaults)] ?? 0
        audiobookshelfTurns[ObjectIdentifier(defaults)] = before + 1
        return before
    }

    /// The person of `turn` is the one signed in now: what they had open
    /// goes on. Not counted back, a title opened since carries the new count.
    static func joinAudiobookshelfTurn(_ turn: Int, in defaults: UserDefaults = AppStorageKeys.store) {
        let now = audiobookshelfTurns[ObjectIdentifier(defaults)] ?? 0
        guard turn < now else { return }
        joinedTurns[ObjectIdentifier(defaults), default: [:]][turn] = now
    }

    /// The latest count of the person of `turn`.
    private static func person(of turn: Int) -> Int {
        let joined = joinedTurns[ObjectIdentifier(AppStorageKeys.store)] ?? [:]
        var latest = turn
        while let next = joined[latest] { latest = next }
        return latest
    }

    /// The account that holds now for the server a title belongs to, a music
    /// server or Audiobookshelf; nil for a title of none. Each server for
    /// itself: a new account at one leaves what plays from another alone.
    static func stored(for itemId: String) -> Account? {
        if let server = MusicSourceRule.owner(itemId) { return stored(at: server) }
        guard ItemNamespace.isAudiobookshelf(itemId) else { return nil }
        return Account(turn: audiobookshelfTurns[ObjectIdentifier(AppStorageKeys.store)] ?? 0)
    }

    /// The account that holds now at a music server.
    static func stored(at server: MusicSourceRule.Server) -> Account {
        switch server {
        case .subsonic:
            Account(address: AppStorageKeys.subsonicServerURLValue, user: AppStorageKeys.subsonicUsernameValue)
        case .jellyfin:
            Account(address: AppStorageKeys.jellyfinServerURLValue, user: AppStorageKeys.jellyfinUsernameValue)
        }
    }

    /// Whether another account took the place of the one before.
    static func isLeft(_ before: Account?, now: Account?) -> Bool {
        guard let before, let now else { return false }
        if person(of: before.turn) != person(of: now.turn) { return true }
        return isOther((before.address, before.user), than: (now.address, now.user))
    }

    /// Another account, and not the same one at the address its server moved to.
    private static func isOther(_ before: (address: String, user: String), than now: (address: String, user: String)) -> Bool {
        ServerAddressSwitch.isAccountSwitch(fromAddress: before.address, fromUser: before.user, toAddress: now.address, toUser: now.user)
            && !AddressMoves(defaults: AppStorageKeys.store).isGoneOn(from: ServerAddressSwitch.accountName(address: before.address, user: before.user),
                                                                      to: ServerAddressSwitch.accountName(address: now.address, user: now.user))
    }

    /// What the failure of a stand's write is for its caller: the end of
    /// the sign-in (`SignInLeft`) when the account it was written for is no
    /// longer the stored one. As any other failure it would wait in the
    /// queue, under the next account's name, and go out with its access.
    static func failure(_ error: any Error, writing: (address: String, user: String),
                        stored: (address: String, user: String)) -> any Error {
        isOther(writing, than: stored) ? SignInLeft() : error
    }
}
