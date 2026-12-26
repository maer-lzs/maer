// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The listening history of books and songs (data layer only): one entry
/// per title id, the time of its latest hearing, newest first on the page.
/// A book comes in when its position crosses into played or when it is
/// marked finished, and leaves the page when that mark is taken back (a
/// tombstone, like the episodes of `PodcastListenLog`). A song comes in once
/// half of it or four minutes have played, whichever comes first, once per
/// hearing (`songHeard`); hearing it again moves its one entry to the top.
///
/// It follows the account like every family on the shelf: what was heard
/// under another account rests there and comes back with it, nothing is
/// deleted. It starts empty: nothing is filled in from before it existed.
@MainActor
final class ListenHistory {
    /// Enrolled where it is built, so a change of account reaches the
    /// history at its moment (`followOwner`); built at start (`followAtStart`).
    static let shared = AccessFollowers.enrolled(ListenHistory())

    nonisolated enum Family: String, Codable, Sendable, CaseIterable {
        case book
        case music
    }

    nonisolated struct Entry: Codable, Equatable, Sendable {
        let id: String
        var family: Family
        var title: String
        /// The author of a book, the artist of a song.
        var subtitle: String
        /// Epoch ms of the latest hearing.
        var heardAt: Double
        /// Epoch ms of a taken back "finished". A tombstone: only a NEWER
        /// hearing brings the entry back.
        var unheardAt: Double?

        var isHeard: Bool { unheardAt.map { heardAt > $0 } ?? true }
    }

    /// Title id to entry; the latest hearing wins.
    private(set) var entries: [String: Entry] = [:]
    /// The rows could not be read at the start: the page says so instead
    /// of calling the history empty.
    var rowsUnread: Bool { keeper.startReadFailed }
    /// Whether the start missed rows (`RowChain.startIncomplete`).
    var startIncomplete: Bool { keeper.startIncomplete }
    private var loaded = false

    /// Where the start read of the rows ran: on the main thread (a hearing,
    /// a hand-over, the start follow) or on a background task (the page).
    nonisolated enum StartRead: Equatable, Sendable { case main, background }
    /// Nil until the rows were read; a witness asks it.
    private(set) var startRead: StartRead?
    /// The rows, one per title, and their one write chain; a witness hands
    /// in a database file of its own.
    private let keeper: RowKeeper<Entry>
    private let database: MaerDatabase
    /// The account signed in now; a witness hands in its own.
    let identity: () -> String?
    /// Hands the history to the account that holds the device's stock, by
    /// the one hand-over of the logs (`ShelfLogOwner`): a hand-over that
    /// could not happen holds, and the entries taken meanwhile wait on the
    /// disk for the account they were heard under.
    let shelfOwner: ShelfLogOwner<Entry, HeldNote>
    typealias Resting = ShelfLogOwner<Entry, HeldNote>.Resting
    nonisolated static let shelfFamily = "listen-history"

    /// What waits for a held hand-over: the call, as data.
    nonisolated enum HeldNote: Codable, Equatable, Sendable {
        case heard(id: String, family: Family, title: String, subtitle: String, at: Double)
        case unheard(id: String, at: Double)
    }

    init(database: MaerDatabase = .shared, identity: @escaping () -> String? = { AccessFollowers.identity }) {
        self.database = database
        self.identity = identity
        keeper = RowKeeper(database: database, table: .listenHistory, label: "HISTORY", logsSaves: true)
        shelfOwner = ShelfLogOwner(family: Self.shelfFamily, label: "HISTORY", logger: .library, one: "entry",
                                   many: "entries", keeper: keeper, database: database)
        // Rows read after a failed start join by the history's own rule: a
        // tombstone yields only to a newer hearing (`merged`).
        keeper.adopt = { [weak self] read in
            guard let self else { return }
            self.entries = Self.adopted(read: read.mapValues(Self.readable), run: self.entries)
        }
        shelfOwner.entries = { [weak self] in self?.entries ?? [:] }
        // Rows that rested during the move to Navidrome's new ids come back
        // under the old ones and move here.
        shelfOwner.setEntries = { [weak self] in
            guard let self else { return }
            self.entries = Self.moved($0, self.titleNow)
        }
        shelfOwner.loadIfNeeded = { [weak self] in self?.loadIfNeeded() }
        shelfOwner.release = { [weak self] notes in notes.forEach { self?.run($0) } }
    }

    // MARK: - The rules (pure)

