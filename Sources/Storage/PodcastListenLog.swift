// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The show-INDEPENDENT listen log (data layer only. No UI):
/// one persistent entry per episode guid that ever transitioned to `.played`,
/// carrying enough metadata (episode/show title, feed, duration) to stay
/// enumerable after an unsubscribe or feed rotation. The two gaps of the
/// UserDefaults-only state. PERSON level: the log stores
/// person facts. Local transitions AND reconciled iCloud/gpodder positions
/// feed it (noteReconciled); the log FILE itself is not synced (localPosition
/// already is; each device derives the same facts). Rows of its own
/// (thousands of entries possible).
@MainActor
final class PodcastListenLog {
    /// Enrolled where it is built, so a change of account reaches the log
    /// at its moment (`followOwner`); built at start (`followAtStart`).
    static let shared = AccessFollowers.enrolled(PodcastListenLog(upNext: PlayQueue.shared))

    nonisolated struct Entry: Codable, Equatable {
        let guid: String
        var episodeTitle: String
        var showTitle: String
        var feedURL: String
        var duration: Double
        /// Epoch ms of the play-through (the position's own timestamp).
        var playedAt: Double
        /// Epoch ms of an explicit "mark unplayed". A tombstone: only a
        /// NEWER play-through flips it back (an old reconciled position
        /// must not resurrect "played").
        var unplayedAt: Double?
        /// `playedAt` is BOOKKEEPING, not an observed listen time.
        /// Set by the BULK passes (backfill/rescan), which only write down
        /// what the position store already knew. The entry keeps the fact
        /// "heard", but answers no honest WHEN. Optional in the stored shape;
        /// every writer sets it.
        var synthesizedAt: Bool?

        var isPlayed: Bool { unplayedAt.map { playedAt > $0 } ?? true }

        /// Does `playedAt` answer "when"? Only stamped transitions do.
        /// Dormancy ranking asks THIS, never `playedAt > 0`. An entry that
        /// does not say (an older stored shape) answers no honest when.
        var hasObservedTime: Bool { synthesizedAt == false }
    }

    /// guid → entry (dedup; the latest transition wins), read from the rows
    /// by the first caller: a log nobody read yet is not an empty one.
    var entries: [String: Entry] {
        loadIfNeeded()
        return stock
    }
    /// The entries as they are written here, without the read.
    private var stock: [String: Entry] = [:]
    private var loaded = false
    /// Whether the rows could not be read: the history then is unread, not
    /// empty (`ListenHistory.rowsUnread`).
    var rowsUnread: Bool { keeper.startReadFailed }
    /// Bulk passes (backfill/rescan) coalesce the per-hit file writes.
    private var suspendPersist = false
    /// The rows, one per guid, and their one write chain (`RowKeeper`); a
    /// witness hands in a database file of its own.
    private let keeper: RowKeeper<Entry>
    private let database: MaerDatabase
    /// The account signed in now; a witness hands in its own.
    let identity: () -> String?
    /// Hands the log to the account that holds the device's stock, like
    /// every family on the shelf, by the one hand-over of the logs
    /// (`ShelfLogOwner`): what was heard under another account rests there
    /// and comes back with it; nothing is deleted. A hand-over that could
    /// not happen holds; the notes taken meanwhile wait as data on the disk
    /// for the account they were heard under. A bulk pass (backfill,
    /// rescan) waits in memory only (`passes`), because it runs again at
    /// the next start anyway.
    let shelfOwner: ShelfLogOwner<Entry, HeldNote>
    typealias Resting = ShelfLogOwner<Entry, HeldNote>.Resting
    /// The bulk passes a held note names, by its id.
    private var passes: [UUID: @MainActor () -> Void] = [:]
    /// Waiting notes after their hand-over, written in chunks with a yield
    /// between them and one write at the end. A next hand-over writes
    /// what is left first, so no note lands under the account after.
    private var replayQueue: [HeldNote] = []

