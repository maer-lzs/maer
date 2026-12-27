// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI
import Combine
import UIKit
import OSLog

/// Fully unsubscribe from a feed. From BOTH sources by the normalised feed URL:
/// remove the RSS subscription (the gpodder reconcile then sends `remove`) AND
/// archive a same-named ABS show (server history stays). So the feed does not
/// come back as "another source".
@MainActor
func podcastUnsubscribe(_ show: PodcastShow) {
    let subs = PodcastSubscriptions.shared
    let norm = PodcastIdentity.normalizeFeedURL(show.feedURL)
    let followed = subs.shows.filter { PodcastIdentity.normalizeFeedURL($0.feedURL) == norm }
    // A show that is only on Audiobookshelf waits for no hand-over.
    guard followed.isEmpty || subs.takesActs() else { return }
    for s in followed { subs.unsubscribe(id: s.id) }
    for s in ABSPodcastProvider.shared.shows
        where PodcastIdentity.normalizeFeedURL(s.feedURL) == norm {
        ABSPodcastProvider.shared.setArchived(s.id, true)
    }
    Task { await GPodderSync.shared.reconcile() }
}

extension View {
    /// Unified episode context menu (Force Touch / long-press). The same
    /// everywhere: play, into the queue, played/unplayed, download/delete.
    /// `showsContinueHide` is set by the CONTINUE row only. On an
    /// ordinary episode row the entry would have nothing to act on.
    /// `router` answers the source of the episode: an extension has no
    /// environment of its own, so it is handed in, the live one by default.
    @ViewBuilder
    func podcastEpisodeMenu(item: LibraryItem, playerCoordinator: PlayerCoordinator,
                            showsContinueHide: Bool = false,
                            coListened: CoListened.Show? = nil,
                            router: ItemRouter = .live) -> some View {
        contextMenu {
            // A co-listened show (heard, never subscribed): the one grip to
            // subscribe, and the user's way out of the row.
            if let coListened {
                Button {
                    Task {
                        await PodcastSubscribeBadge.subscribe(coListened.feedURL)
                        NotificationCenter.default.post(name: .coListenedChanged, object: nil)
                    }
                } label: {
                    Label("Subscribe", systemImage: "plus.circle")
                }
                Button {
                    CoListenedShows.hide(feedKey: coListened.feedKey)
                } label: {
                    Label("Don't show this show", systemImage: "eye.slash")
                }
                Divider()
            }
            if showsContinueHide {
                Button {
                    SharedRows.hideEpisode(item.id)
                } label: {
                    Label("Don't show under Continue", systemImage: "eye.slash")
                }
                Divider()
            }
            // Offline, an episode without a download cannot start. Hide the
            // play entries entirely instead of leaving them visible but dead.
            // Text-only episodes (no enclosure) NEVER get play/queue/
            // download/played entries. The menu only offers the notes tap.
            let isTextOnly = !PodcastSubscriptions.shared.isPlayableEpisode(itemId: item.id)
            let isPlayable = !isTextOnly && MediaAvailability.canPlayNow(
                isConnected: NetworkMonitor.shared.isConnected,
                isDownloaded: DownloadManager.shared.isDownloaded(itemId: item.id))
            if isPlayable {
                Button {
                    Task { await playerCoordinator.open(item: item) }
                } label: { Label("Play", systemImage: "play.fill") }
                Button {
                    PlayQueue.shared.playNext(item.id)
                } label: { Label("Play Next", systemImage: "text.insert") }
                Button {
                    PlayQueue.shared.playLast(item.id)
                } label: { Label("Play Last", systemImage: "text.append") }
                AddToPlaylistButton(itemId: item.id,
                                    knownTitles: [item.id: item.title])
            }
            if !isTextOnly {
            let gesture = podcastMarkGesture(item)
            Button {
                podcastSetPlayed(item, gesture.marksPlayed)
            } label: {
                Label(gesture.marksPlayed ? String(localized: "Mark as Played") : String(localized: "Mark as Unplayed"),
                      systemImage: gesture.marksPlayed ? "checkmark.circle" : "arrow.uturn.backward.circle")
            }
            if DownloadManager.shared.isDeletableDownload(itemId: item.id) {
                Button(role: .destructive) {
                    DownloadManager.shared.deleteDownload(itemId: item.id)
                } label: { Label("Delete Download", systemImage: "trash") }
            } else if NetworkMonitor.shared.isConnected,
                      MediaDownloadOffer.isPossible(router.provider(item.id).capabilities,
                                                    mayKeep: router.provider(item.id).mayKeep(itemId: item.id)) {
                // Offline a download can't start. Hide the entry.
                EpisodeDownloadMenuButton(itemId: item.id)
            }
            }
        }
    }

    /// Unified show context menu (subscribed): mark all played, add to a
    /// folder, the premium marking, unsubscribe.
    func podcastShowMenu(_ show: PodcastShow) -> some View {
        modifier(PodcastShowMenu(show: show))
    }
}

