// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// What a person who left their Audiobookshelf heard there: the rows of the
/// listening history and of the listen log. A row names no person, and the
/// two follow the account of the sync, which several people of one server
/// can share. So at every sign-in that may be somebody else's these rows
/// leave the pages and lie here with the stamp of their account, as the
/// places do (`HeldStands`). They come back, each with its own moment, once
/// that person is signed in there again and the stock is the one of the sync
/// account they were heard under. Songs, stations, free books, own files and
/// the shows of feeds are the device's and never leave.
///
/// The document is written before the rows go, and it keeps them until they
/// landed again: an end of the app in between leaves them in both places,
/// and the next settling ends it.
@MainActor
final class HeldHistory {
    /// What one account left in the stock of one account of the sync.
    nonisolated struct Entry: Codable, Equatable, Sendable {
        var account: AccountStamp
        /// The account of the sync whose stock held the rows; nil while the
        /// stock is nobody's.
        var scope: String?
        var books: [String: ListenHistory.Entry] = [:]
        var episodes: [String: PodcastListenLog.Entry] = [:]
        /// The moments (ms) this account left while the rows did not read:
        /// what they hold up to then is still to be taken.
        var booksOwedUntil: Double?
        var episodesOwedUntil: Double?
        /// This account was signed in when this stock was last settled: rows
        /// of it that come back with the account of the sync are theirs,
        /// whoever is signed in by then.
        var hasBooks: Bool?
        var hasEpisodes: Bool?
        /// The title that played on through the sign-in: heard to its end
        /// after it, it is this account's too.
        var playing: String?

        var holdsNothing: Bool { playing == nil && books.isEmpty && episodes.isEmpty && booksOwedUntil == nil && episodesOwedUntil == nil && hasBooks == nil && hasEpisodes == nil }

        mutating func join(_ other: Entry) {
            books.merge(other.books) { ListenHistory.merged(read: $0, run: $1) }
            episodes.merge(other.episodes) { PodcastListenLog.merged(read: $0, run: $1) }
            booksOwedUntil = [booksOwedUntil, other.booksOwedUntil].compactMap { $0 }.max()
            episodesOwedUntil = [episodesOwedUntil, other.episodesOwedUntil].compactMap { $0 }.max()
            hasBooks = hasBooks ?? other.hasBooks
            hasEpisodes = hasEpisodes ?? other.hasEpisodes
            playing = playing ?? other.playing
        }
    }

    /// Where one of the two logs lies in an entry.
    private struct Part<Log: HeldLog> {
        let log: Log
        let rows: WritableKeyPath<Entry, [String: Log.Entry]>
        let owed: WritableKeyPath<Entry, Double?>
        let has: WritableKeyPath<Entry, Bool?>
    }

    nonisolated static let documentName = "held-history"
    /// Both logs are made at their first use: a start with nothing held
    /// reads no rows for it.
    private lazy var books = Part(log: heard(history()), rows: \.books, owed: \.booksOwedUntil, has: \.hasBooks)
    private lazy var episodes = Part(log: heard(log()), rows: \.episodes, owed: \.episodesOwedUntil, has: \.hasEpisodes)
    private let history: () -> ListenHistory
    private let log: () -> PodcastListenLog
    /// The log of the notices, which holds its own lines about their titles.
    private let notices: () -> PlaybackNotices?
    private let ablage: Ablage
    /// Rows left the pages or came back; the pages read again.
    private let moved: () -> Void
    /// Who left while the document did not read or could not be written, and
    /// when; laid down at the next settling.
    private var waiting: [(account: AccountStamp, until: Double, playing: String?)] = []
    private var isSettling = false

    init(history: @autoclosure @escaping () -> ListenHistory, log: @autoclosure @escaping () -> PodcastListenLog,
         notices: @autoclosure @escaping () -> PlaybackNotices? = nil, ablage: Ablage = .documents, moved: @escaping () -> Void = {}) {
        self.notices = notices
        self.history = history
        self.log = log
        self.ablage = ablage
        self.moved = moved
    }

