// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI
// `@preconcurrency`: Combine's `ObservableObjectPublisher` is not `Sendable`;
// the explicit `nonisolated let objectWillChange` (needed because the project's
// MainActor default breaks @Published synthesis) would otherwise warn. Apple
// framework, so the pre-concurrency import is the sanctioned suppression.
@preconcurrency import Combine

/// Reactive access to the local podcast progress. Needed because
/// `localPosition` lives in UserDefaults (no @Published). Without this store a
/// "mark as played" would not update the list immediately.
@MainActor
final class PodcastProgressStore: ObservableObject {
    static let shared = PodcastProgressStore()
    // Explicit publisher instead of @Published: under the project default
    // `MainActor` the synthesized ObservableObject conformance from a @Published
    // property fails. We send the change ourselves.
    nonisolated let objectWillChange = ObservableObjectPublisher()
    /// Counts progress changes. Used as a `.task` id to recompute the podcast
    /// sections deliberately (instead of on every body eval).
    private(set) var changeToken = 0

    /// A changed "counts as played" tail (here or adopted from another
    /// device) changes every derived state without a new mark.
    private var tailObserver: NSObjectProtocol?

    private init() {
        tailObserver = NotificationCenter.default.addObserver(
            forName: PlayedTail.didChange, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reload() }
            }
    }

    func state(for item: LibraryItem) -> EpisodePlayState {
        state(guid: item.id, duration: item.media?.duration ?? 0)
    }

    /// Position marker meaning "played" for episodes WITHOUT a known duration
    /// (feeds without itunes:duration). 30 days in seconds. Far beyond any real
    /// episode/audiobook, and small enough for the Int conversions in the
    /// gpodder push. Without it, "mark as played" was a silent no-op for
    /// duration-less episodes (state() could never reach `time >= duration - 1`).
    /// One truth, in `ProgressMark`. This is only the familiar name.
    nonisolated static var playedSentinel: Double { ProgressMark.playedSentinel }

    /// State directly from guid + duration. Without building a `LibraryItem`
    /// (so the podcast sections compute over thousands of episodes without overhead).
    /// `tail` nil is the person's own; 0 asks for the true end.
    func state(guid: String, duration: Double, tail: Double? = nil,
               defaults: UserDefaults = AppStorageKeys.store) -> EpisodePlayState {
        let stored = ListeningStore.backup(guid, in: defaults)
        return ProgressMark.state(stored: stored, currentDuration: duration,
                                  tail: tail ?? PlayedTail.seconds(forItemId: guid, defaults: defaults))
    }

    /// "Played" writes the position to the end; "unplayed" writes a `[0, now]`
    /// tombstone instead of deleting the key. A deleted key loses against the
    /// old iCloud value on the next reconcile (newest-timestamp merge) and the
    /// episode would flip back to played. The fresh zero wins and propagates.
    /// Returns the entry it wrote, so a caller that books the change
    /// elsewhere does not read it straight back (a read right after a write
    /// is the expensive one on a large defaults domain).
    @discardableResult
    func setPlayed(_ item: LibraryItem, _ played: Bool, server: ABSPodcastProvider = .shared,
                   defaults: UserDefaults = AppStorageKeys.store) -> [Double] {
        // Past what the row shows: the episode's stands under both of its
        // ids and the place its server holds (`podcastPlayState`).
        let seenMs = server.equivalentIds(item.id)
            .flatMap { [PlaybackClaimSync.shared.seenStampMs($0), ProgressMark.timestamp(ListeningStore.storedEntry($0, in: defaults)),
                        server.episodeProgress[$0]?.lastUpdate] }
            .compactMap { $0 }.max()
        let nowMs = SyncRules.hybridStamp(nowMs: Date().timeIntervalSince1970 * 1000, seenMs: seenMs)
        let person = StandPerson.now(for: item.id, in: defaults)
        let entry: [Double]
        if played {
            // With a known duration write the real end; without one the sentinel.
            // Previously the else branch wrote the UNPLAYED tombstone for
            // duration-less episodes, making "mark as played" a silent no-op.
            // The duration travels along as the THIRD value: it is the
            // reference the check uses later (outward, the real end position
            // still goes out unchanged).
            // The freshest KNOWN length: after a playback the player has
            // written the real asset length into the store, while the passed
            // item may still carry the feed's claim.
            let duration = PodcastSubscriptions.shared.episodeDuration(guid: item.id)
                ?? item.media?.duration ?? 0
            let position = duration > 0 ? duration : Self.playedSentinel
            entry = ProgressMark.entry(position: position, duration: duration, nowMs: nowMs, person: person)
        } else {
            // The unplayed tombstone goes through the one entry builder too.
            // The fence's proof run flushed this literal out as the second
            // writer its line-window predecessor had missed.
            entry = ProgressMark.entry(position: 0, duration: 0, nowMs: nowMs, person: person)
        }
        ListeningStore.storeMark(item.id, entry: entry, epoch: nil, in: defaults)
        reload(by: "podcast mark")
        return entry
    }

    /// After an external write of `localPosition` (e.g. Apple import), have all
    /// observing rows re-evaluate. Every caller is an EVENT (finish, cloud or
    /// server adoption, import), so the listening revision moves with it.
    func reload(by occasion: String = "podcast store reload") {
        changeToken += 1
        objectWillChange.send()
        ListeningRevision.shared.bump(occasion)
    }
}