    /// An entry as it is read back: a catalogue title and a Gutenberg author
    /// written before their rules read readable (`FreeCatalog.storedTitle`,
    /// `FreeCatalog.gutenbergAuthor`, which leave a readable name as it is).
    nonisolated static func readable(_ entry: Entry) -> Entry {
        var read = entry
        read.title = FreeCatalog.storedTitle(entry.title, itemId: entry.id)
        guard entry.id.hasPrefix(FreeCatalog.gutenbergPrefix),
              let author = FreeCatalog.gutenbergAuthor(entry.subtitle) else { return read }
        read.subtitle = author
        return read
    }

    /// Which page a playing title belongs to, nil for none (a podcast, a
    /// radio station). A book of the books tab, or a title the books shelf
    /// holds (a Booksonic album there is a book, not songs), counts when it
    /// is finished; server music and music of the open catalogs (archive
    /// albums and tracks, Jamendo) count song by song.
    nonisolated static func family(of id: String, markedForm: ProgressMark.StartedForm?,
                                   onBookShelf: Bool) -> Family? {
        if MediaFamily.booksTabMember(id, markedForm: markedForm) || onBookShelf { return .book }
        if MusicSourceRule.isServerMusic(id) { return .music }
        if MediaFamily.of(id) == .catalog, MediaFamily.isMusicByForm(id, markedForm: markedForm) { return .music }
        return nil
    }

    /// Whether this tick finishes a book for the history: its phase turned
    /// into played now. A book that stood played already does not come in
    /// again with every tick; a new finish after it was taken back does.
    nonisolated static func bookFinished(before: ProgressMark.PlayState.Phase,
                                         after: ProgressMark.PlayState.Phase) -> Bool {
        after == .played && before != .played
    }

    /// The row id of a catalog song: a track of a release takes its song
    /// address, a title that is one song (a song address already, or a
    /// release of one track) keeps its id. A Gutenberg work keeps its id
    /// too: no page answers a song address of Gutenberg.
    nonisolated static func catalogSongId(itemId: String, trackIndex: Int, trackCount: Int) -> String {
        guard !CatalogSongID.isSong(itemId), trackCount > 1,
              !itemId.hasPrefix(FreeCatalog.gutenbergPrefix) else { return itemId }
        return CatalogSongID.make(album: itemId, index: trackIndex)
    }

    /// The seconds after which a song counts as heard: half of it, at most
    /// four minutes. A song without a known length never counts.
    nonisolated static func songThreshold(duration: Double) -> Double? {
        guard duration > 0 else { return nil }
        return min(duration / 2, 240)
    }

    /// Whether this tick enters the song: its position within the song has
    /// passed the threshold and this hearing has not entered it yet. A
    /// hearing ends when the song changes or its position goes back under
    /// the threshold, so one hearing writes once and a second one moves the
    /// entry to the top. `noted` is the song this hearing entered already.
    nonisolated static func songHeard(song: String, position: Double, duration: Double,
                                      noted: String?) -> (enter: Bool, noted: String?) {
        guard let threshold = songThreshold(duration: duration), position >= threshold else {
            return (false, noted == song ? nil : noted)
        }
        guard noted != song else { return (false, noted) }
        return (true, song)
    }

    /// The glyph of the tile that opens the history, in both tabs.
    nonisolated static let systemImage = "clock.arrow.circlepath"

    /// The moment a row shows, or nil when it cannot be true (before 2000).
    nonisolated static func shownDate(_ entry: Entry) -> Date? {
        guard entry.heardAt >= PodcastListenLog.earliestPlausibleMs else { return nil }
        return Date(timeIntervalSince1970: entry.heardAt / 1000)
    }

    /// The page of one family: heard entries, newest first.
    nonisolated static func historyList(_ entries: [String: Entry], family: Family) -> [Entry] {
        entries.values.filter { $0.family == family && $0.isHeard }.sorted { $0.heardAt > $1.heardAt }
    }

    /// One id held by the rows and by this run: the later hearing and the
    /// later tombstone both stand, empty texts are filled from the other.
    nonisolated static func merged(read: Entry, run: Entry) -> Entry {
        let (later, other) = run.heardAt >= read.heardAt ? (run, read) : (read, run)
        var out = later
        out.unheardAt = [read.unheardAt, run.unheardAt].compactMap { $0 }.max()
        if out.title.isEmpty { out.title = other.title }
        if out.subtitle.isEmpty { out.subtitle = other.subtitle }
        return out
    }

    nonisolated static func adopted(read: [String: Entry], run: [String: Entry]) -> [String: Entry] {
        read.merging(run) { fromRows, fromRun in merged(read: fromRows, run: fromRun) }
    }