    /// The log, which says from now on when its stock is another account's
    /// and when rows that did not read do.
    private func heard<Log: HeldLog>(_ log: Log) -> Log {
        log.shelfOwner.stockChanged = { [weak self] in self?.settle() }
        return log
    }

    // MARK: - The document

    /// Nil while it stands and does not read: nothing is written over it. One
    /// that is no list goes aside (`CorruptStore`).
    private func document() -> [Entry]? {
        guard !ablage.liesUnreadInPlace(Self.documentName) else {
            Logger.library.error("HELDHISTORY the document stands unread, the rows stay until it reads")
            return nil
        }
        return ablage.loadNow([Entry].self, name: Self.documentName).value ?? []
    }

    private func save(_ entries: [Entry]) -> Bool {
        do {
            try ablage.saveNow(entries.filter { !$0.holdsNothing }, name: Self.documentName)
            return true
        } catch {
            // The seam said why.
            Logger.library.error("HELDHISTORY not written, the rows stay where they are")
            return false
        }
    }

    // MARK: - Somebody else signs in

    /// The rows of `account` leave the pages and wait here for it. `playing`
    /// is the title that plays on.
    func layDown(for account: AccountStamp, playing: String? = nil) {
        notices()?.layDown(for: account)
        layDown(account, playing: playing, until: Date().timeIntervalSince1970 * 1000, all: true)
    }

    /// `all`: every row is theirs, for nobody signed in since; else only
    /// those up to `until`.
    private func layDown(_ account: AccountStamp, playing: String?, until: Double, all: Bool) {
        guard let before = document() else {
            waiting.append((account, until, playing))
            return
        }
        var list = before
        let leavingBooks = lay(books, of: account, until: until, all: all, in: &list)
        let leavingEpisodes = lay(episodes, of: account, until: until, all: all, in: &list)
        if let playing, ItemNamespace.isAudiobookshelf(playing) {
            let index = Self.place(of: account, scope: ItemNamespace.isABSPodcast(playing) ? holder(episodes.log) : holder(books.log), in: &list)
            list[index].playing = playing
        }
        list.removeAll(where: \.holdsNothing)
        guard list == before || save(list) else {
            waiting.append((account, until, playing))
            return
        }
        books.log.leave(leavingBooks)
        episodes.log.leave(leavingEpisodes)
        if !leavingBooks.isEmpty || !leavingEpisodes.isEmpty { moved() }
        Logger.library.notice("HELDHISTORY held for the account before books=\(leavingBooks.count) episodes=\(leavingEpisodes.count)")
    }

    private func lay<Log>(_ part: Part<Log>, of account: AccountStamp, until: Double, all: Bool, in list: inout [Entry]) -> [String: Log.Entry] {
        let index = Self.place(of: account, scope: holder(part.log), in: &list)
        // Rows that do not read, and notes that wait for a held hand-over,
        // are still to come.
        let rows = part.log.rowsNow()
        if rows == nil || part.log.shelfOwner.hold.target != nil {
            list[index][keyPath: part.owed] = max(list[index][keyPath: part.owed] ?? 0, until)
        }
        if all { list[index][keyPath: part.has] = nil }
        let theirs = (rows ?? [:]).filter { Log.isOfAudiobookshelf($0.key) && (all || Log.moment(of: $0.value) <= until) }
        list[index][keyPath: part.rows].merge(theirs) { Log.merged(read: $0, run: $1) }
        return theirs
    }

    /// The stock that stands in the log now can have come back with its
    /// account of the sync while somebody else is signed in: its rows are of
    /// the person noted for it, who takes them along. Then it is noted for
    /// the one signed in now. Signed out the note stays as it is.
    private func settleTheStock<Log>(_ part: Part<Log>, in list: inout [Entry]) -> [String: Log.Entry] {
        guard let now = AccountStamp.now(.audiobookshelf) else { return [:] }
        let scope = holder(part.log)
        var left: [String: Log.Entry] = [:]
        if let noted = list.first(where: { $0.scope == scope && $0[keyPath: part.has] == true })?.account, !Self.isBack(noted) {
            left = lay(part, of: noted, until: Date().timeIntervalSince1970 * 1000, all: true, in: &list)
        }
        for index in list.indices where list[index].scope == scope { list[index][keyPath: part.has] = nil }
        list[Self.place(of: now, scope: scope, in: &list)][keyPath: part.has] = true
        return left
    }

