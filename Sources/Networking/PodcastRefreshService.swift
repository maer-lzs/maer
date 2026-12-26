// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import BackgroundTasks
import OSLog
import UserNotifications

/// Background refresh of the podcast sources: fetches feeds + gpodder/ABS sync,
/// notifies about new episodes and triggers auto-download. Registered in
/// `AppDelegate` at launch, (re)scheduled when moving to the background.
@MainActor
enum PodcastRefreshService {
    static let taskId = "fm.maer.app.podcastRefresh"
    private static let lastSeenKey = "podcastLastSeenPub"

    // MARK: - BGTask

    /// Register the handler. MUST run before app launch finishes (AppDelegate).
    static func registerBackgroundTask() {
        // iOS invokes this handler on the BGTaskScheduler queue. Under the
        // project's MainActor default the closure inherited main isolation and
        // the Swift 6 isolation check trapped (EXC_BREAKPOINT) on EVERY
        // background launch. The nightly refresh never actually ran.
        // `@Sendable` makes the closure nonisolated (same contract as the
        // MediaPlayer artwork handler); the work hops to the main actor
        // explicitly, expiration semantics unchanged.
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskId, using: nil) { @Sendable task in
            let bg = task as? BGAppRefreshTask
            // The reference is not Sendable, and the header of `BGTask` says
            // nothing about threads. unsafe because it is used once, by
            // `complete`, which `launchWork` calls on the main actor.
            nonisolated(unsafe) let bgTask = bg
            let work = launchWork(
                run: handlerWork(run: { await run() }, schedule: { schedule() }),
                complete: { success in bgTask?.setTaskCompleted(success: success) })
            bg?.expirationHandler = { @Sendable in work.cancel() }
        }
    }

    /// The work of one background launch: first the plan of the next
    /// launch, then the refresh. A run that does not come back (iOS ended
    /// the launch, the work hangs) planned nothing before, and the nightly
    /// refresh stopped until the app came to the foreground. Pure.
    nonisolated static func handlerWork(run: @escaping @MainActor () async -> Void,
                                        schedule: @escaping @MainActor () -> Void) -> @MainActor () async -> Void {
        {
            schedule()
            await run()
        }
    }

    /// Callable from ANY executor. The scheduler queue in
    /// production, a background task in the test. And hops the refresh work to
    /// the main actor. Always completes (also after a cancel: the work inside
    /// responds cooperatively, the task itself must still report).
    nonisolated static func launchWork(
        run: @escaping @MainActor () async -> Void,
        complete: @escaping @Sendable (Bool) -> Void
    ) -> Task<Void, Never> {
        Task { @MainActor in
            await run()
            complete(true)
        }
    }

    /// Request the next background refresh (at earliest in ~4 h; iOS ultimately
    /// decides the timing itself).
    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: taskId)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 4 * 3600)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // No UI: background scheduling is best-effort (the next foreground
            // run re-schedules). But the failure must not be silent (rule 3).
            Logger.rss.error("BG refresh scheduling failed: \(FailureReason.of(error), privacy: .public)")
        }
    }

    // MARK: - The run

    /// Refresh all podcast sources, report new episodes, auto-download.
    static func run() async {
        await PodcastSubscriptions.shared.refreshAll()
        await GPodderSync.shared.reconcile()
        if AppStorageKeys.absPodcastsActive { await ABSPodcastProvider.shared.refresh() }
        let shows = dedupedShows()
        await notifyNewEpisodes(shows)
        await PodcastAutoDownload.run(shows: shows)
    }

    /// Cross-source show list, each show once, by the rule of the podcast
    /// home view.
    private static func dedupedShows() -> [PodcastShow] { PodcastShowSources.active() }

    // MARK: - New-episode notification

    /// What a feed held at the last run: its newest date and the episodes
    /// it carried.
    nonisolated struct Seen: Codable, Equatable, Sendable {
        var newest: Double
        var guids: Set<String>
    }

    /// The episodes of a run that are new against what was seen; none at
    /// the first contact. New is what the feed did not carry at the last
    /// run, whatever its date: by the newest date alone, an episode dated
    /// back (or re-added, or arriving after a newer one) was never
    /// announced. A watch written before it kept episodes (only a date)
    /// still asks the date, once; the run after keeps them.
    nonisolated static func newEpisodes(in episodes: [PodcastEpisode], seen: Seen?) -> [PodcastEpisode] {
        guard let seen else { return [] }
        if seen.guids.isEmpty { return episodes.filter { $0.pubDate > seen.newest } }
        return episodes.filter { !seen.guids.contains($0.guid) }
    }

    /// What is stored per feed, read: the form with episodes, or the date
    /// a build before wrote.
    nonisolated static func seen(from stored: Any?) -> Seen? {
        if let date = stored as? Double { return Seen(newest: date, guids: []) }
        guard let fields = stored as? [String: Any], let newest = fields["newest"] as? Double else { return nil }
        return Seen(newest: newest, guids: Set(fields["guids"] as? [String] ?? []))
    }

    /// Under what a show's baseline is stored: its feed address, or its own
    /// id where the server names no feed. The empty address is no key: every
    /// show without one would measure its episodes against the last of them.
    nonisolated static func watchKey(of show: PodcastShow) -> String {
        let feed = PodcastIdentity.normalizeFeedURL(show.feedURL)
        return feed.isEmpty ? show.id : feed
    }

    /// One look at the shows against what was stored: the news of those that
    /// `announces` names, and what is stored for the next run. First contact
    /// only sets the baseline (no notice about episodes already there).
    static func look(at shows: [PodcastShow], stored: [String: Any],
                     announces: (PodcastShow) -> Bool) -> (news: [NewEpisodeDigest.Show], stored: [String: Any]) {
        var lastSeen = stored
        // What a build before stored for all shows without a feed address at once.
        lastSeen[""] = nil
        // Bundled per RUN: the run is the event, so the run gets the message
        // (see NewEpisodeDigest). Per show it was five shows, five messages,
        // five sounds.
        var perShow: [NewEpisodeDigest.Show] = []

        for show in shows {
            let key = watchKey(of: show)
            let newest = show.episodes.map(\.pubDate).max() ?? 0
            let seen = Self.seen(from: lastSeen[key])
            if seen != nil, announces(show) {
                let news = Self.newEpisodes(in: show.episodes, seen: seen).sorted { $0.pubDate > $1.pubDate }
                if !news.isEmpty {
                    perShow.append(NewEpisodeDigest.Show(
                        // On the lock screen a show named by its address
                        // is named by its host.
                        title: OutwardShowTitle.of(title: show.title, feedURL: show.feedURL), feedURL: show.feedURL,
                        newCount: news.count,
                        newestEpisodeTitle: news.first?.title ?? ""))
                }
            }
            lastSeen[key] = ["newest": max(seen?.newest ?? 0, newest),
                             "guids": show.episodes.map(\.guid)] as [String: Any]
        }
        return (perShow, lastSeen)
    }

    /// Detects new episodes against the last-seen state per show and, when
    /// notifications are on and allowed, notifies.
    private static func notifyNewEpisodes(_ shows: [PodcastShow]) async {
        let globalOn = AppStorageKeys.podcastNewEpisodeNotificationsEnabled
        // Only notify when enabled globally AND for this show.
        let (perShow, lastSeen) = look(at: shows, stored: (AppStorageKeys.dictionary(lastSeenKey) as? [String: Any]) ?? [:],
                                       announces: { globalOn && AppStorageKeys.podcastNotifyEnabled($0.id) })
        CorruptStore.setAsideUnlessTable(of: Any.self, defaultsKey: lastSeenKey,
                                         defaults: AppStorageKeys.store, label: "PODCAST last seen")
        AppStorageKeys.set(lastSeen, for: lastSeenKey)

        guard let message = NewEpisodeDigest.message(for: perShow) else { return }
        await post(message)
    }

    /// ONE request per run. The identifier is fresh so an earlier message stays
    /// standing; the thread identifier groups them where the reader sees them.
    private static func post(_ message: NewEpisodeDigest.Message) async {
        guard await notificationStatus() == .authorized else { return }
        await handOver(message) { try await UNUserNotificationCenter.current().add(request(for: message)) }
    }

    /// Hands the message to the notification centre, which gets the time of
    /// one source: the run it closes goes on without its answer. A late one
    /// still leaves its line, and the message stands either way.
    static func handOver(_ message: NewEpisodeDigest.Message, budget: Double = SourceBudget.seconds,
                         add: @escaping @Sendable () async throws -> Void) async {
        await SourceBudget.value(default: (), budget: budget, onLate: nil) {
            do {
                try await add()
                Logger.rss.notice("PODCAST notify: one message per run, target=\(message.target.logged, privacy: .public)")
            } catch {
                Logger.rss.error("PODCAST notify: the message was not added: \(FailureReason.of(error), privacy: .public)")
            }
        }
    }

    nonisolated private static func request(for message: NewEpisodeDigest.Message) -> UNNotificationRequest {
        UNNotificationRequest(identifier: UUID().uuidString, content: content(of: message), trigger: nil)
    }

    /// What the system is handed. The target rides ALONG with the message:
    /// the tap must not have to guess what the message was about.
    nonisolated static func content(of message: NewEpisodeDigest.Message) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = message.title
        content.body = message.body
        content.sound = .default
        content.threadIdentifier = NewEpisodeDigest.threadIdentifier
        content.userInfo = NewEpisodeDigest.payload(of: message.target)
        return content
    }

    /// Request notification permission (when enabling the toggle). The
    /// person answers it, so no budget ends the wait.
    @discardableResult
    static func requestAuthorization() async -> Bool {
        do {
            return try await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            Logger.rss.error("PODCAST notify: permission not asked: \(FailureReason.of(error), privacy: .public)")
            return false
        }
    }

    /// What this DEVICE allows. The switch is the person's intent and
    /// travels; the permission is device technique and does not. A device
    /// that adopted the switch has to ask for
    /// itself, and a refusal is said at the switch instead of silently
    /// sending nothing. Nil when the notification centre did not answer
    /// within the time of one source: neither allowed nor refused, and no
    /// reason to ask the person.
    static func notificationStatus(
        budget: Double = SourceBudget.seconds,
        ask: @escaping @Sendable () async -> UNAuthorizationStatus = {
            await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        }
    ) async -> UNAuthorizationStatus? {
        await SourceBudget.value(default: nil, budget: budget, onLate: nil) { await ask() }
    }

    /// Asks ONCE per device when the switch is on and nobody has decided
    /// yet. Called where the podcasts surface becomes visible, so the
    /// question appears in the place it belongs to and not at launch.
    static func askForPermissionIfNeeded() async {
        guard AppStorageKeys.podcastNewEpisodeNotificationsEnabled else { return }
        guard await notificationStatus() == .notDetermined else { return }
        let granted = await requestAuthorization()
        Logger.rss.notice("NOTIFY permission asked granted=\(granted)")
        if granted { schedule() }
    }
}
