// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Combine
import OSLog

/// Mär playlists. The SECOND playlist type next to the server playlists.
///
/// A server playlist can only reference what the server owns (`owns(itemId:)`),
/// and that gate is correct: a catalogue track has no address on Navidrome. A
/// mixed list therefore needs its own type, living where every id is valid.
///
/// The data shape follows `PlayQueue` on purpose: a list of IDS, not files.
/// Every device resolves and streams them itself, so nothing is transferred.
@MainActor
final class MaerPlaylists: ObservableObject {
    static let shared = MaerPlaylists()

    nonisolated struct Playlist: Codable, Identifiable, Hashable {
        var id: String
        var name: String
        /// A version that LOST a merge and was kept instead of dropped. It
        /// stays on this device: pushing it would multiply the same rescue
        /// across every device on the next reconcile. Renaming it clears the
        /// mark. That is the user adopting it as a normal list.
        var isRescue: Bool = false
        /// Timestamp of the last change. The cross-device merge works per
        /// LIST, not per entry: an entry-level union cannot tell a deletion
        /// from a missing entry.
        var updatedAt: Double
        var itemIds: [String]
        /// Title snapshots per entry id, the first generation of what an
        /// entry carries. Kept beside `snapshots` for devices and blobs that
        /// speak only titles. See `MaerPlaylistMerge.Entry.titles`.
        var titles: [String: String] = [:]
        /// What each entry carries when it travels (`CarriedItem`: title,
        /// subtitle, duration, public cover, source). The seam `SyncCarried`
        /// takes it on adding and resolves it on the other device.
        var snapshots: [String: CarriedItem] = [:]
        /// The name's own clock, set on rename. See
        /// `MaerPlaylistMerge.Entry.nameUpdatedAt` for why the list clock
        /// cannot answer whose name is newer.
        var nameUpdatedAt: Double?
        /// Why a rescue copy exists, for the row under its name. Local only.
        var rescueReason: String?
        /// Entries removed from this list, with the moment of removal. The
        /// merge works per entry, and a removal must be a fact that
        /// travels, or the title returns from the other device. See
        /// `MaerPlaylistMerge.Entry.removed`.
        var removed: [String: Double] = [:]
        /// The moment each entry was added; the witness that tells a re-add
        /// from a removal. See `MaerPlaylistMerge.Entry.added`.
        var added: [String: Double] = [:]

        // Tolerant decoding: files written before the rescue mark existed have
        // no such field, and a missing field must not fail the whole store.
        enum CodingKeys: String, CodingKey {
            case id, name, isRescue, updatedAt, itemIds, titles, snapshots, nameUpdatedAt, rescueReason, removed, added
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            name = try c.decode(String.self, forKey: .name)
            isRescue = (try? c.decode(Bool.self, forKey: .isRescue)) ?? false
            updatedAt = try c.decode(Double.self, forKey: .updatedAt)
            itemIds = try c.decode([String].self, forKey: .itemIds)
            titles = (try? c.decode([String: String].self, forKey: .titles)) ?? [:]
            snapshots = (try? c.decode([String: CarriedItem].self, forKey: .snapshots)) ?? [:]
            nameUpdatedAt = try? c.decode(Double.self, forKey: .nameUpdatedAt)
            rescueReason = try? c.decode(String.self, forKey: .rescueReason)
            // bearable, because a missing field is a file from before the field
            removed = (try? c.decode([String: Double].self, forKey: .removed)) ?? [:]
            // bearable, because a missing field is a file from before the field
            added = (try? c.decode([String: Double].self, forKey: .added)) ?? [:]
        }
        init(id: String, name: String, isRescue: Bool = false, updatedAt: Double,
             itemIds: [String], titles: [String: String] = [:], snapshots: [String: CarriedItem] = [:],
             nameUpdatedAt: Double? = nil, rescueReason: String? = nil,
             removed: [String: Double] = [:], added: [String: Double] = [:]) {
            self.id = id
            self.name = name
            self.isRescue = isRescue
            self.updatedAt = updatedAt
            self.itemIds = itemIds
            self.titles = titles
            self.snapshots = snapshots
            self.nameUpdatedAt = nameUpdatedAt
            self.rescueReason = rescueReason
            self.removed = removed
            self.added = added
        }

        /// What an entry carries: the snapshot, or the first-generation
        /// title alone when only that travelled. A Gutenberg snapshot written
        /// before its rules reads readable (`FreeCatalog.gutenbergReadable`).
        func carried(for itemId: String) -> CarriedItem? {
            (snapshots[itemId] ?? titles[itemId].map { CarriedItem(id: itemId, title: $0) })
                .map(FreeCatalog.gutenbergReadable)
        }

        /// A list with at least one rule is a routine: it stands on Start,
        /// not among the Music tab's playlists. Any id under the rule
        /// prefix counts, a form this build does not read among them.
        var isRoutine: Bool { itemIds.contains(where: ItemNamespace.isRoutineRule) }
    }