    /// What waits for a held hand-over: the call, as data.
    nonisolated enum HeldNote: Codable, Equatable, Sendable {
        case played(guid: String, episodeTitle: String, showTitle: String, feedURL: String,
                    duration: Double, playedAt: Double, synthesized: Bool)
        case unplayed(guid: String, at: Double)
        /// A bulk pass kept in memory (`passes`).
        case pass(UUID)
    }
    private var replaying: Task<Void, Never>?
    /// How many writes of the rows the notes asked for, for the witnesses.
    private(set) var rowWrites = 0
    nonisolated static let shelfFamily = "listen-log"

    /// The Up Next a played mark adopted from elsewhere takes its episode
    /// out of; none for a log built without one.
    private let upNext: PlayQueue?

    init(database: MaerDatabase = .shared, identity: @escaping () -> String? = { AccessFollowers.identity },
         upNext: PlayQueue? = nil) {
        self.database = database
        self.identity = identity
        self.upNext = upNext
        keeper = RowKeeper(database: database, table: .listenLog, label: "LISTENLOG", logsSaves: true)
        shelfOwner = ShelfLogOwner(family: Self.shelfFamily, label: "LISTENLOG", logger: .rss, one: "note",
                                   many: "notes", keeper: keeper, database: database)
        // Rows read after a failed start join the log by its own rule: a
        // tombstone yields only to a newer play (`adopted`), never "the run
        // wins", which would undo a tombstone nobody read.
        keeper.adopt = { [weak self] read in
            guard let self else { return }
            self.stock = Self.adopted(read: read, run: self.stock)
        }
        shelfOwner.entries = { [weak self] in self?.stock ?? [:] }
        shelfOwner.setEntries = { [weak self] in self?.stock = $0 }
        shelfOwner.loadIfNeeded = { [weak self] in self?.loadIfNeeded() }
        // The notes still queued go first, so they land under the account
        // they were heard under.
        shelfOwner.beforeHandOver = { [weak self] in self?.replayAllNow() }
        shelfOwner.release = { [weak self] notes in self?.queueReplay(notes) }
        // While released notes still wait in the queue, the disk keeps them.
        shelfOwner.mayKeepHold = { [weak self] in self?.replayQueue.isEmpty ?? true }
    }

    /// A held note, run now.
    private func run(_ note: HeldNote) {
        switch note {
        case let .played(guid, episodeTitle, showTitle, feedURL, duration, playedAt, synthesized):
            upsertPlayed(guid: guid, episodeTitle: episodeTitle, showTitle: showTitle, feedURL: feedURL,
                         duration: duration, playedAt: playedAt, synthesized: synthesized)
        case let .unplayed(guid, at):
            markUnplayed(guid: guid, at: at)
        case let .pass(id):
            if let pass = passes.removeValue(forKey: id) {
                pass()
            } else {
                Logger.rss.notice("LISTENLOG a bulk pass of an earlier process is not run here; it runs again at its next start")
            }
        }
    }

    // MARK: - Owner (the log follows the account like every family, `shelfOwner`)

    /// The notes released by a hand-over, written in chunks after it.
    private func queueReplay(_ notes: [HeldNote]) {
        replayQueue += notes
        guard replaying == nil else { return }
        replaying = Task { [weak self] in
            while self?.replayNextChunk() == true { await Task.yield() }
        }
    }

    /// One chunk of the waiting notes; false once none is left, after the
    /// one write of them all.
    private func replayNextChunk() -> Bool {
        guard !replayQueue.isEmpty else {
            replaying = nil
            persist()
            shelfOwner.keepHold()
            return false
        }
        replayNotes(min(200, replayQueue.count))
        return true
    }

    /// The notes still queued, written now: before a hand-over, so they
    /// land under the account they were heard under.
    private func replayAllNow() {
        guard !replayQueue.isEmpty else { return }
        replayNotes(replayQueue.count)
        persist()
        shelfOwner.keepHold()
    }