/// The download entry of the episode menu: a view of its own, because the
/// menu is built in an extension, which has no environment to take the
/// host of the cellular question from.
private struct EpisodeDownloadMenuButton: View {
    let itemId: String
    @Environment(\.holdDownload) private var holdDownload

    var body: some View {
        Button {
            startEpisodeDownload(itemId, hold: holdDownload)
        } label: { Label("Download", systemImage: "arrow.down.circle") }
    }
}

/// The show context menu with the folder sheet it opens. A context menu
/// cannot hold a sheet, so the sheet's state lives on the menu's target.
private struct PodcastShowMenu: ViewModifier {
    let show: PodcastShow
    @State private var addingToFolder = false

    func body(content: Content) -> some View {
        content
            .contextMenu {
                PodcastShowMenuItems(show: show) { addingToFolder = true }
            }
            .sheet(isPresented: $addingToFolder) {
                AddShowToFolderSheet(show: show).followsAppearanceChoice()
            }
    }
}

/// The entries of the show context menu. The premium marking is read from
/// stored choices, and the store announces a change of it on its own
/// publisher, so the entries observe the store themselves: no page that shows
/// a show tile has to observe for the menu to offer the right marking.
private struct PodcastShowMenuItems: View {
    @ObservedObject private var subs = PodcastSubscriptions.shared
    let show: PodcastShow
    /// Opens the folder sheet held by the menu's target.
    let addToFolder: () -> Void

    var body: some View {
        Button {
            podcastSetAllPlayed(show.episodes.map { podcastLibraryItem(show: show, episode: $0) }, true)
        } label: { Label("Mark All as Played", systemImage: "checkmark.circle") }
        // The same entry as on the show's page, under the same rule.
        if PodcastFolder.fileable(show) != nil {
            Button { addToFolder() } label: {
                Label("Add to Folder", systemImage: "folder.badge.plus")
            }
            .accessibilityIdentifier("add-to-folder")
        }
        // The manual premium marking right at the show. The
        // escape hatch for unknown URL patterns, same truth as the
        // management section.
        if PodcastSubscriptions.isManuallyMarkedPremium(show.feedURL) {
            Button {
                PodcastSubscriptions.setManualPremium(false, feedURL: show.feedURL)
            } label: { Label("Remove premium marking", systemImage: "lock.slash") }
        } else if !subs.isPremium(feedURL: show.feedURL) {
            Button {
                PodcastSubscriptions.setManualPremium(true, feedURL: show.feedURL)
            } label: { Label("Mark as Premium", systemImage: "lock") }
        }
        Button(role: .destructive) {
            podcastUnsubscribe(show)
        } label: { Label("Unsubscribe", systemImage: "minus.circle") }
    }
}

/// Per-show auto-download: for enabled shows, holds a chosen number of
/// episodes downloaded, read in the show's direction (cross-source RSS +
/// ABS). "Newest" only takes episodes that appeared since enabling, so old
/// episodes deleted by the user are not re-downloaded endlessly.
///
/// Three values, each per show and for all shows: on or off and the count
/// stay on this device (downloads are the device's), the direction travels
/// (it is how the person listens). A show without its own value follows the
/// one for all shows.
@MainActor
enum PodcastAutoDownload {
    typealias Direction = PodcastAutoDownloadRules.Direction

    static func flagKey(_ showId: String) -> String { "podcastAutoDownload.\(showId)" }
    private static func sinceKey(_ showId: String) -> String { "podcastAutoDownloadSince.\(showId)" }
    static func directionKey(_ showId: String) -> String { AppStorageKeys.podcastAutoDownloadDirection(showId) }
    static func keepKey(_ showId: String) -> String { "podcastAutoDownloadKeep.\(showId)" }
    static let generalOnKey = "podcastAutoDownloadOnAll"
    static let generalDirectionKey = "podcastAutoDownloadDirectionAll"
    static let generalKeepKey = "podcastAutoDownloadKeepAll"
    private static let generalSinceKey = "podcastAutoDownloadSinceAll"

    /// The one value the builds before carried, off, newest or in order, per
    /// show and for all shows. Never written again: it is split when read,
    /// off into off, the other two into on and that direction, and a value
    /// of the new keys wins over it. So an update moves nothing and writes
    /// nothing that could travel.
    private static func legacyKey(_ showId: String) -> String { "podcastAutoDownloadMode.\(showId)" }
    private static let generalLegacyKey = "podcastAutoDownloadModeAll"

    /// An unsubscribed show's keys that stay on this device: on or off,
    /// since when, how many, the old value, the last error and since when
    /// it fills Up Next. They go without a word to the other devices; the
    /// keys that travel stay, they are the person's choice on every device.
    static func forgetLocal(_ showId: String, defaults: UserDefaults = AppStorageKeys.store) {
        for key in [flagKey(showId), sinceKey(showId), keepKey(showId), legacyKey(showId),
                    errorKey(showId), UpNextAuto.sinceKey(showId)] {
            defaults.removeObject(forKey: key)
        }
    }

