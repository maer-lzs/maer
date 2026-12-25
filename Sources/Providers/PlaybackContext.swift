// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Combine
import OSLog

/// The CONTEXT rest of a collection start (shuffle, album, playlist, "play
/// all") — deliberately NOT the queue. The one queue used to hold two
/// things with opposite lifetimes: the user's ORDERS (survive everything)
/// and this rest (dies with the next start). A shuffle start therefore
/// threw the hand-placed orders away, and hours-old music won against the
/// next episode. Now: orders are `PlayQueue`, the rest lives here.
///
/// Lifetime rules (the decided invariants):
/// - a new user start REPLACES the context (collection start) or CLEARS it
///   (single-item start); never the orders;
/// - what starts or finishes leaves the context, like the queue;
/// - it survives an app restart WITH the running title (whoever leaves an
///   album overnight expects its rest in the morning).
@MainActor
final class PlaybackContext: ObservableObject {
    static let shared = PlaybackContext(persists: true, database: MaerDatabase.shared)

    @Published private(set) var ids: [String] = []
    /// What the rest continues FROM ("Weiter aus …" names its source).
    @Published private(set) var sourceTitle: String?
    /// The rest's order before it was mixed; nil while it runs in order.
    /// Held in memory only: a new start, an empty rest or a restart is in
    /// order again.
    @Published private(set) var orderBeforeShuffle: [String]?
    var isShuffled: Bool { orderBeforeShuffle != nil }
    /// The whole list a start handed over, its first title included, for
    /// repeat to start it again (`RepeatRule`). It stays when the rest has
    /// run out; a single start or a new collection replaces it.
    private(set) var whole: [String] = []
    /// The songs "back" left that wait in Up Next and are still songs of
    /// this collection: the hop to one keeps the rest.
    private(set) var leftByBack: Set<String> = []

    /// The entries that left the rest in this process: the songs of an album
    /// drawn as one entry stand in `whole` only as that album.
    private var played: Set<String> = []

    /// "Back" left a song, and it waits in Up Next. A song a person put
    /// there is none of the collection and is not noted.
    func noteLeftByBack(_ id: String) {
        guard whole.contains(id) || played.contains(id), leftByBack.insert(id).inserted else { return }
        save()
    }

    /// The song left Up Next: it plays, or it was heard.
    func leftUpNext(_ id: String) {
        guard leftByBack.remove(id) != nil else { return }
        save()
    }

    /// The context lives as ONE row (`context` in `playback_context`): it
    /// is one struct, replaced whole on every change.
    nonisolated static let rowKey = "context"
    /// One versioned struct, the row's payload.
    nonisolated struct Stored: Codable, Equatable, Sendable {
        var version: Int
        var sourceTitle: String?
        var ids: [String]
        /// Absent in a row of a build before repeat.
        var whole: [String]?
        /// Absent while no song left by "back" waits, and in a row of a
        /// build that did not note it.
        var leftByBack: [String]?
    }

    /// A collection start hands over its rest and the whole list.
    func replace(ids newIds: [String], source: String?, whole newWhole: [String]) {
        whole = newWhole.filter { PlayQueue.canHold($0) }
        replace(ids: newIds, source: source)
    }

    /// `shared` persists to the row; test instances stay in memory and
    /// touch neither disk nor database.
    private let persists: Bool
    private let keeper: RowKeeper<Stored>?
    /// Whether the start missed the row (`RowChain.startIncomplete`).
    var startIncomplete: Bool { keeper?.startIncomplete == true }

    init(persists: Bool = false, database: MaerDatabase? = nil) {
        self.persists = persists
        self.keeper = persists ? database.map { RowKeeper(database: $0, table: .playbackContext, label: "CONTEXT") } : nil
        if persists { load() }
    }