    private func replayNotes(_ count: Int) {
        let chunk = replayQueue.prefix(count)
        replayQueue.removeFirst(chunk.count)
        let outer = suspendPersist
        suspendPersist = true
        chunk.forEach(run)
        suspendPersist = outer
    }

    // MARK: - Recording (the ONE hook; threshold logic stays in
    // PodcastProgressStore.state. Reused, never copied)

    /// Record a LOCAL played-transition candidate: evaluates the CURRENT
    /// stored state via the existing threshold logic and upserts on `.played`.
    /// Cheap + idempotent. Callers may invoke it on every position write.
    /// `synthesized`: the caller is a BULK pass (backfill/rescan) that merely
    /// books what the position store already knew. The resulting timestamp
    /// dates the bookkeeping, not a listen.
    /// `written`: the entry the caller has just stored, so it is not read
    /// straight back.
    func noteIfPlayed(guid: String, duration: Double, episodeTitle: String,
                      showTitle: String, feedURL: String, synthesized: Bool = false,
                      written: [Double]? = nil) {
        let stored = written ?? ListeningStore.backup(guid)
        guard case .played = ProgressMark.state(stored: stored, currentDuration: duration,
                                                 tail: PlayedTail.seconds(forItemId: guid)) else { return }
        // Through ProgressMark, never .last: on a three-value entry .last is
        // the DURATION. The history booked playedAt = 3600 and rendered 1970.
        let ts = ProgressMark.timestamp(stored)
            ?? Date().timeIntervalSince1970 * 1000
        upsertPlayed(guid: guid, episodeTitle: episodeTitle, showTitle: showTitle,
                     feedURL: feedURL, duration: duration, playedAt: ts,
                     synthesized: synthesized)
    }

    /// Explicit "mark unplayed": tombstone the entry (kept, flagged). The
    /// history survives, and only a newer real play-through flips it back.
    /// `at` carries a remote transition's own timestamp (reconcile ordering).
    /// Over rows the start could not read, a guid this memory lacks gets a
    /// tombstone of its own, so the choice survives the adoption of the rows
    /// (it hides the entry until a newer play); with the rows read, a guid
    /// that never played has nothing to mark, and a line says so.
    func markUnplayed(guid: String, at ts: Double? = nil) {
        let stamp = ts ?? Date().timeIntervalSince1970 * 1000
        if shelfOwner.waits(.unplayed(guid: guid, at: stamp)) { return }
        loadIfNeeded()
        guard var entry = stock[guid] else {
            guard keeper.startReadFailed else {
                Logger.rss.notice("LISTENLOG mark unplayed: no entry, nothing played to mark")
                return
            }
            stock[guid] = Entry(guid: guid, episodeTitle: "", showTitle: "", feedURL: "", duration: 0,
                                playedAt: 0, unplayedAt: stamp, synthesizedAt: true)
            Logger.rss.notice("LISTENLOG mark unplayed over unread rows: tombstone kept for the adoption")
            persist()
            return
        }
        entry.unplayedAt = stamp
        stock[guid] = entry
        persist()
    }

    /// Person level: reconciled transitions.
    /// iCloud/gpodder-applied positions. Feed the log too; the log stores
    /// person FACTS, not device events. Metadata resolves via the subscribed
    /// shows; a guid whose show was never subscribed HERE gets a MINIMAL
    /// entry (empty titles, feed unknown). Deliberately kept rather than
    /// dropped, because later upserts enrich empty fields in place and the
    /// fact "heard" must not depend on this device's subscription history.
    /// The gpodder-scale entry point: after a fresh sign-in the whole
    /// action history arrives at once (thousands of guids). Same work as
    /// below, chunked with yields so the main actor breathes between
    /// chunks instead of standing for the entire history; that stand was
    /// a measured watchdog kill on the settings surface.
    /// `before`: each guid's entry as it was before the adoption (a missing
    /// key had none). Up Next is written once for the whole history.
    /// `holds` is asked before each part: once it says no, the history is of
    /// an account that was left, and neither the log nor Up Next takes more.
    func noteReconciled(batched guids: [String], before: [String: [Double]],
                        while holds: () -> Bool = { true }) async {
        var heard: [String] = []
        var index = 0
        while index < guids.count {
            guard holds() else {
                Logger.rss.notice("LISTENLOG history ended: the account it came for was left, noted=\(index) of=\(guids.count)")
                return
            }
            let end = min(index + 200, guids.count)
            heard += noteChunk(guids[index..<end], before: before)
            index = end
            await Task.yield()
        }
        if !heard.isEmpty { upNext?.markedPlayed(heard) }
    }