    private static func legacyDirection(_ raw: String?) -> Direction? {
        raw.flatMap(Direction.init(rawValue:))
    }

    // MARK: On or off, on this device

    static func isEnabled(_ showId: String, defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        storedEnabled(showId, defaults: defaults) ?? generalEnabled(defaults: defaults)
    }

    /// The show's own switch, nil when it follows the one for all shows.
    /// Every build that wrote a direction wrote this switch beside it.
    static func storedEnabled(_ showId: String, defaults: UserDefaults = AppStorageKeys.store) -> Bool? {
        defaults.object(forKey: flagKey(showId)) as? Bool
    }

    static func generalEnabled(defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        if let on = defaults.object(forKey: generalOnKey) as? Bool { return on }
        return legacyDirection(defaults.string(forKey: generalLegacyKey)) != nil
    }

    /// Switching on takes the cutoff of "newest" now, so the show fetches
    /// what appears from here on, not its whole backlog at once.
    static func setEnabled(_ showId: String, _ on: Bool) {
        let was = isEnabled(showId)
        AppStorageKeys.set(on, for: flagKey(showId))
        if on && !was { AppStorageKeys.set(Date().timeIntervalSince1970, for: sinceKey(showId)) }
    }

    static func setGeneralEnabled(_ on: Bool) {
        guard on != generalEnabled() else { return }
        AppStorageKeys.set(on, for: generalOnKey)
        if on { AppStorageKeys.set(Date().timeIntervalSince1970, for: generalSinceKey) }
    }

    static func clearEnabled(_ showId: String) {
        AppStorageKeys.remove(flagKey(showId))
        AppStorageKeys.remove(sinceKey(showId))
    }

    // MARK: The direction, which travels

    static func direction(_ showId: String, defaults: UserDefaults = AppStorageKeys.store) -> Direction {
        storedDirection(showId, defaults: defaults) ?? generalDirection(defaults: defaults)
    }

    static func storedDirection(_ showId: String, defaults: UserDefaults = AppStorageKeys.store) -> Direction? {
        legacyDirection(defaults.string(forKey: directionKey(showId)))
            ?? legacyDirection(defaults.string(forKey: legacyKey(showId)))
    }

    static func generalDirection(defaults: UserDefaults = AppStorageKeys.store) -> Direction {
        legacyDirection(defaults.string(forKey: generalDirectionKey))
            ?? legacyDirection(defaults.string(forKey: generalLegacyKey))
            ?? .newest
    }

    /// A direction the person chose: stored, and said to the other devices.
    /// The field in front of it writes only a value the show does not act on
    /// already.
    static func setDirection(_ showId: String, _ direction: Direction) {
        AppStorageKeys.set(direction.rawValue, for: directionKey(showId))
        AppStorageKeys.noteChoice(direction.rawValue, key: directionKey(showId))
    }

    static func setGeneralDirection(_ direction: Direction) {
        guard direction != generalDirection() else { return }
        AppStorageKeys.set(direction.rawValue, for: generalDirectionKey)
        AppStorageKeys.noteChoice(direction.rawValue, key: generalDirectionKey)
    }

    /// The show follows the direction for all shows again, here and on the
    /// other devices. The old value goes with it, or it would still speak.
    static func clearDirection(_ showId: String) {
        AppStorageKeys.remove(legacyKey(showId))
        guard AppStorageKeys.string(directionKey(showId)) != nil else { return }
        AppStorageKeys.remove(directionKey(showId))
        AppStorageKeys.noteChoice(nil, key: directionKey(showId))
    }

    // MARK: The count, on this device

    static func keep(_ showId: String, defaults: UserDefaults = AppStorageKeys.store) -> Int {
        storedKeep(showId, defaults: defaults) ?? generalKeep(defaults: defaults)
    }

    static func storedKeep(_ showId: String, defaults: UserDefaults = AppStorageKeys.store) -> Int? {
        defaults.object(forKey: keepKey(showId)) as? Int
    }

    static func generalKeep(defaults: UserDefaults = AppStorageKeys.store) -> Int {
        defaults.object(forKey: generalKeepKey) as? Int ?? PodcastAutoDownloadRules.keepByDefault
    }

    static func setKeep(_ showId: String, _ count: Int) {
        AppStorageKeys.set(count, for: keepKey(showId))
    }

    static func setGeneralKeep(_ count: Int) {
        guard count != generalKeep() else { return }
        AppStorageKeys.set(count, for: generalKeepKey)
    }

    static func clearKeep(_ showId: String) {
        AppStorageKeys.remove(keepKey(showId))
    }

    /// The cutoff of "newest" a run reads, in milliseconds like `pubDate`:
    /// the show's own, or for a show that follows, the moment the
    /// automatism was switched on for all (stored in seconds).
    static func since(_ showId: String, defaults: UserDefaults = AppStorageKeys.store) -> Double {
        let key = storedEnabled(showId, defaults: defaults) != nil ? sinceKey(showId) : generalSinceKey
        return PodcastAutoDownloadRules.cutoffMs(storedSeconds: (defaults.object(forKey: key) as? NSNumber)?.doubleValue)
    }