    /// The row; a failed read starts empty with the base unknown.
    private func load() {
        guard let keeper else {
            Logger.library.error("CONTEXT start: persisting without a database, nothing loads")
            return
        }
        let loaded = keeper.startNow()?[Self.rowKey]
        ids = loaded?.ids ?? []
        sourceTitle = loaded?.sourceTitle
        whole = loaded?.whole ?? []
        leftByBack = Set(loaded?.leftByBack ?? [])
        // One row: a context this run wrote is the newer word over the row
        // read after a failed start, so nothing of that row goes into memory.
        // An empty memory writes only through `replace`, a start that hands
        // over a whole new context: `clear`, `remove` and `rekey` write
        // nothing over a row they did not read.
        keeper.adopt = { _ in }
        Logger.library.notice("CONTEXT start: entries=\(self.ids.count)")
    }

    var isEmpty: Bool { ids.isEmpty }

    /// The rest a person sees and the advance may start: a song of a context
    /// started under another music server waits, unseen, until its server
    /// is back (`MusicServerStampBook`); a test context has no device
    /// register.
    var shownIds: [String] {
        persists ? MusicServerStampBook.shown(ids, kind: .context) : ids
    }

    /// A collection start hands over its rest. Radio never queues anywhere
    /// (play only replaces the active playback), and a routine's rule is
    /// never anything to play: same rule as the queue (`PlayQueue.canHold`).
    func replace(ids newIds: [String], source: String?) {
        orderBeforeShuffle = nil
        (leftByBack, played) = ([], [])
        ids = newIds.filter { PlayQueue.canHold($0) }
        sourceTitle = ids.isEmpty ? nil : source
        if persists { MusicServerStampBook.stamp(ids + whole, kind: .context) }
        save()
    }

    /// A single-item user start: the old context dies, nothing replaces it
    /// (the medium's own continuation is cascade step 3, not a context).
    func clear() {
        orderBeforeShuffle = nil
        played = []
        guard !ids.isEmpty || sourceTitle != nil || !whole.isEmpty || !leftByBack.isEmpty else { return }
        leftByBack = []
        ids = []
        sourceTitle = nil
        whole = []
        save()
    }

    /// Mixes the rest, or puts it back in the order it had before
    /// (`MediaShuffle.backInOrder`). The car's shuffle button.
    func setShuffled(_ on: Bool) {
        var generator = SystemRandomNumberGenerator()
        setShuffled(on, using: &generator)
    }

    /// The seam with an injected generator, for a witness.
    func setShuffled(_ on: Bool, using generator: inout some RandomNumberGenerator) {
        if on {
            guard orderBeforeShuffle == nil, ids.count > 1 else { return }
            orderBeforeShuffle = ids
            ids = MediaShuffle.shuffled(ids, using: &generator)
        } else {
            guard let before = orderBeforeShuffle else { return }
            orderBeforeShuffle = nil
            ids = MediaShuffle.backInOrder(now: ids, before: before)
        }
        save()
    }

    /// Every entry in the form the server answers to (`NavidromeRekey`);
    /// returns how many entries changed. Saved only when something did.
    /// Nil while the start could not read the row: the row may hold the
    /// old ids this memory lacks, so the move waits for a start that reads.
    @discardableResult
    func rekey(_ map: (String) -> String) -> Int? {
        if keeper?.startReadFailed == true { return nil }
        let changed = NavidromeRekey.changedCount(ids, map)
        let rekeyed = NavidromeRekey.rekeyed(ids, map)
        let rekeyedWhole = NavidromeRekey.rekeyed(whole, map)
        let rekeyedLeft = Set(leftByBack.map(map))
        played = Set(played.map(map))
        guard rekeyed != ids || rekeyedWhole != whole || rekeyedLeft != leftByBack else { return 0 }
        ids = rekeyed
        // The order before a shuffle and the whole list name the same entries.
        orderBeforeShuffle = orderBeforeShuffle.map { NavidromeRekey.rekeyed($0, map) }
        whole = rekeyedWhole
        leftByBack = rekeyedLeft
        save()
        return changed
    }

    /// Started or finished flies out: the context never re-offers what
    /// already ran.
    func remove(_ id: String) {
        guard ids.contains(id) else { return }
        played.insert(id)
        ids.removeAll { $0 == id }
        if ids.isEmpty {
            sourceTitle = nil
            orderBeforeShuffle = nil
        }
        save()
    }

