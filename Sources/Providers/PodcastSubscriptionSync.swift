// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// What the mirror pass asks of the server, handed in so a witness can
/// answer it; the app's is `ABSPodcastProvider`.
@MainActor
protocol SubscriptionMirrorServer: AnyObject {
    var hasPodcasts: Bool { get }
    var shows: [PodcastShow] { get }
    var archivedShowIds: Set<String> { get }
    var lastRefreshMissed: Int { get }
    /// The feeds of shows that did not read and are only named by a list.
    var unreadFeedKeys: Set<String> { get }
    func refresh() async
    func setArchived(_ showId: String, _ archived: Bool)
    func updateShowCover(showId: String, coverURL: String) async
    func subscribeOnServer(feedURL: String, coverURL: String?, autoDownload: Bool) async -> String?
    func pushLocalHistoryToServer() async
}

extension ABSPodcastProvider: SubscriptionMirrorServer {}

/// Reconciles local RSS subscriptions with the Audiobookshelf server. ABS is
/// the canonical, cross-device syncing source: every locally subscribed feed
/// not yet on the server is created there; an archived server entry is
/// reactivated instead of recreated. Nothing is deleted (unsubscribe = archive,
/// server history stays). Via the feed-URL dedup in `allShows` the app then
/// shows each feed only once (ABS preferred). RSS stays as an offline/fallback
/// source in the background. Only the button of the source page runs it:
/// a pass at every session start would put each local show on the server,
/// against the rule that a show lives here or there. A feed that
/// stays home goes never, nothing is created after a refresh that missed a
/// show, and a created show downloads nothing by itself.
@MainActor
enum PodcastSubscriptionSync {
    struct Report: Equatable {
        var pushed = 0          // newly created on the server
        var reactivated = 0     // reactivated an archived server entry
        var alreadySynced = 0   // already on the server
        var failed: [String] = []
        /// Local shows not created because they stay home.
        var keptHome = 0
        /// Local shows not created because the refresh missed a show.
        var heldBack = 0
        /// Whether the pass ended early, with the account it began for.
        var accountChanged = false
        /// Whether the server was read whole before the comparison. It may have
        /// answered and left out one show, so the line does not call it
        /// unreachable.
        var serverRead = true
        /// Private feeds not transferred because the switch of this server is off.
        var keptPrivate = 0
        /// Feeds with a login not transferred, the switch on or off:
        /// Audiobookshelf cannot sign in to them.
        var keptLogin = 0
        /// No pass ran: one was already on its way (a second tap). Not
        /// "nothing to sync", which only a pass can know.
        var alreadyRunning = false

        /// The status line of the page's button; nil when no pass ran, so
        /// the line says nothing instead of "Nothing to sync.".
        var summary: String? {
            guard !alreadyRunning else { return nil }
            var lines: [String] = []
            if pushed > 0 { lines.append(String(localized: "\(pushed) subscriptions mirrored to server")) }
            if reactivated > 0 { lines.append(String(localized: "\(reactivated) reactivated")) }
            if alreadySynced > 0 { lines.append(String(localized: "\(alreadySynced) already synced")) }
            let notCreated = failed.count + heldBack
            if notCreated > 0 { lines.append(String(localized: "\(notCreated) not transferred")) }
            // Each show the server refused, with its sentence.
            lines += failed
            if keptPrivate > 0 { lines.append(String(localized: "\(keptPrivate) private feeds not transferred")) }
            if keptLogin > 0 {
                lines.append(String(localized: "\(keptLogin) feeds with a login not transferred: Audiobookshelf cannot sign in to them"))
            }
            if !serverRead {
                lines.append(heldBack > 0
                    ? String(localized: "Audiobookshelf did not send all of its podcasts. To avoid duplicates, Mär held some back. Try again later.")
                    : String(localized: "Audiobookshelf did not send all of its podcasts. Try again later."))
            }
            if accountChanged { lines.append(ErrorSentence.of(SignInLeft())) }
            if lines.isEmpty { lines.append(String(localized: "Nothing to sync.")) }
            return lines.joined(separator: "\n")
        }
    }

    /// What a pass does with a local show not yet on the server. Nothing is
    /// created while the last refresh missed a show, since a show missing
    /// for that reason is still there and would be created a second time.
    nonisolated enum Decision: Equatable, Sendable {
        case create, keptPrivate, keptLogin, keptOther, heldBack
    }

    /// The decision by the feed's one reason to stay home and the switch of
    /// the server. A feed on the person's own server or from Pinchflat stays
    /// always. A private feed stays while the switch is off. On, a feed
    /// with its access in the address or premium by another sign goes; a
    /// feed with a login stays, because Audiobookshelf has no field for a
    /// login: it would carry the password in the address, show it to every
    /// user of the library and write it into its log, and load the
    /// episodes without it. Nothing is created after a refresh that missed
    /// a show.
    nonisolated static func decide(reason: PodcastSubscriptions.HomeReason?, includePrivate: Bool,
                                   refreshMissed: Int) -> Decision {
        switch reason {
        case .ownServer, .mirrored: return .keptOther
        case .login: return includePrivate ? .keptLogin : .keptPrivate
        case .accessInAddress, .premium: guard includePrivate else { return .keptPrivate }
        case nil: break
        }
        return refreshMissed == 0 ? .create : .heldBack
    }