    /// The automatism's state for one show on THIS device, as one line of
    /// the show's copyable report: on or off, the direction and where it came
    /// from (a choice, the value of an older build, or all shows), the count,
    /// and the cutoff of "newest". A diagnosis line, not a sentence for the page.
    static func stateLine(_ showId: String, defaults: UserDefaults = AppStorageKeys.store, format: (Double) -> String) -> String {
        let on = isEnabled(showId, defaults: defaults) ? "on" : "off"
        let onOrigin = storedEnabled(showId, defaults: defaults) != nil ? "chosen" : "for all shows"
        let directionOrigin = defaults.string(forKey: directionKey(showId)) != nil ? "chosen"
            : storedDirection(showId, defaults: defaults) != nil ? "from the older setting" : "for all shows"
        // The cutoff is in milliseconds, the format takes seconds.
        let cutoff = since(showId, defaults: defaults) / 1000
        let cutoffText = cutoff > 0 ? format(cutoff) : "-"
        return "Auto download on this device: \(on) (\(onOrigin)), direction \(direction(showId, defaults: defaults).rawValue) (\(directionOrigin)), keep \(keep(showId, defaults: defaults)), newest since \(cutoffText)"
    }

    /// What the automatism itself downloaded. The cleanup below touches
    /// nothing else. A property of the data, not a guess from a file's age.
    private static let ownedKey = "podcastAutoDownloadedIds"

    /// Where the runs of one device read and write: its settings, and what
    /// they keep in memory. The app has one; a witness hands in its own.
    @MainActor
    final class Place {
        static let app = Place(defaults: .standard)

        let defaults: UserDefaults
        /// Where the line of each show and run goes.
        let note: (String) -> Void

        init(defaults: UserDefaults,
             note: @escaping (String) -> Void = { Logger.library.notice("\($0, privacy: .public)") }) {
            self.defaults = defaults
            self.note = note
        }

        /// What the run asked to load in this session, also where the download
        /// began nothing: the phase it left (no room, for one) is the run's own
        /// and is tried again. As long as the phases live, in memory.
        fileprivate var begunThisSession: Set<String> = []

        /// A run is going: a second one started meanwhile returns at once.
        fileprivate var isRunning = false

        /// The ids of the titles that stand in the player, playing or paused.
        /// The session hands the question in when it makes the player.
        var inPlayer: () -> Set<String> = { [] }

        var ownedByAutomation: Set<String> {
            get { ids(PodcastAutoDownload.ownedKey) }
            set { defaults.set(Array(newValue), forKey: PodcastAutoDownload.ownedKey) }
        }

        /// A set of episode ids as the settings hold it.
        func ids(_ key: String) -> Set<String> {
            Set(AppStorageKeys.stringArray(key, defaults: defaults) ?? [])
        }
    }

    /// Why the last run could not fetch an episode of this show. Shown in the
    /// show's settings next to the switch. A background job that fails must
    /// be findable where it was switched on.
    static func errorKey(_ showId: String) -> String { "podcastAutoDownloadError.\(showId)" }
    static func lastError(_ showId: String, defaults: UserDefaults = AppStorageKeys.store) -> String? {
        defaults.string(forKey: errorKey(showId))
    }