    /// An entry becomes the entries it holds, at its place (a drawn album
    /// becomes its songs once its answer is in). An entry that left
    /// already (started, or a new start replaced the context) stays gone,
    /// and an entry without parts stays itself; returns whether it was
    /// there.
    @discardableResult
    func expand(_ id: String, into parts: [String]) -> Bool {
        guard let at = ids.firstIndex(of: id) else { return false }
        let fresh = parts.filter { PlayQueue.canHold($0) }
        guard !fresh.isEmpty, fresh != [id] else { return true }
        ids.replaceSubrange(at...at, with: fresh)
        // The order before a shuffle holds the parts at the entry's place.
        if let before = orderBeforeShuffle, let place = before.firstIndex(of: id) {
            orderBeforeShuffle?.replaceSubrange(place...place, with: fresh)
        }
        save()
        return true
    }

    /// Waits for every queued write of the row (tests, teardown).
    func awaitPendingWrites() async {
        await keeper?.awaitPendingWrites()
    }

    /// The row gets the whole struct; the keeper writes the diff and logs a
    /// failure, the context lives on in memory and is rebuilt by the next
    /// collection start.
    private func save() {
        guard persists else { return }
        keeper?.write(emptying: .refused) { [weak self] in
            self.map { [Self.rowKey: Stored(version: 1, sourceTitle: $0.sourceTitle, ids: $0.ids,
                                            whole: $0.whole.isEmpty ? nil : $0.whole,
                                            leftByBack: $0.leftByBack.isEmpty ? nil : $0.leftByBack.sorted())] }
        }
    }
}

/// The pure advance rule at a title's end: ORDERS first (cross-media, the
/// explicitly built evening plan), then the CONTEXT of what was running,
/// then the caller falls back to the medium's own continuation (binge,
/// next-in-series). One rule for the jump AND for the "what plays next"
/// line, because a second derivation could diverge, and what the line names must
/// be what actually plays.
nonisolated enum PlaybackAdvance {
    enum Origin: Equatable { case order, context, work, binge, series }

    static func next(queueIds: [String], contextIds: [String],
                     isPlayable: (String) -> Bool,
                     resolves: (String) -> Bool) -> (id: String, origin: Origin)? {
        if let id = QueueContinuation.nextPlayable(ids: queueIds,
                                                  isPlayable: isPlayable,
                                                  resolves: resolves) {
            return (id, .order)
        }
        if let id = QueueContinuation.nextPlayable(ids: contextIds,
                                                  isPlayable: isPlayable,
                                                  resolves: resolves) {
            return (id, .context)
        }
        return nil
    }

    /// The WHOLE cascade including stage 3, as one rule: orders, context,
    /// then the medium's own continuation (a Musopen movement the next of
    /// its work, podcasts binge and never fall through to series; books ask
    /// the series only with the setting on).
    /// The jump at a title's end and the what-plays-next line both call
    /// THIS, so what the line names is what actually plays; an empty
    /// answer means nothing plays, never an invented continuation.
    static func resolveNext(after finishedId: String,
                            queueIds: [String], contextIds: [String],
                            isPlayable: (String) -> Bool,
                            resolves: (String) -> Bool,
                            isPodcast: (String) -> Bool,
                            bingeNext: (String) -> String?,
                            workNext: (String) -> String? = { _ in nil },
                            seriesEnabled: Bool,
                            seriesNext: (String) -> String?) -> (id: String, origin: Origin)? {
        if let hit = next(queueIds: queueIds, contextIds: contextIds,
                          isPlayable: isPlayable, resolves: resolves) {
            return hit
        }
        // A Musopen movement goes on to the next of its work.
        if let id = workNext(finishedId) { return (id, .work) }
        if isPodcast(finishedId) {
            return bingeNext(finishedId).map { ($0, .binge) }
        }
        guard seriesEnabled else { return nil }
        return seriesNext(finishedId).map { ($0, .series) }
    }
}