    /// Deleted lists with the moment of deletion. Without this mark a list
    /// deleted here returns from iCloud on the next reconcile.
    private static let tombstoneKey = "maerPlaylistTombstones"
    /// Where a stored value that is no set of marks is set aside before
    /// new marks are written over it.
    private static let tombstoneAsideKey = "maerPlaylistTombstones.unread"
    /// The marks as `PlaylistTombstones` reads them; every writer (a
    /// delete, a merge, a change of owner) keeps what does not read.
    var tombstones: [String: Double] {
        get { PlaylistTombstones.marks(defaults.object(forKey: Self.tombstoneKey)) }
        set {
            let raw = defaults.object(forKey: Self.tombstoneKey)
            if PlaylistTombstones.isUnread(raw) {
                defaults.set(raw, forKey: Self.tombstoneAsideKey)
                Logger.library.error("PLAYLIST deletion marks do not read, set aside, the new marks are written")
            }
            defaults.set(PlaylistTombstones.merged(newValue, over: raw), forKey: Self.tombstoneKey)
        }
    }

    @Published private(set) var playlists: [Playlist] = [] {
        didSet {
            if Self.routineNames(playlists) != Self.routineNames(oldValue) { routinesChanged() }
        }
    }

    /// Told when a routine comes, goes or changes its name, never for a
    /// write that leaves the routines as they are (a stamp from the sync,
    /// an episode added). Siri and Shortcuts offer the routines by name.
    var routinesChanged: @MainActor () -> Void = MaerPlaylists.refreshShortcuts