/// Played state unified (reconciliation): `localPosition` already mirrors
/// local+iCloud (after `PodcastCloudSync.reconcile`); for `abspod:` also include
/// the ABS server state. The newer timestamp wins.
@MainActor
func podcastPlayState(for item: LibraryItem, tail: Double? = nil, server: ABSPodcastProvider = .shared,
                      defaults: UserDefaults = AppStorageKeys.store) -> EpisodePlayState {
    let duration = item.media?.duration ?? 0
    // Equivalent ids of both sources (self + bridge via the feed guid) so the
    // imported rss: history is visible on the ABS copy too.
    let ids = server.equivalentIds(item.id)

    // Newest local state across all bridge ids.
    let newest = ProgressMark.newestStand(among: ids) { ListeningStore.backup($0, in: defaults) }
    let bestGuid = newest?.id
    let bestTs = newest?.at ?? -1

    // Include the server state of the abspod: copy (newer timestamp wins).
    if let absId = ids.first(where: ItemNamespace.isABSPodcast) {
        let absTs = server.episodeProgress[absId]?.lastUpdate ?? -1
        if absTs > bestTs {
            return server.state(forEpisodeId: absId, duration: duration, tail: tail)
        }
    }
    guard let bestGuid else { return .unplayed }
    return PodcastProgressStore.shared.state(guid: bestGuid, duration: duration, tail: tail, defaults: defaults)
}

/// Does a deliberate Play on this episode start from the beginning? Only at
/// the TRUE end (or the server's finished flag), the same question
/// `PlayerCoordinator.isFinishedAtOpen` asks. The played state a row SHOWS
/// counts the person's tail as well, and asking that here restarted an
/// episode a minute before its end at 0 and sent the 0 to every device.
/// Within the tail a Play resumes where the episode stands.
@MainActor
func podcastRestartsOnPlay(_ item: LibraryItem) -> Bool {
    podcastPlayState(for: item, tail: 0) == .played
}

/// The played toggle of an episode: the same true-end question as
/// `podcastRestartsOnPlay`, so within the tail the toggle marks played.
@MainActor
func podcastMarkGesture(_ item: LibraryItem) -> ProgressMark.MarkGesture {
    ProgressMark.markGesture(atTrueEnd: podcastRestartsOnPlay(item))
}