    /// `before`: each guid's entry as it was before the adoption (a missing
    /// key had none). Only an episode that became played leaves Up Next
    /// (`HeardElsewhere`).
    func noteReconciled(guids: some Sequence<String>, before: [String: [Double]]) {
        let heard = noteChunk(guids, before: before)
        if !heard.isEmpty { upNext?.markedPlayed(heard) }
    }

    /// The log's part of an adoption; answers the episodes that became played.
    /// One write for all of them.
    private func noteChunk(_ guids: some Sequence<String>, before: [String: [Double]]) -> [String] {
        let taken = entries
        let outer = suspendPersist
        suspendPersist = true
        defer {
            suspendPersist = outer
            if stock != taken { persist() }
        }
        var heard: [String] = []
        for guid in guids {
            let resolved = PodcastSubscriptions.shared.episode(guid: guid)
            let duration = resolved?.episode.duration ?? 0
            switch PodcastProgressStore.shared.state(guid: guid, duration: duration) {
            case .played:
                let was = HeardElsewhere.isPlayed(before[guid], duration: duration,
                                                  tail: PlayedTail.seconds(forItemId: guid))
                if HeardElsewhere.became(wasPlayed: was, isPlayed: true) { heard.append(guid) }
                noteIfPlayed(guid: guid, duration: duration,
                             episodeTitle: resolved?.episode.title ?? "",
                             showTitle: resolved?.show.title ?? "",
                             feedURL: resolved?.show.feedURL ?? "")
            case .unplayed:
                // A remote unplayed-tombstone ([0, ts]) must tombstone HERE
                // too. Otherwise devices diverge in the other direction.
                if let arr = ListeningStore.backup(guid),
                   arr.count >= 2, arr[0] <= 0 {
                    markUnplayed(guid: guid, at: arr[1])
                }
            case .inProgress:
                break
            }
        }
        return heard
    }

    /// Targeted re-scan of specific shows (Apple import: metadata is present
    /// there). The backfill body without the one-time flag.
    func rescan(shows: [PodcastShow]) {
        bulkPass { [weak self] in self?.noteAll(shows, stand: { ListeningStore.backup($0) }) }
    }

    /// A bulk pass (backfill, rescan): its notes coalesce into one write.
    /// While a hand-over is held the whole pass waits for it as one note,
    /// and `done` runs only once the pass ran.
    private func bulkPass(_ body: @escaping @MainActor () -> Void, done: (@MainActor () -> Void)? = nil) {
        let id = UUID()
        passes[id] = { [weak self] in self?.bulkPass(body, done: done) }
        if shelfOwner.waits(.pass(id)) { return }
        passes[id] = nil
        loadIfNeeded()
        let outer = suspendPersist
        suspendPersist = true
        body()
        suspendPersist = outer
        if !outer { persist() }
        done?()
    }

    /// Every played episode of `shows`, booked as the position store knows it.
    private func noteAll(_ shows: [PodcastShow], stand: (String) -> [Double]?) {
        for show in shows {
            for episode in show.episodes {
                noteIfPlayed(guid: episode.guid, duration: episode.duration,
                             episodeTitle: episode.title, showTitle: show.title,
                             feedURL: show.feedURL, synthesized: true, written: stand(episode.guid))
            }
        }
    }