    /// Whether a cover goes to the server with its show, by the rule of an
    /// address (`decide`): one with access in it only with the switch for
    /// private feeds, one with a login never. The show goes without it.
    nonisolated static func coverGoes(_ cover: String, includePrivate: Bool) -> Bool {
        !PodcastFeedAddress.carriesSignIn(cover) && (includePrivate || !PodcastFeedAddress.carriesAccess(cover))
    }

    private static var isRunning = false

    /// Mirror local RSS subscriptions to the server. Idempotent. Repeated calls
    /// create nothing twice. Never runs two passes at once.
    /// - Parameter refreshExistingCovers: also re-push the high-resolution feed
    ///   cover for already-synced shows.
    /// - Parameter reason: why a feed stays home, the app's rule with the
    ///   device's store, servers and keychain; a witness hands in its own.
    @discardableResult
    static func reconcile(refreshExistingCovers: Bool = false,
                          server: any SubscriptionMirrorServer = ABSPodcastProvider.shared,
                          localShows: @MainActor () -> [PodcastShow] = { PodcastSubscriptions.shared.shows },
                          reason: @MainActor (String) -> PodcastSubscriptions.HomeReason? = { PodcastSubscriptions.homeReason($0) }) async -> Report {
        var report = Report()
        guard !isRunning else {
            report.alreadyRunning = true
            return report
        }
        isRunning = true
        defer { isRunning = false }

        let abs = server
        // Without a server podcast library there is no target to mirror to.
        guard abs.hasPodcasts else { return report }
        // The accounts this pass writes for, and the switch of the server,
        // before the first wait. After a change the pass ends: the next
        // account has shows and a switch of its own.
        let round = AccountRound(.audiobookshelf)
        func isLeft() -> Bool {
            guard !round.holds else { return false }
            Logger.library.notice("SUBSYNC ends: the account changed while it ran")
            report.accountChanged = true
            return true
        }
        let includePrivate = AppStorageKeys.absPrivateFeeds(server: AppStorageKeys.string(AppStorageKeys.absSignedInServer) ?? "")

        // Load the real server state first, otherwise we might create duplicates.
        await abs.refresh()
        guard !isLeft() else { return report }
        report.serverRead = abs.lastRefreshMissed == 0

        // Index server feeds (active + archived) normalized.
        var serverByURL: [String: PodcastShow] = [:]
        for show in abs.shows where !show.feedURL.isEmpty {
            serverByURL[PodcastIdentity.normalizeFeedURL(show.feedURL)] = show
        }

        // Dedupe local subscriptions internally (same normalized URL only once).
        var seen = Set<String>()
        for show in localShows() where !show.feedURL.isEmpty {
            let norm = PodcastIdentity.normalizeFeedURL(show.feedURL)
            guard seen.insert(norm).inserted else { continue }
            guard !isLeft() else { return report }

            if let existing = serverByURL[norm] {
                if abs.archivedShowIds.contains(existing.id) {
                    abs.setArchived(existing.id, false)
                    report.reactivated += 1
                } else {
                    report.alreadySynced += 1
                }
                if refreshExistingCovers, let cover = show.artworkURL, !cover.isEmpty {
                    await abs.updateShowCover(showId: existing.id, coverURL: cover)
                }
                continue
            }
            // A feed the server names without its show reading is there.
            let isNamed = abs.unreadFeedKeys.contains(PodcastIdentity.feedKey(show.feedURL))
            switch decide(reason: reason(show.feedURL), includePrivate: includePrivate,
                          refreshMissed: isNamed ? 1 : abs.lastRefreshMissed) {
            case .create: break
            case .keptPrivate: report.keptPrivate += 1; report.keptHome += 1; continue
            case .keptLogin: report.keptLogin += 1; report.keptHome += 1; continue
            case .keptOther: report.keptHome += 1; continue
            case .heldBack:
                report.heldBack += 1
                report.serverRead = false
                continue
            }
            // Push our high-resolution feed cover (itunes:image) to the server
            // too. ABS otherwise often pulls the smaller RSS <image> on create.
            // The server downloads nothing by itself: the person did not ask
            // for that there.
            if let error = await abs.subscribeOnServer(feedURL: show.feedURL,
                                                       coverURL: show.artworkURL, autoDownload: false) {
                report.failed.append("\(show.title): \(error)")
            } else {
                report.pushed += 1
            }
        }

        guard !isLeft() else { return report }
        // Lift local listening history onto the matching server episodes (only
        // where local is newer; applies to episodes that exist on the server).
        await abs.pushLocalHistoryToServer()
        if report.keptHome > 0 || report.heldBack > 0 {
            Logger.library.notice("SUBSYNC create held keptHome=\(report.keptHome) heldBack=\(report.heldBack) missed=\(abs.lastRefreshMissed)")
        }
        return report
    }
}