    /// Where a row leads: a book row to the book, a song row to the song's
    /// album. A row that leads nowhere on this device names its reason
    /// (`UnavailableReason`), never silence.
    nonisolated enum Target: Equatable, Sendable {
        /// A book on this device's shelf (a server book or a local file).
        case book(itemId: String)
        /// A catalog audiobook: self-describing, it opens from its id on
        /// its detail page. It never stands in the shelf's entries.
        case catalogBook(itemId: String)
        /// The page of an open catalog release; a title that is one song
        /// is its own release.
        case catalogAlbum(itemId: String)
        /// A song of a music server set up here. Its row keeps the song id
        /// only, so the album is asked of the server when the row is tapped.
        case serverSong(itemId: String)
        case unavailable(UnavailableReason)
    }

    /// - Parameters:
    ///   - onShelf: whether the shelf's entries hold the title now (server
    ///     books and local files; catalog works never stand there).
    ///   - sourceConfigured: whether the server the id names is set up here.
    nonisolated static func target(of entry: Entry, onShelf: Bool, sourceConfigured: Bool) -> Target {
        switch entry.family {
        case .book:
            if MediaFamily.of(entry.id) == .catalog { return .catalogBook(itemId: entry.id) }
            return onShelf ? .book(itemId: entry.id) : .unavailable(.notInLibrary)
        case .music:
            if MusicSourceRule.isServerMusic(entry.id) {
                return sourceConfigured
                    ? .serverSong(itemId: entry.id)
                    : .unavailable(.sourceNotConfigured(source: ItemNamespace.of(entry.id) ?? "music"))
            }
            if MediaFamily.of(entry.id) == .catalog {
                return .catalogAlbum(itemId: CatalogSongID.album(of: entry.id))
            }
            return .unavailable(.unknownSource)
        }
    }

    /// A title in the form the server set up here answers to now, once this
    /// device's stores moved to it; a witness sets its own.
    var titleNow: (String) -> String = {
        SubsonicProvider.canonicalItemId($0, canonical: SubsonicProvider.idsAreCanonical && !NavidromeRekeyRun.isPending())
    }

    /// Every entry under the form `map` gives. An old and a new id of one
    /// title become one entry by the history's own rule (`merged`); the one
    /// already under the new id gives its texts on an equal moment.
    nonisolated static func moved(_ entries: [String: Entry], _ map: (String) -> String) -> [String: Entry] {
        let moves = NavidromeRekey.moves(entries.keys, map)
        guard !moves.isEmpty else { return entries }
        var out = entries
        for (from, to) in moves {
            guard let old = out.removeValue(forKey: from) else { continue }
            let entry = Entry(id: to, family: old.family, title: old.title, subtitle: old.subtitle,
                              heardAt: old.heardAt, unheardAt: old.unheardAt)
            out[to] = out[to].map { merged(read: entry, run: $0) } ?? entry
        }
        return out
    }

    /// Every entry under the form the server answers to (`NavidromeRekey`);
    /// how many changed and how many there were. Nil while the rows could
    /// not be read, or did not land under their new ids: the pass ends with
    /// a marker, and it may not stand over old rows.
    func rekey(_ map: (String) -> String) async -> (changed: Int, total: Int)? {
        loadIfNeeded()
        guard keeper.readAgainNow() else { return nil }
        let total = entries.count
        let changed = NavidromeRekey.changedCount(entries.keys, map)
        entries = Self.moved(entries, map)
        persist()
        await keeper.awaitPendingWrites()
        guard let landed = keeper.landedRows(), NavidromeRekey.changedCount(landed.keys, map) == 0 else { return nil }
        return (changed, total)
    }

    // MARK: - Owner (the history follows the account like every family, `shelfOwner`)

    /// A held call, run now.
    private func run(_ note: HeldNote) {
        switch note {
        case let .heard(id, family, title, subtitle, at):
            noteHeard(id: id, family: family, title: title, subtitle: subtitle, at: at)
        case let .unheard(id, at):
            markUnheard(id: id, at: at)
        }
    }

    // MARK: - Recording

    /// A hearing of `id` at `at` (epoch ms): its one entry takes the time
    /// and moves to the top; a tombstone yields only to a newer hearing.
    func noteHeard(id: String, family: Family, title: String, subtitle: String,
                   at: Double = Date().timeIntervalSince1970 * 1000) {
        if shelfOwner.waits(.heard(id: id, family: family, title: title, subtitle: subtitle, at: at)) { return }
        loadIfNeeded()
        let id = titleNow(id)
        let heard = Entry(id: id, family: family, title: title, subtitle: subtitle, heardAt: at)
        let next = entries[id].map { Self.merged(read: $0, run: heard) } ?? heard
        guard next != entries[id] else { return }
        entries[id] = next
        MusicServerStampBook.stamp(id, kind: .history)
        persist()
    }