    /// For all enabled shows, hold the chosen number of episodes downloaded,
    /// read in the show's direction (`PodcastAutoDownloadRules.hold`).
    ///
    /// Wi-Fi is a GATE for fetching, not a warning: this runs in the
    /// background, nobody is watching, and it is the only part of the app
    /// that can spend the user's data plan without them touching anything.
    /// It is asked again before each episode, and the transfers of the run
    /// never leave the Wi-Fi (`wifiOnly`).
    /// Deleting spends nothing, so the own downloads that already stand over
    /// the count go without Wi-Fi too. One that makes room for a new episode
    /// goes only once that one lies on the device
    /// (`PodcastAutoDownloadRules.dropNow`).
    ///
    /// The source of each episode is asked of `router`, the downloads of
    /// `disk`, the network of `wifi`, the shows the person has now of
    /// `followed`, the settings of `place` and the state of an episode of
    /// `playState` (`podcastPlayState` when nil), so a
    /// witness can answer them without the session.
    static func run(shows: [PodcastShow], router: ItemRouter = .live,
                    disk: any AutoDownloadDisk = DownloadManager.shared,
                    wifi: () async -> Bool = { await NetworkStatus.mayLoadByItself() },
                    followed: () -> Set<String> = { Set(PodcastShowSources.active().map(\.id)) },
                    place: Place = .app,
                    playState: ((LibraryItem) -> EpisodePlayState)? = nil) async {
        // One run at a time: the page and the background refresh both start
        // one, and two would delete and begin the same episodes side by side.
        guard !place.isRunning else {
            Logger.library.notice("AUTODOWNLOAD run already going: this one is skipped")
            return
        }
        place.isRunning = true
        defer { place.isRunning = false }
        // The shows were handed in for the accounts of now; each download
        // takes its time, and nothing of theirs loads for the next one.
        let accounts = DownloadManager.Accounts()
        let followedAtStart = followed()
        var mayLoad = await wifi()
        if !mayLoad {
            Logger.library.notice("AUTODOWNLOAD no Wi-Fi: tidying only, nothing fetched (cellular is never used unattended)")
        }
        let dm = disk
        let defaults = place.defaults
        let judgement = playState ?? { podcastPlayState(for: $0, defaults: defaults) }
        let owned = place.ownedByAutomation
        for show in shows where isEnabled(show.id, defaults: defaults) {
            let entries = show.episodes.map { (item: podcastLibraryItem(show: show, episode: $0), episode: $0) }
            let byId = Dictionary(entries.map { ($0.item.id, $0) }) { first, _ in first }
            // One judgement per episode and run, the shared one a routine and
            // the rows ask: the newest mark across the bridge to a server's
            // episode, and the server's state when it is newer. Heard, begun
            // and started all read it.
            let states = Dictionary(entries.map { ($0.item.id, judgement($0.item)) }) { first, _ in first }
            let state: (PodcastEpisode) -> EpisodePlayState = { states[$0.guid] ?? .unplayed }
            // The DIRECTION is the show's choice.
            let direction = direction(show.id, defaults: defaults)
            let cutoff = since(show.id, defaults: defaults)
            let wanted = PodcastAutoDownloadRules.wanted(show.episodes, direction: direction,
                                                         since: cutoff, state: state)
            // Asked again before each deletion: a fetch takes its time, and
            // an episode begun meanwhile is protected by then. The title in
            // the player counts as playing, and so does the standby pointer,
            // which the player may not hold yet. The pointer alone does not
            // do: a change of the sync account leaves a paused title without one.
            func held(_ owned: Set<String>) -> [PodcastAutoDownloadRules.Owned] {
                let standby = defaults.string(forKey: AppStorageKeys.lastPlayedItemId)
                let inPlayer = place.inPlayer()
                return entries
                    .filter { owned.contains($0.item.id) && dm.isDownloaded(itemId: $0.item.id) }
                    .map { PodcastAutoDownloadRules.Owned(id: $0.item.id, pubDate: $0.episode.pubDate,
                                                          isProtected: PodcastAutoDownloadRules.protects(judgement($0.item))
                                                              || $0.item.id == standby || inPlayer.contains($0.item.id)) }
            }
            // The person can switch the show off or leave it while the run
            // goes on. Only a show that was there at the start can leave.
            func stillWanted() -> Bool {
                isEnabled(show.id, defaults: defaults)
                    && (!followedAtStart.contains(show.id) || followed().contains(show.id))
            }
            let own = held(owned)
            let keep = keep(show.id, defaults: defaults)
            let plan = PodcastAutoDownloadRules.hold(wanted: wanted, isDownloaded: { dm.isDownloaded(itemId: $0) },
                                                     own: own, direction: direction, limit: keep)
            func letGo() {
                for id in PodcastAutoDownloadRules.dropNow(plan.drop, own: held(place.ownedByAutomation), limit: keep) {
                    dm.deleteDownload(itemId: id)
                }
            }
            letGo()
            // One line per show and run: which direction ran with which
            // count, from which cutoff, what it held, fetched and let go, and
            // the dates of what it fetched. Without it a device report
            // ("in order" chosen, the newest loaded) cannot tell which
            // direction the run had read.
            let fetchDates = plan.fetch.compactMap { byId[$0]?.episode.pubDate }
            place.note("AUTODOWNLOAD show=\(LogId.of(show.id)) direction=\(direction.rawValue) keep=\(keep) since=\(WholeNumber.logged(cutoff)) own=\(own.count) fetch=\(mayLoad ? plan.fetch.count : 0) drop=\(plan.drop.count) oldest=\(WholeNumber.logged(fetchDates.min() ?? 0)) newest=\(WholeNumber.logged(fetchDates.max() ?? 0))")
            guard mayLoad else { continue }
            var failure: String?
            var left = false
            // The run stopped before its plan was done: no failure, and no
            // word about the one that stood.
            var interrupted = false
            for item in plan.fetch.compactMap({ byId[$0]?.item }) where !dm.isDownloaded(itemId: item.id) {
                // Asked for each episode: a run outlives the page that
                // started it, and a source on the device does not notice a
                // cancel.
                guard !Task.isCancelled, stillWanted() else {
                    interrupted = true
                    break
                }
                let begunByRun = place.ownedByAutomation.contains(item.id) || place.begunThisSession.contains(item.id)
                guard PodcastAutoDownloadRules.takes(hasPhase: dm.downloadPhase(itemId: item.id) != nil,
                                                     partial: dm.hasPartialDownload(itemId: item.id),
                                                     begunByRun: begunByRun,
                                                     pausedByHand: place.ids(DownloadManager.pausedByHandKey).contains(item.id),
                                                     failedByHand: place.ids(DownloadManager.failedByHandKey).contains(item.id)) else {
                    Logger.library.notice("AUTODOWNLOAD left to the download by hand: \(LogId.of(item.id), privacy: .public)")
                    continue
                }
                // Each episode takes its time: the Wi-Fi may be gone since
                // the last one. The shows after this one are only tidied.
                mayLoad = await wifi()
                guard mayLoad else {
                    Logger.library.notice("AUTODOWNLOAD ends for show=\(LogId.of(show.id), privacy: .public): no Wi-Fi any more")
                    interrupted = true
                    break
                }
                let provider = router.provider(item.id)
                guard accounts.hold(for: item.id) else {
                    Logger.library.notice("AUTODOWNLOAD ends for show=\(LogId.of(show.id), privacy: .public), its account was left")
                    left = true
                    break
                }
                let title = item.media?.metadata?.title ?? item.id
                do {
                    let detail = try await provider.fetchItemDetail(itemId: item.id)
                    mayLoad = await wifi()
                    guard !Task.isCancelled, mayLoad, stillWanted() else {
                        interrupted = true
                        break
                    }
                    guard accounts.hold(for: item.id) else {
                        left = true
                        break
                    }
                    // The wait for the details is a window: a download by
                    // hand that began in it is left alone. Asked again with
                    // the phase of now, and nothing waits between this
                    // question, the note and the download's first check.
                    guard PodcastAutoDownloadRules.takes(hasPhase: dm.downloadPhase(itemId: item.id) != nil,
                                                         partial: dm.hasPartialDownload(itemId: item.id),
                                                         begunByRun: begunByRun,
                                                         pausedByHand: place.ids(DownloadManager.pausedByHandKey).contains(item.id),
                                                         failedByHand: place.ids(DownloadManager.failedByHandKey).contains(item.id)) else {
                        Logger.library.notice("AUTODOWNLOAD left to the download by hand: \(LogId.of(item.id), privacy: .public)")
                        continue
                    }
                    place.begunThisSession.insert(item.id)
                    // The entry stands before the load: a load that ends
                    // with the app leaves a partial folder the note names.
                    let wasOwn = place.ownedByAutomation.contains(item.id)
                    place.ownedByAutomation.insert(item.id)
                    let began = await dm.download(item: detail, provider: provider, kind: .podcasts, wifiOnly: true)
                    if !began && !wasOwn { place.ownedByAutomation.remove(item.id) }
                    // A download does not throw: it leaves its reason in the phase.
                    if case .failed(let reason) = dm.downloadPhase(itemId: item.id) {
                        failure = String(localized: "\(title) could not be downloaded: \(reason)")
                    }
                    letGo()
                } catch {
                    if error.isCancellation || Task.isCancelled {
                        interrupted = true
                        break
                    }
                    guard accounts.hold(for: item.id) else {
                        left = true
                        break
                    }
                    // An episode that cannot be fetched says so and why.
                    failure = String(localized: "\(title) could not be downloaded: \(ErrorSentence.of(error))")
                    Logger.library.error("AUTODOWNLOAD failed for \(LogId.of(item.id), privacy: .public): \(FailureReason.of(error), privacy: .public)")
                }
            }
            // A run cut off by the next account says nothing about the show.
            // One that stopped says only what failed before. Only writing a
            // reason asks for the show again: the question reads every
            // subscription.
            if !left, let failure {
                if stillWanted() { defaults.set(failure, forKey: errorKey(show.id)) }
            } else if !left, !interrupted {
                defaults.removeObject(forKey: errorKey(show.id))
            }
            if Task.isCancelled { break }
        }
        sweep(disk: disk, place: place)
    }