/// "Mark played/unplayed": always set locally (→ iCloud propagates it) and for
/// ABS additionally on the server; then push to iCloud immediately.
/// - Parameter syncCloud: bulk callers (mark all) pass false and run ONE full
///   reconcile afterwards instead of one merge per episode.
/// - Parameter marksServer: false for one of many, whose act tells the player
///   and the server of all of them together.
/// - Parameter router: where the server copy of the episode is asked for;
///   a witness passes its own.
@MainActor
func podcastSetPlayed(_ item: LibraryItem, _ played: Bool, syncCloud: Bool = true, marksServer: Bool = true,
                      router: ItemRouter = .live) {
    let (log, server) = (PodcastListenLog.shared, ABSPodcastProvider.shared)
    let written = PodcastProgressStore.shared.setPlayed(item, played, server: server)
    // Listen log (show-independent history): played → upsert via the ONE
    // threshold evaluation; unplayed → tombstone (survives reconciles).
    if played {
        log.noteIfPlayed(
            guid: item.id, duration: item.media?.duration ?? 0,
            episodeTitle: item.title, showTitle: item.author ?? "",
            feedURL: PodcastSubscriptions.shared.feedURL(forEpisodeId: item.id) ?? "",
            written: written)
    } else {
        log.markUnplayed(guid: item.id, at: written[1])
    }
    // Invariant "heard = flies out": marking an episode played drops it (and its
    // rss/abspod twin) from the global Up-Next queue. Covers the episode menu,
    // swipe action, detail page and "mark all". They all route through here.
    if played { PlayQueue.shared.markedPlayed(item.id) }
    // … and the SAME place owes the player its consequence.
    if played, marksServer { podcastLeavesThePlayer([item]) }
    // Mirror on the server too: the abspod: copy is self (abspod item) or the
    // server episode bridged via the feed guid (rss item).
    if marksServer { podcastMarkOnServer([item], played, router: router, server: server) }
    // Targeted single-id merge. The full reconcile enumerates ALL UserDefaults
    // keys and is far too expensive per episode (see bulk callers).
    if syncCloud { PodcastCloudSync.shared.reconcile(changedId: item.id) }
}

/// Marking the RUNNING episode as heard is as if it had ended: it stops and
/// auto-continue advances. `markPlayedAndAdvance` does nothing for an episode
/// that is not the player's, so no surface asks first.
@MainActor
private func podcastLeavesThePlayer(_ items: [LibraryItem]) {
    let player = AppSession.shared.playerCoordinator
    for item in items { player.markPlayedAndAdvance(itemId: item.id) }
}

/// Hands the marks of one act to the server that holds the episodes, which
/// queues what gets no answer, for many episodes in one write. Nil when no
/// server is owed one. While the episodes of a show are not read, the one
/// marked stands for the one the server holds; signed out, nothing is owed:
/// the queue would reach the next server.
@MainActor
@discardableResult
func podcastMarkOnServer(_ items: [LibraryItem], _ played: Bool, router: ItemRouter = .live,
                         server: ABSPodcastProvider = .shared) -> Task<Void, Never>? {
    let allRead = server.showsReadWhole && server.unreadFeedKeys.isEmpty
    let held = items.compactMap { item -> LibraryItem? in
        let absId = ItemNamespace.isABSPodcast(item.id) ? item.id : server.bridgedABSId(forRSS: item.id)
        guard let absId else { return nil }
        return router.item(absId) ?? (absId == item.id && !allRead ? item : nil)
    }
    guard let first = held.first else { return nil }
    return Task {
        if held.count == 1 { await server.setPlayed(first, played) } else { await server.setPlayed(held, played) }
    }
}

/// Marks many episodes in one go: the clears of the import marks are written
/// once at the end, the server gets all of them in one act, and iCloud takes
/// one pass over all of them instead of a write per episode. The player
/// is told once all are marked: it asks what follows, and an episode not
/// marked yet would open and take its mark back.
@MainActor
func podcastSetAllPlayed(_ items: [LibraryItem], _ played: Bool) {
    ForeignMarks.clearingTogether {
        for item in items { podcastSetPlayed(item, played, syncCloud: false, marksServer: false) }
    }
    if played { podcastLeavesThePlayer(items) }
    podcastMarkOnServer(items, played)
    PodcastCloudSync.shared.reconcile()
}