    /// "Finished" taken back: the entry stays, flagged, and leaves the page
    /// until a newer hearing.
    func markUnheard(id: String, at: Double = Date().timeIntervalSince1970 * 1000) {
        if shelfOwner.waits(.unheard(id: id, at: at)) { return }
        loadIfNeeded()
        let id = titleNow(id)
        guard var entry = entries[id] else { return }
        entry.unheardAt = max(entry.unheardAt ?? 0, at)
        entries[id] = entry
        persist()
    }

    /// A book marked finished comes in, a finish taken back leaves the page.
    func noteFinished(_ finished: Bool, id: String, title: String, subtitle: String) {
        if finished {
            noteHeard(id: id, family: .book, title: title, subtitle: subtitle)
        } else {
            markUnheard(id: id)
        }
    }

    /// The page of one family.
    func history(_ family: Family) -> [Entry] {
        loadIfNeeded()
        return Self.historyList(Self.ofThisServer(entries), family: family)
    }

    /// A song heard under another music server leaves the page until its
    /// server is back (`MusicServerStampBook`).
    private static func ofThisServer(_ entries: [String: Entry]) -> [String: Entry] {
        entries.filter { !MusicServerStampBook.isElsewhere($0.key, kind: .history) }
    }

    /// The page of one family for the screen: the list sorted on a
    /// background task; the rows read on one too, when nothing read them
    /// before. Only taking the read rows touches the main actor; a start
    /// that came first in the meantime (a hearing while the read ran) keeps
    /// its rows, and the page sorts what the store holds. NOT off the main
    /// thread: the start read of a signed-in person, which the start follow
    /// (`followAtStart`, hand-over, `loadIfNeeded`) runs on the main thread
    /// at app start, and the read of a hearing or a finish that came first.
    func historyOffMain(_ family: Family) async -> [Entry] {
        if !loaded {
            let started = Date()
            let database = self.database
            // detached because the start read is file work off the MainActor
            let read = await Task.detached(priority: .userInitiated) {
                Result { try RowKeeper<Entry>.readNow(database: database, table: .listenHistory) }
            }.value
            if !loaded {
                loaded = true
                startRead = .background
                if let rows = keeper.started(with: read) {
                    // Through the same rule as the two other ways in: a
                    // Gutenberg author reads as a name here too.
                    entries = rows.mapValues(Self.readable)
                    let ms = Int(Date().timeIntervalSince(started) * 1000)
                    Logger.library.notice("HISTORY start off the main thread: entries=\(rows.count) ms=\(ms)")
                }
            }
        }
        let snapshot = Self.ofThisServer(entries)
        // detached because sorting the history is CPU work off the MainActor
        return await Task.detached(priority: .userInitiated) { Self.historyList(snapshot, family: family) }.value
    }

    // MARK: - Persistence

    func awaitPendingWrites() async {
        await keeper.awaitPendingWrites()
    }

    /// The rows, synchronously through the keeper, before every mutation.
    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        startRead = .main
        let started = Date()
        guard let rows = keeper.startNow() else { return }
        entries = rows.mapValues(Self.readable)
        let ms = Int(Date().timeIntervalSince(started) * 1000)
        Logger.library.notice("HISTORY start: entries=\(rows.count) ms=\(ms)")
    }

    /// Only the entries that changed go to the rows. No entry is removed
    /// here (taken back is a mark on it), so an empty snapshot is never what
    /// this write means; rows leave in `leave` alone.
    private func persist() {
        keeper.write(emptying: .refused) { [weak self] in self?.entries }
    }
}

/// The account calls come from the one hand-over of the logs (`ShelfLog`).
extension ListenHistory: ShelfLog {
    var followerName: String { "listen-history" }
}

extension ListenHistory: HeldLog {
    nonisolated static func isOfAudiobookshelf(_ id: String) -> Bool { ItemNamespace.isAudiobookshelf(id) }
    nonisolated static func moment(of row: Entry) -> Double { row.heardAt }

    func rowsNow() -> [String: Entry]? {
        loadIfNeeded()
        return keeper.readAgainNow() ? entries : nil
    }

    func leave(_ rows: [String: Entry]) {
        let gone = rows.filter { entries[$0.key] == $0.value }
        guard !gone.isEmpty else { return }
        for id in gone.keys { entries[id] = nil }
        // The one removal of this log: the rows lie in `HeldHistory`.
        keeper.write(emptying: .allowed) { [weak self] in self?.entries }
    }

    func comeBack(_ rows: [String: Entry]) {
        let next = entries.merging(rows) { Self.merged(read: $0, run: $1) }
        guard next != entries else { return }
        entries = next
        persist()
    }

    func landedRows() -> [String: Entry]? { keeper.landedRows() }
}