    /// A run a page starts, awaited by the page but apart from its task: that
    /// task ends with a switch of the tab and with every finished download,
    /// and the run would end with it in the middle of its episodes.
    static func apart(_ run: @escaping @MainActor () async -> Void) async {
        await Task { await run() }.value
    }

    /// Delete finished automatic downloads after the keep window. And only
    /// those. Anything downloaded by hand is untouched, whatever its age.
    static func sweep(now: Double = Date().timeIntervalSince1970,
                      disk: any AutoDownloadDisk = DownloadManager.shared,
                      place: Place = .app) {
        let dm = disk
        let owned = place.ownedByAutomation
        guard !owned.isEmpty else { return }
        let items: [PodcastAutoDownloadRules.Item] = owned.map { id in
            let stored = ListeningStore.backup(id, in: place.defaults)
            // The mark already carries the moment it was written (milliseconds).
            // No second bookkeeping for "finished when".
            let finishedAt = (ProgressMark.timestamp(stored) ?? 0) / 1000
            let duration = dm.loadCachedDetail(forItemId: id)?.media.duration ?? 0
            let finished = stored.map {
                ProgressMark.isPlayed(stored: $0, currentDuration: duration, tail: PlayedTail.seconds(forItemId: id, defaults: place.defaults))
            } ?? false
            return .init(id: id, isFinished: finished, finishedAt: finishedAt)
        }
        // The title in the player keeps its file; the next run asks again.
        let inPlayer = place.inPlayer()
        let expired = PodcastAutoDownloadRules.expired(items, ownedByAutomation: owned, now: now).filter { !inPlayer.contains($0) }
        for id in expired { dm.deleteDownload(itemId: id) }
        if !expired.isEmpty {
            Logger.library.notice("AUTODOWNLOAD swept \(expired.count) finished downloads (kept manual ones)")
        }
        // An own partial folder stays own: without its entry it would count
        // as begun by hand after a launch, and the run would not go on.
        // Before the disk was read nothing is known to be gone, and a
        // download that just began has no file yet: both stay own.
        let present = Set(owned.filter { dm.isDownloaded(itemId: $0) || dm.hasPartialDownload(itemId: $0) })
        let begun = place.begunThisSession.union(owned.filter { dm.downloadPhase(itemId: $0) != nil })
        let stillThere = PodcastAutoDownloadRules.stillOwned(owned: owned, present: present,
                                                             scanned: dm.hasScanned, begun: begun)
        place.ownedByAutomation = PodcastAutoDownloadRules.forget(
            ownedByAutomation: owned, deleted: expired, stillDownloaded: stillThere)
    }
}