    /// The account of the sync whose stock stands in the log now.
    private func holder<Log: HeldLog>(_ log: Log) -> String? {
        do {
            return try log.shelfOwner.follower?.stockHolder()
        } catch {
            Logger.library.error("HELDHISTORY whose stock it is does not read: \(FailureReason.of(error), privacy: .public)")
            return nil
        }
    }

    /// The entry of `account` under `scope`, laid down where it has none.
    private static func place(of account: AccountStamp, scope: String?, in list: inout [Entry]) -> Int {
        if let index = list.firstIndex(where: { $0.scope == scope && isSame($0.account, account) }) { return index }
        list.append(Entry(account: account, scope: scope))
        return list.count - 1
    }

    private static func isSame(_ one: AccountStamp, _ other: AccountStamp) -> Bool {
        one == other || (one.user != nil && one.service == other.service && one.user == other.user && HeldStands.isSame(one.server, other.server))
    }

    // MARK: - Who is signed in now finds theirs

    /// The rows of the account signed in now go back onto the pages, those of
    /// everybody else leave them. Asked wherever the places are
    /// (`HeldStands.settle`), and when the stock of the sync changed hands.
    func settle() {
        guard !isSettling else { return }
        notices()?.settle()
        isSettling = true
        defer { isSettling = false }
        let late = waiting
        waiting = []
        for one in late { layDown(one.account, playing: one.playing, until: one.until, all: false) }
        guard let before = document(), !before.isEmpty || AccountStamp.now(.audiobookshelf) != nil else { return }
        var list = settledStamps(before)
        let restedBooks = settleTheStock(books, in: &list), restedEpisodes = settleTheStock(episodes, in: &list)
        let owedBooks = takeOwed(books, in: &list), owedEpisodes = takeOwed(episodes, in: &list)
        let playedBooks = takePlayed(books, in: &list), playedEpisodes = takePlayed(episodes, in: &list)
        // The question who plays on ends with the answer who is signed in.
        for index in list.indices where list[index].account.verdict() != .unknown { list[index].playing = nil }
        list.removeAll(where: \.holdsNothing)
        guard list == before || save(list) else { return }
        books.log.leave(restedBooks.merging(owedBooks) { $1 }.merging(playedBooks) { $1 })
        episodes.log.leave(restedEpisodes.merging(owedEpisodes) { $1 }.merging(playedEpisodes) { $1 })
        var returned = !restedBooks.isEmpty || !restedEpisodes.isEmpty
        for entry in list {
            let isBack = Self.isBack(entry.account)
            returned = settle(books, of: entry, isBack: isBack) || returned
            returned = settle(episodes, of: entry, isBack: isBack) || returned
        }
        guard returned else { return }
        moved()
        Task { await forgetReturned() }
    }

    /// Whether `account` is the one signed in now, also under an address it
    /// moved to since.
    static func isBack(_ account: AccountStamp) -> Bool {
        let store = AppStorageKeys.store
        let now = AddressMoves(defaults: store).next(account) ?? account
        return now.verdict() == .same || LeftAccounts(defaults: store).usesPlaces(of: now)
    }

    /// Entries of the same user under an address they left go on under the
    /// one of now (`AddressMoves`), and those of a stock that was nobody's
    /// take the name of the account that has it now.
    private func settledStamps(_ entries: [Entry]) -> [Entry] {
        let moves = AddressMoves(defaults: AppStorageKeys.store)
        let holder = holder(books.log) ?? holder(episodes.log)
        var list: [Entry] = []
        for var entry in entries {
            if let now = moves.next(entry.account) { entry.account = now }
            entry.scope = entry.scope ?? holder
            list[Self.place(of: entry.account, scope: entry.scope, in: &list)].join(entry)
        }
        return list
    }

