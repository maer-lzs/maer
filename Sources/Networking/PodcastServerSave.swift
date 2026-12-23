// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// "Download-on-play": when a feed-only episode of an ABS show is played
/// (streams from the original host as an `rss:` item), the server saves it after
/// ~30 s of listening. So it gains server-side progress (multi-client/web UI)
/// while playback started immediately. The local/iCloud progress is then
/// re-keyed onto the new server episode (handoff).
///
/// Best effort: if the handoff fails (no match/no permission), the episode is
/// still on the server and progress stays in sync across your own devices via
/// iCloud.
@MainActor
final class PodcastServerSave {
    static let shared = PodcastServerSave()
    private init() {}

    #if DEBUG
    /// Test seam: a save of a witness's own, with nothing handed over.
    static func witness() -> PodcastServerSave { PodcastServerSave() }
    #endif

    /// Like the toggle in the settings (`AppStorageKeys.podcastAutoSaveOnPlay`),
    /// here directly from UserDefaults. Default on.
    private var autoSave: Bool {
        AppStorageKeys.podcastAutoSaveOnPlayValue
    }

    /// The Audiobookshelf podcast source the saves go to, reached once.
    private var abs: ABSPodcastProvider { ABSPodcastProvider.shared }

    private struct Pending { let showId: String; let feed: FeedEpisode }
    private var pending: [String: Pending] = [:]   // rss-Item-ID → Info
    private var triggered: Set<String> = []
    /// The server episode of each feed episode handed over in this run.
    private var handedOver: [String: String] = [:]
    /// The last stand on its way to a server episode, after all before it.
    private(set) var following: Task<Void, Never>?
    /// Takes a write in place of the server (position, duration, finished),
    /// for a witness; nil in the app.
    var push: (@MainActor (_ itemId: String, _ position: Double, _ duration: Double, _ finished: Bool) async throws -> Void)?

    /// Register on tapping a feed-only episode (rss item, ABS show).
    func register(rssItemId: String, showId: String, feed: FeedEpisode) {
        pending[rssItemId] = Pending(showId: showId, feed: feed)
    }

    /// Called by the player on each tick. Triggers the server download once the
    /// registered episode has played ~30 s.
    func playbackTick(itemId: String?, currentTime: Double) {
        guard autoSave, let itemId, currentTime >= 30,
              !triggered.contains(itemId), let info = pending[itemId] else { return }
        triggered.insert(itemId)
        Task { await saveToServer(rssItemId: itemId, info: info) }
    }

    private func saveToServer(rssItemId: String, info: Pending) async {
        // The episodes that stood on the server before: none of them is the
        // one this download makes, whatever its title.
        let before = Set(abs.episodes(ofShow: info.showId).map(\.guid))
        if await abs.downloadEpisode(showId: info.showId, episode: info.feed) != nil { return }

        // Server downloads asynchronously. Poll until the episode appears, then handoff.
        let appeared = await Self.awaitedEpisode {
            await abs.refresh()
            return ABSPodcastProvider.serverEpisodeId(in: abs.episodes(ofShow: info.showId), title: info.feed.title,
                                                      publishedAt: info.feed.publishedAt, before: before)
        }
        guard let serverId = appeared else { return }
        await migrateProgress(from: rssItemId, to: serverId, duration: info.feed.duration)
        pending[rssItemId] = nil
    }

    /// The id under which the server holds the saved episode: asked twelve
    /// times, each after a pause; nil when it never appears, and that is said.
    static func awaitedEpisode(pause: () async -> Void = { try? await Task.sleep(nanoseconds: 5_000_000_000) },
                               lookUp: () async -> String?) async -> String? {
        for _ in 0..<12 {
            await pause()
            if let serverId = await lookUp() { return serverId }
        }
        Logger.library.notice("PODCAST server save: the episode did not appear on the server after twelve tries, the handover waits for the next pass")
        return nil
    }

    /// Move the local/iCloud progress of the rss episode onto the server episode
    /// and write it to the ABS server.
    func migrateProgress(from old: String, to new: String, duration: Double, account: AccountStamp? = nil) async {
        // The player goes on under the feed's id: what it writes from here
        // on goes to the server episode too (`standWritten`).
        handedOver[old] = new
        guard let arr = ListeningStore.backup(old), arr.count >= 2 else { return }
        let toPush = Self.moveStand(from: old, to: new)
        PodcastCloudSync.shared.reconcile()

        if let toPush {
            await send(toPush[0], duration: duration, to: new)
        } else {
            Logger.library.notice("SERVERSAVE the server episode holds a newer stand, nothing pushed for \(LogId.of(new), privacy: .public)")
        }
        await abs.refreshProgress()
        PodcastProgressStore.shared.reload()
    }

    /// Called by the player after every write of its stand (every half minute
    /// while it plays, and at a jump, a pause, a stop and the end). An
    /// episode handed over goes on under its feed's id, so the sound is never
    /// interrupted; its server episode takes each later stand, one after the
    /// other in the order they were written.
    func standWritten(itemId: String, duration: Double) {
        guard let serverId = handedOver[itemId], let stand = ListeningStore.backup(itemId), stand.count >= 2 else { return }
        let before = following
        following = Task { [weak self] in
            await before?.value // may be nil: the first stand waits for none
            await self?.follow(stand, duration: duration, to: serverId)
        }
    }

    /// The server episode takes the stand unless it holds a newer one, on the
    /// device first and then on its server. The feed's id keeps its own: the
    /// player that runs, and a restart of the app, resume there.
    private func follow(_ stand: [Double], duration: Double, to new: String) async {
        let held = ListeningStore.backup(new)
        guard ListeningStore.newer(stand, held) == stand else {
            Logger.library.notice("SERVERSAVE the server episode holds a newer stand, nothing pushed for \(LogId.of(new), privacy: .public)")
            return
        }
        guard stand != held else { return }
        ListeningStore.record(new, position: stand[0], duration: duration, atMs: stand[1])
        await send(stand[0], duration: duration, to: new)
    }

    /// Writes one stand to the server; one it did not take waits in the
    /// queue, which asks the server before it sends.
    private func send(_ position: Double, duration: Double, to new: String) async {
        let dur = duration > 0 ? duration : 0
        let finished = ProgressMark.reachedEnd(position: position, duration: dur)
        do {
            if let push {
                try await push(new, position, dur, finished)
            } else {
                try await abs.updateProgress(itemId: new, currentTime: position, duration: dur, isFinished: finished)
            }
        } catch {
            Logger.library.error("SERVERSAVE progress push failed for \(LogId.of(new), privacy: .public): \(FailureReason.of(error), privacy: .public)")
            _ = await SyncQueue.shared.enqueue(itemId: new, currentTime: position, duration: dur, isFinished: finished, after: error)
        }
    }

    /// The re-key of one stand: it MOVES and does not paint over whatever the
    /// target holds (`ListeningStore.move` keeps the newer of the two).
    /// Returns the stand the server gets: the arriving one when it won, nil
    /// when the server-side twin held a newer one, since that came from the
    /// server or goes there over the normal queued path. Pushing the arriving
    /// stand regardless wrote the older position over the newer one on the
    /// server, the overwrite the move keeps out locally.
    static func moveStand(from old: String, to new: String,
                          in defaults: UserDefaults = AppStorageKeys.store) -> [Double]? {
        guard let arriving = ListeningStore.backup(old, in: defaults), arriving.count >= 2 else { return nil }
        ListeningStore.move(from: old, to: new, in: defaults)
        guard let winner = ListeningStore.backup(new, in: defaults), winner == arriving else { return nil }
        return winner
    }
}