/// What the automatic run asks of the downloads and does with them.
protocol AutoDownloadDisk: AnyObject {
    /// Whether the downloads on the disk were read since the launch.
    var hasScanned: Bool { get }
    func isDownloaded(itemId: String) -> Bool
    func downloadPhase(itemId: String) -> DownloadManager.DownloadPhase?
    func hasPartialDownload(itemId: String) -> Bool
    func loadCachedDetail(forItemId itemId: String) -> LibraryItemDetail?
    @discardableResult
    func download(item: LibraryItemDetail, provider: any AudioProvider, kind: DownloadKind?, wifiOnly: Bool) async -> Bool
    func deleteDownload(itemId: String)
}

extension DownloadManager: AutoDownloadDisk {}

// MARK: - Source-aware played state

/// Reduce the HTML of a description to plain text, for books, shows and
/// episodes alike: paragraph and line breaks become real breaks, every
/// other tag goes, and the characters named by number or by a common name
/// are decoded, each once. A simple cleanup,
/// not a render, which is enough for plain-text descriptions.
func htmlPlainText(_ html: String) -> String {
    var text = html
    text = text.replacingOccurrences(of: "</p>", with: "\n\n", options: .caseInsensitive)
    text = text.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.caseInsensitive, .regularExpression])
    text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
    return htmlCharactersDecoded(text).trimmingCharacters(in: .whitespacesAndNewlines)
}

/// The characters a text names by number or by a common name, in one pass
/// over the text: an escaped "&amp;lt;" stays the "&lt;" it says.
func htmlCharactersDecoded(_ text: String) -> String {
    guard text.contains("&") else { return text }
    return text.replacing(#/&(?:#([0-9]{1,7})|#[xX]([0-9a-fA-F]{1,6})|[A-Za-z][A-Za-z0-9]*);/#) { match -> String in
        let code = match.output.1.flatMap { UInt32($0) } ?? match.output.2.flatMap { UInt32($0, radix: 16) }
        let whole = String(match.output.0)
        return (code.map(htmlCharacter) ?? htmlEntityTexts[whole]) ?? whole
    }
}

/// The character of a number in HTML, nil when the number names none. The
/// numbers 128 to 159 mean the characters of Windows-1252, as browsers read
/// them; old feeds write their quotation marks so.
nonisolated private func htmlCharacter(_ code: UInt32) -> String? {
    if (0x80...0x9F).contains(code) { return String(bytes: [UInt8(code)], encoding: .windowsCP1252) }
    guard code != 0, let scalar = Unicode.Scalar(code) else { return nil }
    return String(Character(scalar))
}

/// `htmlPlainText` for a text a server may leave out (an artist's
/// biography, an album's notes): nil when there is none or nothing is left.
func htmlPlainTextOrNil(_ html: String?) -> String? {
    guard let html else { return nil }
    let text = htmlPlainText(html)
    return text.isEmpty ? nil : text
}

