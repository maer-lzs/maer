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
    var push: (@MainActor (_ itemId: String, _ position: Double, _ duration: Double, _ finished: Bool) async throws -> Void)?
    func standWritten(itemId: String, duration: Double) {}
    /// The last stand on its way to a server episode, after all before it.
    private(set) var following: Task<Void, Never>?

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
    /// and write it once to the ABS server.
    func migrateProgress(from old: String, to new: String, duration: Double) async {
        guard let arr = ListeningStore.backup(old), arr.count >= 2 else { return }
        let toPush = Self.moveStand(from: old, to: new)
        PodcastCloudSync.shared.reconcile()

        if let toPush {
            let position = toPush[0]
            let dur = duration > 0 ? duration : 0
            do {
                if let push { try await push(new, position, dur, ProgressMark.reachedEnd(position: position, duration: dur)) } else { try await abs.updateProgress(
                    itemId: new, currentTime: position, duration: dur,
                    isFinished: ProgressMark.reachedEnd(position: position, duration: dur)
                ) }
            } catch {
                // The one push site that failed in SILENCE. The state itself is
                // safe: local and iCloud already hold it (the move above), and
                // the next playback event pushes it again over the normal,
                // queued path. What must not happen is a failure without a
                // trace, so the reason is findable when the server lags.
                Logger.library.error("SERVERSAVE progress push failed for \(new, privacy: .public): \(FailureReason.of(error), privacy: .public)")
            }
        } else {
            Logger.library.notice("SERVERSAVE the server episode holds a newer stand, nothing pushed for \(new, privacy: .public)")
        }
        await abs.refreshProgress()
        PodcastProgressStore.shared.reload()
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