    private func upsertPlayed(guid: String, episodeTitle: String, showTitle: String,
                              feedURL: String, duration: Double, playedAt: Double,
                              synthesized: Bool = false) {
        if shelfOwner.waits(.played(guid: guid, episodeTitle: episodeTitle, showTitle: showTitle, feedURL: feedURL,
                                    duration: duration, playedAt: playedAt, synthesized: synthesized)) { return }
        loadIfNeeded()
        if var existing = stock[guid] {
            // Latest transition wins; a tombstone yields only to a NEWER play.
            // Titles are no transition: a note that is not newer still fills
            // what an earlier note had to leave empty (a reconciled stand
            // whose episode was not in the stock yet). Before, the promise
            // "later upserts enrich empty fields" held only for a newer play.
            guard playedAt > existing.playedAt || existing.unplayedAt != nil else {
                let enriched = Self.enriched(existing, episodeTitle: episodeTitle, showTitle: showTitle,
                                             feedURL: feedURL)
                if enriched != existing {
                    stock[guid] = enriched
                    persist()
                }
                return
            }
            if let unplayedAt = existing.unplayedAt, playedAt <= unplayedAt { return }
            existing.playedAt = max(existing.playedAt, playedAt)
            existing.synthesizedAt = Self.synthesized(existing.synthesizedAt, then: synthesized)
            existing.episodeTitle = episodeTitle.isEmpty ? existing.episodeTitle : episodeTitle
            existing.showTitle = showTitle.isEmpty ? existing.showTitle : showTitle
            existing.feedURL = feedURL.isEmpty ? existing.feedURL : feedURL
            existing.duration = duration > 0 ? duration : existing.duration
            stock[guid] = existing
        } else {
            stock[guid] = Entry(guid: guid, episodeTitle: episodeTitle, showTitle: showTitle,
                                feedURL: feedURL, duration: duration, playedAt: playedAt,
                                unplayedAt: nil, synthesizedAt: synthesized)
        }
        persist()
    }

    // MARK: - Backfill (once): today's shows seed the log so the history of
    // the current subscriptions is not lost to a later unsubscribe.

    /// The flag is set only once the pass ran: while a hand-over is held the
    /// notes would wait in memory, and a kill before it would lose the
    /// backfill for good. Without the flag the next start runs it again.
    /// `stand`: the position store's entry for a guid; a witness hands in its own.
    func backfillIfNeeded(shows: [PodcastShow],
                          stand: @escaping (String) -> [Double]? = { ListeningStore.backup($0) }) {
        guard !AppStorageKeys.bool(AppStorageKeys.listenLogBackfilled) else { return }
        bulkPass({ [weak self] in self?.noteAll(shows, stand: stand) }) { [weak self] in
            AppStorageKeys.set(true, for: AppStorageKeys.listenLogBackfilled)
            Logger.rss.notice("listen log backfilled: \(self?.stock.count ?? 0) entries")
        }
    }

    // MARK: - Persistence

    /// The waiting notes written and the last handed-over write (tests).
    func awaitPendingWrites() async {
        await replaying?.value
        await keeper.awaitPendingWrites()
    }