/// The characters descriptions name: the marks of XML, punctuation, and the
/// letters of the languages of the app. "&nbsp;" becomes a plain space, as it
/// did before; the same character by its number keeps the line together.
let htmlEntities: [(entity: String, text: String)] = [
    ("&nbsp;", " "), ("&quot;", "\""), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"),
    ("&lsquo;", "\u{2018}"), ("&rsquo;", "\u{2019}"), ("&sbquo;", "\u{201A}"),
    ("&ldquo;", "\u{201C}"), ("&rdquo;", "\u{201D}"), ("&bdquo;", "\u{201E}"),
    ("&laquo;", "\u{AB}"), ("&raquo;", "\u{BB}"), ("&lsaquo;", "\u{2039}"), ("&rsaquo;", "\u{203A}"),
    ("&ndash;", "\u{2013}"), ("&mdash;", "\u{2014}"), ("&hellip;", "\u{2026}"), ("&bull;", "\u{2022}"), ("&middot;", "\u{B7}"),
    ("&shy;", "\u{AD}"), ("&ensp;", "\u{2002}"), ("&emsp;", "\u{2003}"), ("&thinsp;", "\u{2009}"),
    ("&copy;", "\u{A9}"), ("&reg;", "\u{AE}"), ("&trade;", "\u{2122}"), ("&deg;", "\u{B0}"), ("&times;", "\u{D7}"),
    ("&euro;", "\u{20AC}"), ("&pound;", "\u{A3}"), ("&sect;", "\u{A7}"), ("&frac12;", "\u{BD}"),
    ("&iexcl;", "\u{A1}"), ("&iquest;", "\u{BF}"),
    ("&auml;", "ä"), ("&ouml;", "ö"), ("&uuml;", "ü"), ("&Auml;", "Ä"), ("&Ouml;", "Ö"), ("&Uuml;", "Ü"), ("&szlig;", "ß"),
    ("&agrave;", "à"), ("&aacute;", "á"), ("&acirc;", "â"), ("&atilde;", "ã"), ("&aring;", "å"), ("&aelig;", "æ"),
    ("&ccedil;", "ç"), ("&egrave;", "è"), ("&eacute;", "é"), ("&ecirc;", "ê"), ("&euml;", "ë"),
    ("&igrave;", "ì"), ("&iacute;", "í"), ("&icirc;", "î"), ("&iuml;", "ï"), ("&ntilde;", "ñ"),
    ("&ograve;", "ò"), ("&oacute;", "ó"), ("&ocirc;", "ô"), ("&otilde;", "õ"), ("&oslash;", "ø"),
    ("&ugrave;", "ù"), ("&uacute;", "ú"), ("&ucirc;", "û"), ("&Agrave;", "À"), ("&Eacute;", "É"), ("&Egrave;", "È"),
    ("&Ccedil;", "Ç"), ("&Aring;", "Å"), ("&Oslash;", "Ø"),
    ("&amp;", "&"),
]

private let htmlEntityTexts = Dictionary(htmlEntities.map { ($0.entity, $0.text) }) { first, _ in first }

/// "2 days ago", or "today 09:05" for an episode published ahead of time.
/// From `addedAt` (pubDate), through the one rule `EpisodeDateLine`.
func relativeDateText(_ item: LibraryItem) -> String {
    EpisodeDateLine.text(ms: item.addedAt)
}

/// "55 min" or "1 h 51 min" from the episode duration.
func durationText(_ item: LibraryItem) -> String {
    // Duration 0 is the ABSENCE
    // of a duration, not a length. Livestream rips and YouTube-bridge feeds
    // carry it often. "0 min" claimed a length nobody measured; the line
    // stays empty instead (the played/progress paths were already guarded).
    let seconds = item.media?.duration ?? 0
    guard seconds > 0 else { return "" }
    return DurationText.length(seconds: seconds)
}

/// Podcast cover (remote URL) with a fallback microphone. `thumbnailPixel`
/// forces a thumbnail of this target size (e.g. 800 px for the "Up Next" cards.
/// Sharp, but far lighter than the full decode up to ~2200 px).
@ViewBuilder
func podcastArtwork(url: URL?, size: CGFloat, corner: CGFloat, thumbnailPixel: CGFloat? = nil) -> some View {
    let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
    Group {
        if let url {
            CachedAsyncImage(url: url,
                             useThumbnail: thumbnailPixel != nil || size <= 200,
                             thumbnailMaxPixel: thumbnailPixel) { image, pixels in
                // THE podcast cover renderer: the continue card, the
                // episode page and the show header all come through here.
                // A card-sized face is alone on screen and gets the
                // blurred backdrop; a small one sits in a scrolling row.
                CoverFitting(image: image, pixelSize: pixels,
                             backdrop: size > 200 ? .blurredSelf : .neutral)
            } placeholder: {
                shape.fill(Color.secondary.opacity(0.15))
            }
        } else {
            shape.fill(Color.secondary.opacity(0.15))
                .overlay(Image(systemName: "mic").font(.title3).foregroundStyle(.secondary))
        }
    }
    .frame(width: size, height: size)
    .clipShape(shape)
}

/// The cover of the show as a corner badge on an episode tile, only when it
/// differs from the tile's own cover (otherwise it would say nothing).
nonisolated func episodeShowBadgeURL(showArtwork: String?, tileCover: URL?) -> URL? {
    guard let raw = showArtwork, let url = URL(string: raw), url != tileCover else { return nil }
    return url
}