    /// The routines by id with their names: what a shortcut offers.
    nonisolated static func routineNames(_ lists: [Playlist]) -> [String: String] {
        Dictionary(lists.filter(\.isRoutine).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    /// Told after every save, so the runner carries a local change to the
    /// far side without waiting for the next start. Set by the runner.
    var changed: (@MainActor () -> Void)?

    /// Upper bound across ALL Mär playlists. Measured: ids are 6–61 characters
    /// (`rss:` is the most expensive class), ~32 bytes each with JSON overhead;
    /// the iCloud key-value store holds 1 MB, so ~32,000 entries fit. 5,000 is
    /// 16 % of that. Headroom for the expensive class and for later fields.
    /// The bound applies locally already, so the cross-device merge never has
    /// to take anything away.
    static let entryLimit = 5_000

    /// The lists live as rows (one per list, `maer_playlist`), with their
    /// one write chain (`RowKeeper`).
    private let keeper: RowKeeper<Playlist>
    /// Whether the start missed rows (`RowChain.startIncomplete`).
    var startIncomplete: Bool { keeper.startIncomplete }
    /// Whether the lists of the rows are in this memory; rows the start
    /// could not read are read again at once when they can be.
    func rowsAreRead() -> Bool { keeper.readAgainNow() }

    /// The settings that hold the deletion marks.
    private let defaults: UserDefaults

    /// Database and settings are chosen once; a witness hands in its own.
    init(database: MaerDatabase = MaerDatabase.shared, defaults: UserDefaults = AppStorageKeys.store) {
        self.defaults = defaults
        keeper = RowKeeper(database: database, table: .maerPlaylist, label: "PLAYLIST", logsSaves: true)
        self.database = database
        let follower = database.restingShelf.map { ShelfFollower(family: Self.shelfFamily, shelf: $0, label: "PLAYLIST") }
        self.follower = follower
        // While a replacement is open, every write of the rows carries its mark.
        keeper.mark = { [weak follower] in follower?.mark() }
        load()
    }

    // MARK: - The owner of the lists

    /// The lists' way through the shelf where the lists of another account
    /// rest (`ShelfFollower`); nil without a shelf.
    private let follower: ShelfFollower?
    private let database: MaerDatabase
    private static let shelfFamily = "playlists"

    /// What rests for an account: its lists, rescue copies included (they
    /// never travel, so the shelf is their only place), and its deletion
    /// marks.
    nonisolated struct Resting: Codable, Equatable {
        var lists: [Playlist]
        var tombstones: [String: Double]
        /// Rows of the account that this build could not decode, as stored
        /// (key and payload). They rest with the account and come back to
        /// its rows unread, so they never stand under another account.
        var unread: [String: Data]? = nil
    }

    /// The rows are being written; their unread part is read after.
    private struct RowsStillWriting: Error {}

    /// The rows this build cannot decode, as stored; nil when there are
    /// none. Throws when the read fails, so a hand-over holds instead of
    /// leaving them under the next account.
    private func undecodedRows() throws -> [String: Data]? {
        // Only a start that missed rows, or rows that came back, can leave
        // such rows; otherwise there is nothing to read.
        guard keeper.startIncomplete else { return nil }
        // Read after the chain, never beside it (the chain's one rule): a
        // hand-over right after a replacement would see the rows before its
        // write landed. The read is quick, so the hand-over holds instead
        // of waiting.
        guard keeper.mayReadBesideTheChain else {
            Logger.library.notice("PLAYLIST owner held: a write of the rows is on its way")
            throw RowsStillWriting()
        }
        let rows = try keeper.undecodedNow()
        return rows.isEmpty ? nil : rows
    }

    /// Hands the lists to the account signed in now (`scope`) by the
    /// shelf's one rule (`RestingShelf.handOver`): nothing goes from the
    /// holder's lists to `scope`. False while the hand-over cannot happen
    /// (rows unread, a rest not laid or unreadable); the runner then holds
    /// its round, since a round would carry the holder's lists to `scope`.
    func follow(owner scope: String, previous: String? = nil) -> Bool {
        guard let follower else { return true }
        let rested = playlists.count
        // Unread rows join the lists of this run once they are read
        // (`RowKeeper.union`): the holder's would come back.
        guard let step = follower.follow(
            to: scope, previous: previous, unread: keeper.startReadFailed, landing: .marked,
            landed: { [database] name in
                try OwnerMark.stands(family: Self.shelfFamily, replacement: name, database: database)
            },
            current: {
                // The picture of the holder's stock is taken here, at the
                // lay, with the rows this build cannot read.
                let unread = try undecodedRows()
                Logger.library.notice("PLAYLIST owner rest taken at=\(Date().timeIntervalSince1970, privacy: .public) lists=\(self.playlists.count) unread=\(unread?.count ?? 0)")
                return Resting(lists: playlists, tombstones: tombstones, unread: unread)
            },
            replace: { rest, _, _ in try replace(with: rest) }) else { return false }
        switch step {
        case .kept: return true
        case .first: Logger.library.notice("PLAYLIST owner first lists=\(rested)")
        case .unread: Logger.library.notice("PLAYLIST owner held: rows unread")
        case .moved: Logger.library.notice("PLAYLIST owner moved rested=\(rested) lists=\(self.playlists.count)")
        }
        return step != .unread
    }

    /// The lists of the new owner replace the ones here; the holding settles
    /// once the rows hold them.
    private func replace(with incoming: Resting?) throws {
        // What can throw comes first: a replacement that throws touches nothing.
        let leaving = try undecodedRows() ?? [:]
        tombstones = incoming?.tombstones ?? [:]
        playlists = Self.ordered(Self.keyed(incoming?.lists ?? []))
        // The owner changed, and the lists before rest on the shelf, the
        // rows this build cannot read with them. In the same transaction as
        // the new lists and the mark: those rows leave the table, and the
        // unread rows of the incoming account come back as they are.
        let carried = keeper.carriedRows(leaving: leaving, coming: incoming?.unread ?? [:],
                                         kept: Set(playlists.map(\.id)))
        save(emptying: .allowed, also: carried)
        // The rows that came back are rows this build does not read.
        if !(incoming?.unread ?? [:]).isEmpty { keeper.noteRowsNotRead() }
    }

    var totalEntries: Int { playlists.reduce(0) { $0 + $1.itemIds.count } }

    // MARK: - Reading

    func playlist(id: String) -> Playlist? { playlists.first { $0.id == id } }

    // MARK: - Writing

    @discardableResult
    func create(name: String, itemIds: [String] = []) -> Playlist {
        let kept = itemIds.filter { PlayQueue.canEnqueue($0) }
        let snapshots = Self.snapshots(for: kept)
        let list = Playlist(id: UUID().uuidString,
                            name: Self.uniqueName(name.trimmingCharacters(in: .whitespacesAndNewlines),
                                                  among: playlists.map(\.name)),
                            updatedAt: Date().timeIntervalSince1970,
                            itemIds: kept,
                            titles: snapshots.mapValues(\.title),
                            snapshots: snapshots)
        playlists.append(list)
        save(emptying: .refused)
        return list
    }

    /// A new list never takes a name that is already there: two devices
    /// creating "New Playlist" at once are two lists with two ids, and the
    /// person cannot tell them apart. The second one counts. Pure.
    nonisolated static func uniqueName(_ wanted: String, among existing: [String]) -> String {
        let taken = Set(existing.map { $0.lowercased() })
        guard taken.contains(wanted.lowercased()) else { return wanted }
        var counter = 2
        while taken.contains("\(wanted) \(counter)".lowercased()) { counter += 1 }
        return "\(wanted) \(counter)"
    }

    /// Outcome of adding. Nothing fails silently.
    enum AddOutcome: Equatable {
        case added
        /// Already there. Not an error, but not a silent repeat either.
        case alreadyThere
        /// The bound is reached; the number goes into the message.
        case limitReached(limit: Int)
        /// The type does not belong in a list. An endless stream is not a
        /// list entry. Same rule as the queue, no second gate concept.
        case notQueueable
        /// A routine holds one rule per show (`RoutineRule.clashes`).
        case showHasRule
        /// The list is gone, deleted here or on another device meanwhile.
        case listGone
    }

    /// `knownTitle` comes from the SURFACE that added the entry. It had
    /// the name on screen at the moment of the tap. The cache lookup is only
    /// the fallback now: with a cold catalogue cache it answers nil, and the
    /// snapshot loop used to `continue` wordlessly, which is how the user'
    /// shared list ended up as two "Unknown Title" rows on both devices.
    @discardableResult
    func add(itemId: String, to playlistId: String, knownTitle: String? = nil) -> AddOutcome {
        guard PlayQueue.canEnqueue(itemId) else { return .notQueueable }
        guard let index = playlists.firstIndex(where: { $0.id == playlistId }) else { return .listGone }
        if RoutineRule.clashes(itemId, in: playlists[index].itemIds) { return .showHasRule }
        if playlists[index].itemIds.contains(itemId) { return .alreadyThere }
        guard totalEntries < Self.entryLimit else { return .limitReached(limit: Self.entryLimit) }
        playlists[index].itemIds.append(itemId)
        // The add moment is the witness that outlives a removal mark from
        // the other device; adding again spends the local mark.
        playlists[index].added[itemId] = Date().timeIntervalSince1970
        playlists[index].removed[itemId] = nil
        // The snapshot is taken NOW, while the item is at hand. After a cold
        // start on another device the id may be all that is left of it.
        // The seam answers with everything it knows; the surface's title is
        // the fallback that still names the entry when the cache is cold.
        if let carried = Self.snapshots(for: [itemId])[itemId]
            ?? Self.usableTitle(knownTitle, for: itemId).map({ CarriedItem(id: itemId, title: $0) }) {
            playlists[index].snapshots[itemId] = carried
            playlists[index].titles[itemId] = carried.title
        } else {
            // The one routine whose only job is holding the name on
            // says so when it comes away empty.
            Logger.library.notice("PLAYLIST snapshot EMPTY for id=\(LogId.of(itemId), privacy: .public) — row will need the detail fetch")
        }
        playlists[index].updatedAt = Date().timeIntervalSince1970
        save(emptying: .refused)
        return .added
    }

    /// A title is only worth persisting when it NAMES the entry: never the
    /// raw id, never the unknown placeholder, which written into synced
    /// data would stand on every device. The rule lives at the seam
    /// (`SyncCarried.usableTitle`); this is its name here.
    static func usableTitle(_ candidate: String?, for itemId: String) -> String? {
        SyncCarried.usableTitle(candidate, for: itemId)
    }

    /// What the seam can carry for these ids right now. Never the raw id,
    /// never a placeholder: a stub's placeholder title written into SYNCED
    /// data would poison every device's rows.
    private static func snapshots(for itemIds: [String]) -> [String: CarriedItem] {
        var out: [String: CarriedItem] = [:]
        for id in itemIds {
            if let carried = AppSession.shared.carried(forId: id) { out[id] = carried }
        }
        return out
    }

    /// Fill snapshots a list is still missing. Entries added before the
    /// snapshot existed, on the device that can resolve them. Runs when the
    /// list page appears; saves only when something was actually learned.
    /// Answers the healing it started, if any, so a caller can await its end.
    @discardableResult
    func backfillTitles(playlistId: String) -> Task<Void, Never>? {
        guard let index = playlists.firstIndex(where: { $0.id == playlistId }) else { return nil }
        let missing = Self.untitled(playlists[index])
        guard !missing.isEmpty else { return nil }
        let learned = Self.snapshots(for: missing)
        if !learned.isEmpty {
            playlists[index].snapshots.merge(learned) { old, _ in old }
            playlists[index].titles.merge(learned.mapValues(\.title)) { old, _ in old }
            save(emptying: .refused)
        }
        // The cache is only the shortcut. What it cannot answer goes
        // the SAME reload way the row goes, so a shared list heals itself
        // instead of staying at the placeholder forever.
        let stillMissing = Self.untitled(playlists[index])
        guard !stillMissing.isEmpty else { return nil }
        return Task { await fetchMissingTitles(stillMissing, playlistId: playlistId) }
    }

    /// The entries of a list that lack a snapshot and name a title. A
    /// routine's rule or a show in a folder is no title, also in a form this
    /// build does not read: no source knows it, it becomes episodes when the
    /// list plays.
    nonisolated static func untitled(_ list: Playlist) -> [String] {
        list.itemIds.filter { list.snapshots[$0] == nil && !ItemNamespace.standsForShow($0) }
    }

    /// Resolve entries the session cache does not carry (catalogue ids are
    /// self-describing) and write the won snapshot BACK. The healing then
    /// travels to every device with the list.
    func fetchMissingTitles(_ itemIds: [String], playlistId: String) async {
        var learned: [String: CarriedItem] = [:]
        let session = AppSession.shared
        for id in itemIds {
            let provider = session.provider(for: id)
            // Healing in the background is an automatic question.
            guard let detail = try? await LookupOccasion.automatic({
                try await provider.fetchItemDetail(itemId: id)
            }) else { continue }
            let fetched = LibraryItem(id: id, media: detail.media, addedAt: nil)
            if let carried = SyncCarried.snapshot(forId: id, known: fetched,
                                                  coverURL: provider.coverURL(forItemId: id),
                                                  premium: session.feedPaidState(of: id)) {
                learned[id] = carried
            }
        }
        guard !learned.isEmpty,
              let index = playlists.firstIndex(where: { $0.id == playlistId }) else { return }
        playlists[index].snapshots.merge(learned) { old, _ in old }
        playlists[index].titles.merge(learned.mapValues(\.title)) { old, _ in old }
        Logger.library.notice("PLAYLIST healed \(learned.count) snapshot(s) via detail fetch")
        save(emptying: .refused)
    }

    /// What this device makes of an entry: the seam's answer with the
    /// entry's snapshot. Rows and cards ask this, nothing else.
    func resolution(of itemId: String, in list: Playlist) -> ItemResolution {
        AppSession.shared.resolve(forId: itemId, carried: list.carried(for: itemId))
    }

    /// Several at once (album, saving the queue). The bound counts per entry,
    /// as much is appended as fits, and the caller learns when something did
    /// not: the bound, or a rule over a show the routine already has one for.
    /// When nothing went in, the caller learns why: every entry already
    /// there, only what no list takes, or a list that is gone.
    @discardableResult
    func add(itemIds: [String], to playlistId: String,
             knownTitles: [String: String] = [:]) -> AddOutcome {
        var outcome = AddOutcome.added
        var addedAny = false
        var refusal: AddOutcome?
        for id in itemIds {
            let result = add(itemId: id, to: playlistId, knownTitle: knownTitles[id])
            if case .limitReached = result { outcome = result; break }
            switch result {
            case .added: addedAny = true
            case .showHasRule: outcome = result
            case .listGone: refusal = result
            case .alreadyThere, .notQueueable: refusal = refusal ?? result
            case .limitReached: break
            }
            if result == .listGone { break }
        }
        if outcome == .added, !addedAny, let refusal {
            Logger.library.notice("PLAYLIST bulk add of \(itemIds.count) entries added none: \(String(describing: refusal), privacy: .public)")
            return refusal
        }
        return outcome
    }

    func remove(itemId: String, from playlistId: String) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistId }) else { return }
        playlists[index].itemIds.removeAll { $0 == itemId }
        let now = Date().timeIntervalSince1970
        // The removal is a FACT that travels with the list (a tombstone per
        // entry); otherwise the other device's version hands the title back.
        playlists[index].removed[itemId] = now
        playlists[index].added[itemId] = nil
        playlists[index].updatedAt = now
        save(emptying: .refused)
    }

    func rename(playlistId: String, to name: String) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistId }) else { return }
        // A list without a name cannot be told apart from the others: the
        // old name stays.
        guard let trimmed = PlaylistNaming.name(typed: name) else {
            Logger.library.notice("PLAYLIST rename to a blank name refused, the name stays")
            return
        }
        playlists[index].name = trimmed
        // Naming a rescue copy is the user adopting it. From here on it is an
        // ordinary list and travels with the others.
        playlists[index].isRescue = false
        playlists[index].updatedAt = Date().timeIntervalSince1970
        // The name's own clock. Without it a rename on the side that later
        // loses the list on content died silently in the merge.
        playlists[index].nameUpdatedAt = Date().timeIntervalSince1970
        save(emptying: .refused)
    }

    /// A show goes into a folder, and out of any other folder it stood in:
    /// a show stands in one folder. Each list it leaves or joins carries the
    /// fact with its clock, as `add` and `remove` do. Into a folder that is
    /// gone meanwhile nothing goes, and the show stays where it stands.
    func file(show feedKey: String, into folderId: String) {
        guard playlist(id: folderId) != nil else {
            Logger.library.notice("PLAYLIST show not filed: the folder is gone")
            return
        }
        let entry = PodcastFolder.entry(feedKey: feedKey)
        let now = Date().timeIntervalSince1970
        var emptied: [String] = []
        var changed = false
        for index in playlists.indices {
            if playlists[index].id == folderId {
                guard !playlists[index].itemIds.contains(entry) else { continue }
                playlists[index].itemIds.append(entry)
                playlists[index].added[entry] = now
                playlists[index].removed[entry] = nil
                // The show's name travels, so a device that does not follow
                // it still names it.
                if let carried = Self.snapshots(for: [entry])[entry] {
                    playlists[index].snapshots[entry] = carried
                    playlists[index].titles[entry] = carried.title
                }
            } else if PodcastFolder.isFolder(playlists[index].itemIds), playlists[index].itemIds.contains(entry) {
                playlists[index].itemIds.removeAll { $0 == entry }
                playlists[index].removed[entry] = now
                playlists[index].added[entry] = nil
                if playlists[index].itemIds.isEmpty { emptied.append(playlists[index].id) }
            } else {
                continue
            }
            playlists[index].updatedAt = now
            changed = true
        }
        guard changed else { return }
        save(emptying: .refused)
        emptied.forEach { delete(playlistId: $0) }
    }

    /// A show leaves its folder; a folder left without a show goes, since
    /// an empty list would stand in the music tab.
    func unfile(show feedKey: String, from folderId: String) {
        remove(itemId: PodcastFolder.entry(feedKey: feedKey), from: folderId)
        if playlist(id: folderId)?.itemIds.isEmpty == true { delete(playlistId: folderId) }
    }

    /// A new folder with its first show; a folder is never empty.
    @discardableResult
    func createFolder(name: String, show feedKey: String) -> Playlist {
        let folder = create(name: name)
        file(show: feedKey, into: folder.id)
        return playlist(id: folder.id) ?? folder
    }

    /// A folder edited in the sheet it was made in: its name, the shows
    /// that join and those that leave (`PodcastFolder.edit`). It stays the
    /// same folder; the shows join first, so it is never empty on the way.
    func editFolder(id: String, name: String, join: [String], leave: [String]) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, playlist(id: id)?.name != trimmed { rename(playlistId: id, to: trimmed) }
        join.forEach { file(show: $0, into: id) }
        leave.forEach { remove(itemId: PodcastFolder.entry(feedKey: $0), from: id) }
        if playlist(id: id)?.itemIds.isEmpty == true { delete(playlistId: id) }
    }

    /// Saves the sheet that edits a folder: `chosen` are the shows checked
    /// among `candidates`, the subscriptions it offered.
    func editFolder(_ folder: Playlist, name: String, candidates: [String], chosen: Set<String>) {
        let edit = PodcastFolder.edit(folder.itemIds, candidates: candidates, chosen: chosen)
        editFolder(id: folder.id, name: name, join: edit.join, leave: edit.leave)
    }

    func delete(playlistId: String) {
        playlists.removeAll { $0.id == playlistId }
        // A folder's settings leave with it, and the clear travels.
        PodcastFolderSettings.forgetGone([playlistId]) { UserChoiceCloudSync.shared.noteScalar(key: $0, value: $1) }
        // The deletion needs to be a FACT, not the absence of one. Otherwise
        // the next reconcile hands the list back.
        var marks = tombstones
        marks[playlistId] = Date().timeIntervalSince1970
        tombstones = marks
        save(emptying: .allowed)
    }

    /// Adopt the state a merge produced. Rescue copies are appended, never
    /// pushed. See `MaerPlaylistMerge`.
    func apply(merged: [String: MaerPlaylistMerge.Entry],
               rescued: [MaerPlaylistMerge.Entry],
               tombstones marks: [String: Double],
               rescueName: (MaerPlaylistMerge.Entry) -> String,
               rescueReason: (MaerPlaylistMerge.Entry) -> String = { _ in "" }) {
        var next = playlists.filter { $0.isRescue }
        for (id, entry) in merged {
            next.append(Playlist(id: id, name: entry.name,
                                 updatedAt: entry.updatedAt, itemIds: entry.itemIds,
                                 titles: entry.titles, snapshots: entry.snapshots,
                                 nameUpdatedAt: entry.nameUpdatedAt, removed: entry.removed,
                                 added: entry.added))
        }
        let existing = next.map(\.itemIds)
        for candidate in rescued where MaerPlaylistMerge.needsRescue(candidate, existing: existing) {
            next.append(Playlist(id: UUID().uuidString, name: rescueName(candidate),
                                 isRescue: true, updatedAt: candidate.updatedAt,
                                 itemIds: candidate.itemIds, titles: candidate.titles,
                                 snapshots: candidate.snapshots, rescueReason: rescueReason(candidate)))
        }
        tombstones = marks
        // Folders the merge took away (deleted on another device): their
        // settings go here too; that device's clear travels on its own.
        let gone = Set(playlists.map(\.id)).subtracting(next.map(\.id))
        PodcastFolderSettings.forgetGone(gone, note: nil)
        playlists = next.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        // The merge carries the removal marks of the account: a list deleted
        // on another device leaves here as well, the last one too.
        save(emptying: .allowed)
    }

    /// Every list of podcast episodes whose shows are all known becomes the
    /// folder of their shows (`PodcastFolder.migrated`), the same on every
    /// device; one with a show that stands in another folder stays a list.
    /// The list clock stays, so two devices that move the same list write the
    /// same folder and settle on it. The unheard episodes of each list that
    /// moves go to Up Next (`enqueue`) once on this device, remembered by
    /// list id in `enqueuedBefore`. Answers the ids of the lists that moved.
    @discardableResult
    func foldPodcastLists(isHeard: (String) -> Bool, enqueue: ([String]) -> Void,
                          enqueuedBefore: inout Set<String>) -> [String] {
        guard !keeper.startReadFailed else { return [] }
        // A show goes into the first folder it lands in, in the lists' order.
        var folded = PodcastFolder.foldedShows(in: playlists.map(\.itemIds))
        var moved: [String] = []
        let feedKeyOf: (String) -> String? = { PlayerCoordinator.showId(forEpisodeId: $0).map { String($0.dropFirst("feed:".count)) } }
        let next = playlists.map { list -> Playlist in
            guard !list.isRescue, PodcastFolder.migrates(list.itemIds, feedKeyOf: feedKeyOf) else { return list }
            let migration = PodcastFolder.migrated(list.itemIds, feedKeyOf: feedKeyOf,
                                                   isHeard: isHeard, inOtherFolders: folded)
            // A list with a show of another folder comes back as it is.
            guard migration.entries != list.itemIds else { return list }
            folded.formUnion(migration.entries.compactMap(PodcastFolder.feedKey(of:)))
            if enqueuedBefore.insert(list.id).inserted { enqueue(migration.toUpNext) }
            // The marks carry the list clock, so every device writes the
            // same folder; an episode was added before the clock, so its
            // mark holds and the merge does not bring it back.
            var folder = list
            folder.itemIds = migration.entries
            for episode in list.itemIds { folder.removed[episode] = list.updatedAt }
            folder.added = Dictionary(migration.entries.map { ($0, list.updatedAt) }, uniquingKeysWith: { first, _ in first })
            folder.snapshots = [:]
            folder.titles = [:]
            moved.append(list.id)
            return folder
        }
        guard !moved.isEmpty else { return [] }
        playlists = next
        save(emptying: .refused)
        Logger.library.notice("PLAYLIST podcast lists became folders: \(moved.count)")
        return moved
    }

    /// Every list with its entries in the form `map` gives (Navidrome's new
    /// ids), by the rule the runner reads the far side with. Mechanics: the
    /// list clock stays, so the move does not travel as a change of its own.
    /// Returns how many lists changed and how many there are; nil while the
    /// start could not read the rows, which may hold lists with old ids.
    @discardableResult
    func rekey(_ map: (String) -> String) -> (changed: Int, total: Int)? {
        if keeper.startReadFailed { return nil }
        var changed = 0
        let next = playlists.map { list -> Playlist in
            let entry = NavidromeRekey.playlist(Self.entry(of: list), list: list.id, map)
            var moved = list
            moved.itemIds = entry.itemIds
            moved.titles = entry.titles
            moved.snapshots = entry.snapshots
            moved.removed = entry.removed
            moved.added = entry.added
            if moved != list { changed += 1 }
            return moved
        }
        if changed > 0 {
            playlists = next
            save(emptying: .refused)
        }
        return (changed, playlists.count)
    }

    /// Whether any list carries an id that `test` names, in the same set
    /// `rekey` moves (`NavidromeRekey.ids(of:)`), rescue lists included.
    func carriesId(where test: (String) -> Bool) -> Bool {
        playlists.contains { NavidromeRekey.ids(of: Self.entry(of: $0)).contains(where: test) }
    }

    private static func entry(of list: Playlist) -> MaerPlaylistMerge.Entry {
        .init(name: list.name, updatedAt: list.updatedAt, itemIds: list.itemIds, titles: list.titles,
              nameUpdatedAt: list.nameUpdatedAt, snapshots: list.snapshots, removed: list.removed,
              added: list.added)
    }

    /// Everything that may travel. Rescue copies stay here.
    var syncable: [Playlist] { playlists.filter { !$0.isRescue } }

    func move(playlistId: String, from source: IndexSet, to destination: Int) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistId }) else { return }
        // The page names places in the list it drew; a sync may have
        // shortened the list here meanwhile, and a place past its end moves
        // nothing.
        guard let ids = PlaylistMove.reordered(playlists[index].itemIds, from: source, to: destination) else {
            Logger.library.notice("PLAYLIST move refused: a place is not in the list")
            return
        }
        playlists[index].itemIds = ids
        playlists[index].updatedAt = Date().timeIntervalSince1970
        save(emptying: .refused)
    }

    // MARK: - Persistence: rows

    /// The rows, synchronously through the keeper (the store's load is
    /// synchronous by contract: the music tab reads the lists at once). A
    /// read that failed as a whole starts empty, and the keeper holds every
    /// write until the rows are read and joined; the lists of this run win
    /// per list (`RowKeeper.union`).
    private func load() {
        playlists = Self.ordered(keeper.startNow() ?? [:])
        keeper.adopt = { [weak self] read in
            guard let self else { return }
            self.playlists = Self.ordered(RowKeeper.union(read: read, run: Self.keyed(self.playlists)))
        }
        Logger.library.notice("PLAYLIST start: lists=\(self.playlists.count) entries=\(self.totalEntries)")
    }

    /// The rows hold a dictionary; the lists are shown in name order, the
    /// order every merge round leaves them in.
    nonisolated static func ordered(_ rows: [String: Playlist]) -> [Playlist] {
        rows.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    nonisolated static func keyed(_ lists: [Playlist]) -> [String: Playlist] {
        Dictionary(lists.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
    }

    /// The last handed-over write (witnesses).
    func awaitPendingWrites() async {
        await keeper.awaitPendingWrites()
    }

    /// Only the lists that changed go to the rows, in order (the diff
    /// against the known rows, or the rows the start read that are gone).
    /// A failure is logged; the lists live on in memory and the next change
    /// writes again (the carrier holds them too). `emptying` is `.allowed`
    /// only where removing lists is the action.
    private func save(emptying: RowEmptying, also: [SQLiteConnection.Statement] = []) {
        changed?()
        keeper.write(emptying: emptying, also: also) { [weak self] in self.map { Self.keyed($0.playlists) } }
    }
}