    /// The rows, synchronously through the keeper (no async window here:
    /// the load is lazy-synchronous before every mutation). A read that
    /// failed as a whole leaves the log empty and the keeper holding every
    /// write until the rows are read and adopted.
    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        let started = Date()
        guard let rows = keeper.startNow() else { return }
        stock = rows
        healBookkeepingDates()
        let ms = Int(Date().timeIntervalSince(started) * 1000)
        Logger.rss.notice("LISTENLOG start: entries=\(rows.count) ms=\(ms)")
    }

    /// The eighth `.last` occurrence booked `playedAt = duration`. Seconds
    /// scale, rendered as 1970. The REAL moment is not lost: the position
    /// store still carries the entry's timestamp, so this is a read, not an
    /// invention. Runs at every load, in memory; a healed value is
    /// millisecond-scale and never matches the criterion again.
    private func healBookkeepingDates() {
        var healed = 0
        for (guid, entry) in stock {
            guard let corrected = Self.healedPlayedAt(
                current: entry.playedAt,
                stored: ListeningStore.backup(guid)) else { continue }
            var fixed = entry
            fixed.playedAt = corrected
            stock[guid] = fixed
            healed += 1
        }
        // What stays before 2000 is shown without a date; counted, so the
        // device says how many there are.
        let unhealed = stock.values.filter { $0.playedAt < Self.earliestPlausibleMs }.count
        let untitled = stock.values.filter { $0.episodeTitle.isEmpty }.count
        Logger.rss.notice("LISTENLOG dates healed=\(healed) before2000=\(unhealed) untitled=\(untitled) of=\(self.stock.count)")
        if healed > 0 { persist() }
    }

    /// The earliest moment a play can honestly carry, 2000-01-01 in
    /// milliseconds. Every real listen in this log is younger; a value below
    /// it is a wrong scale, never a date.
    nonisolated static let earliestPlausibleMs: Double = 946_684_800_000

    /// A duration is seconds (< 1e5 covers 27 hours), a real moment is
    /// milliseconds since 1970. A moment in SECONDS (a source that wrote the
    /// Unix time, measured as three entries shown as 1970 on the device) is
    /// the same moment times 1000. Anything else below 2000 takes the
    /// position store's own moment, when that is one. nil = leave it.
    nonisolated static func healedPlayedAt(current: Double, stored: [Double]?) -> Double? {
        guard current < earliestPlausibleMs else { return nil }
        if current >= 100_000, current * 1000 >= earliestPlausibleMs { return current * 1000 }
        guard let ts = ProgressMark.timestamp(stored), ts >= earliestPlausibleMs else { return nil }
        return ts
    }

    /// The moment a row shows, or nil when the entry has none that can be
    /// true: a date before 2000 is never shown, the row then says nothing
    /// about WHEN instead of "56 years ago".
    nonisolated static func shownDate(_ entry: Entry) -> Date? {
        guard entry.playedAt >= earliestPlausibleMs else { return nil }
        return Date(timeIntervalSince1970: entry.playedAt / 1000)
    }

    private func persist() {
        guard !suspendPersist else { return }
        rowWrites += 1
        // Only the entries that changed go to the rows, in order: each write
        // waits for the one before it and diffs against the log of the
        // write before. A lost write self-heals on the next transition (the
        // log is derived from localPosition state). The keeper takes the
        // log in its chain, reads first over rows the start could not read
        // and adopts them by the log's rule (`init`). No entry is removed
        // here (unplayed is a mark on it), so an empty snapshot is never
        // what this write means; rows leave in `leave` alone.
        keeper.write(emptying: .refused) { [weak self] in self?.stock }
    }

    /// The rows read after a failed start with what this run holds, by guid
    /// (`merged` where both hold one).
    nonisolated static func adopted(read: [String: Entry], run: [String: Entry]) -> [String: Entry] {
        read.merging(run) { fromRows, fromRun in merged(read: fromRows, run: fromRun) }
    }

    /// Whether a newer play leaves the entry synthesized: a stamped
    /// transition upgrades a synthesized one (never back), and an entry that
    /// does not say counts as synthesized, the side that claims no when.
    nonisolated static func synthesized(_ existing: Bool?, then synthesized: Bool) -> Bool {
        (existing ?? true) && synthesized
    }

    /// One guid held by the rows and by this run, by the log's own rule: the
    /// later play and the later tombstone both stand, so a tombstone yields
    /// only to a newer play (`isPlayed`), whichever side holds what. The
    /// side with the later play carries its stamp kind; an empty title or
    /// feed and a missing duration are filled from the other side.
    nonisolated static func merged(read: Entry, run: Entry) -> Entry {
        let (later, other) = run.playedAt >= read.playedAt ? (run, read) : (read, run)
        var out = later
        out.unplayedAt = [read.unplayedAt, run.unplayedAt].compactMap { $0 }.max()
        if out.episodeTitle.isEmpty { out.episodeTitle = other.episodeTitle }
        if out.showTitle.isEmpty { out.showTitle = other.showTitle }
        if out.feedURL.isEmpty { out.feedURL = other.feedURL }
        if out.duration <= 0 { out.duration = other.duration }
        return out
    }

    /// The chronological history (pure, tested). Tombstoned entries
    /// (marked unplayed, no newer play) are hidden, newest play first.
    /// MUST live outside #if DEBUG. It landed inside the test-seam
    /// block and broke the RELEASE archive (debug suites can never catch a
    /// DEBUG-gate hole; the release-compile gate now exists for exactly this).
    nonisolated static func historyList(_ entries: [String: Entry]) -> [Entry] {
        entries.values.filter(\.isPlayed).sorted { $0.playedAt > $1.playedAt }
    }

    /// The visible history of the loaded log. Entries without titles take
    /// them from the episode where it resolves now, without a new listen;
    /// what changed is written once.
    func history(resolve: (String) -> (episodeTitle: String, showTitle: String, feedURL: String)? = {
        PodcastSubscriptions.shared.episode(guid: $0).map { ($0.episode.title, $0.show.title, $0.show.feedURL) }
    }) -> [Entry] {
        loadIfNeeded()
        // Rows the start could not read are read again when the page opens.
        _ = keeper.readAgainNow()
        var filled = 0
        for (guid, entry) in stock where entry.episodeTitle.isEmpty || entry.showTitle.isEmpty {
            guard let found = resolve(guid) else { continue }
            let enriched = Self.enriched(entry, episodeTitle: found.episodeTitle, showTitle: found.showTitle,
                                         feedURL: found.feedURL)
            guard enriched != entry else { continue }
            stock[guid] = enriched
            filled += 1
        }
        if filled > 0 {
            persist()
            Logger.rss.notice("LISTENLOG enriched \(filled) entries without titles")
        }
        return Self.historyList(stock)
    }

    /// Empty fields take the given values; fields that hold a value keep it.
    nonisolated static func enriched(_ entry: Entry, episodeTitle: String, showTitle: String,
                                     feedURL: String) -> Entry {
        var out = entry
        if out.episodeTitle.isEmpty { out.episodeTitle = episodeTitle }
        if out.showTitle.isEmpty { out.showTitle = showTitle }
        if out.feedURL.isEmpty { out.feedURL = feedURL }
        return out
    }

    #if DEBUG
    /// Test seam: reset in-memory state (file untouched).
    func _resetForTest() { stock = [:]; loaded = true }
    #endif
}

/// The account calls come from the one hand-over of the logs (`ShelfLog`).
extension PodcastListenLog: ShelfLog {
    var followerName: String { "listen-log" }
}

extension PodcastListenLog: HeldLog {
    nonisolated static func isOfAudiobookshelf(_ id: String) -> Bool { ItemNamespace.isABSPodcast(id) }
    nonisolated static func moment(of row: Entry) -> Double { row.playedAt }

    func rowsNow() -> [String: Entry]? {
        loadIfNeeded()
        replayAllNow()
        return keeper.readAgainNow() ? entries : nil
    }

    func leave(_ rows: [String: Entry]) {
        let gone = rows.filter { entries[$0.key] == $0.value }
        guard !gone.isEmpty else { return }
        for id in gone.keys { stock[id] = nil }
        // The one removal of this log: the rows lie in `HeldHistory`.
        keeper.write(emptying: .allowed) { [weak self] in self?.stock }
    }

    func comeBack(_ rows: [String: Entry]) {
        let next = entries.merging(rows) { Self.merged(read: $0, run: $1) }
        guard next != stock else { return }
        stock = next
        persist()
    }

    func landedRows() -> [String: Entry]? { keeper.landedRows() }
}