    /// What is owed, once the rows read. Who left first has the older rows.
    private func takeOwed<Log>(_ part: Part<Log>, in list: inout [Entry]) -> [String: Log.Entry] {
        let owed = list.indices.filter { list[$0][keyPath: part.owed] != nil }
        guard !owed.isEmpty, part.log.shelfOwner.hold.target == nil, let rows = part.log.rowsNow() else { return [:] }
        let stock = holder(part.log)
        var left = rows.filter { Log.isOfAudiobookshelf($0.key) }, taken: [String: Log.Entry] = [:]
        for index in owed.sorted(by: { (list[$0][keyPath: part.owed] ?? 0) < (list[$1][keyPath: part.owed] ?? 0) }) where list[index].scope == stock {
            let until = list[index][keyPath: part.owed] ?? 0
            let theirs = left.filter { Log.moment(of: $0.value) <= until }
            list[index][keyPath: part.rows].merge(theirs) { Log.merged(read: $0, run: $1) }
            list[index][keyPath: part.owed] = nil
            taken.merge(theirs) { $1 }
            for id in theirs.keys { left[id] = nil }
        }
        return taken
    }

    /// The row of a title that played on, once another person is known to be
    /// signed in.
    private func takePlayed<Log>(_ part: Part<Log>, in list: inout [Entry]) -> [String: Log.Entry] {
        var taken: [String: Log.Entry] = [:]
        for index in list.indices {
            guard let id = list[index].playing, Log.isOfAudiobookshelf(id), list[index].account.verdict() == .another,
                  list[index].scope == holder(part.log), let row = part.log.rowsNow()?[id] else { continue }
            list[index][keyPath: part.rows].merge([id: row]) { Log.merged(read: $0, run: $1) }
            taken[id] = row
        }
        return taken
    }

    /// Whether rows went back.
    private func settle<Log>(_ part: Part<Log>, of entry: Entry, isBack: Bool) -> Bool {
        let held = entry[keyPath: part.rows]
        guard !held.isEmpty, entry.scope == holder(part.log), part.log.rowsNow() != nil else { return false }
        // Rows that stand on both sides are of a change an end of the app
        // cut in two.
        if isBack { part.log.comeBack(held) } else { part.log.leave(held) }
        return isBack
    }

    /// The document lets go of the rows that came back once the database
    /// holds them. Somebody else may have signed in meanwhile: theirs stay.
    private func forgetReturned() async {
        await books.log.awaitPendingWrites()
        await episodes.log.awaitPendingWrites()
        guard var list = document() else { return }
        for index in list.indices where Self.isBack(list[index].account) {
            forgetLanded(books, in: &list[index])
            forgetLanded(episodes, in: &list[index])
        }
        _ = save(list)
    }

    private func forgetLanded<Log>(_ part: Part<Log>, in entry: inout Entry) {
        guard entry.scope == holder(part.log), let landed = part.log.landedRows() else { return }
        entry[keyPath: part.rows] = entry[keyPath: part.rows].filter { id, row in
            landed[id].map { Log.merged(read: $0, run: row) != $0 } ?? true
        }
    }
}

/// A log whose rows of Audiobookshelf are of the person signed in there.
@MainActor
protocol HeldLog: ShelfLog {
    nonisolated static func isOfAudiobookshelf(_ id: String) -> Bool
    /// The moment (ms) of the hearing a row tells of.
    nonisolated static func moment(of row: Entry) -> Double
    nonisolated static func merged(read: Entry, run: Entry) -> Entry
    /// The rows; nil while they do not read.
    func rowsNow() -> [String: Entry]?
    /// Rows laid down elsewhere leave; one that changed since stays.
    func leave(_ rows: [String: Entry])
    /// Rows come back, by the log's own rule where one stands.
    func comeBack(_ rows: [String: Entry])
    /// The rows the database holds; nil while they do not read.
    func landedRows() -> [String: Entry]?
    func awaitPendingWrites() async
}
