// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Combine
import OSLog

/// A feed episode (parsed raw from the server) that is not yet in the library
/// and can be downloaded server-side. `raw` is passed 1:1 to
/// `download-episodes` (the server expects its own feed format).
struct FeedEpisode: Identifiable {
    let id: String
    let title: String
    let publishedAt: Double
    let duration: Double
    let enclosureUrl: String
    let raw: [String: Any]
}

/// Audiobookshelf podcasts as their own source of type `.podcasts`. Unlike the
/// main ABS provider (audiobooks, raw ids) this provider namespaces its ids with
/// `abspod:<libraryItemId>:<episodeId>`. An episode is the playable unit. Uses
/// the shared `APIClient` (network/auth) and hooks into the existing sync
/// machinery via `.progressSync` → progress/played per episode sync server-side
/// across all devices.
@MainActor
final class ABSPodcastProvider: ObservableObject, AudioProvider {
    static let shared: ABSPodcastProvider = ABSPodcastProvider(upNext: PlayQueue.shared, known: ABSKnownEpisodes(database: .shared), heldUnfinished: HeldUnfinished(database: .shared, kind: .absEpisodes), answered: .shared)
    /// The app holds the one `shared`; a witness builds its own.
    init(upNext: PlayQueue?, known: ABSKnownEpisodes, heldUnfinished: HeldUnfinished, answered: AnsweredShows? = nil, server: APIClient? = nil) {
        self.server = server
        self.upNext = upNext
        self.known = known
        self.heldUnfinished = heldUnfinished
        self.answered = answered
        archivedShowIds = Set(AppStorageKeys.stringArray(Self.archiveKey) ?? [])
    }

    /// The Up Next an episode finished on the server leaves, and a new
    /// episode of a show joins by the show's choice.
    private let upNext: PlayQueue?
    /// The episode ids this device knew of each show, across starts.
    private let known: ABSKnownEpisodes
    /// The episodes the last answer named as not finished, across starts.
    private let heldUnfinished: HeldUnfinished
    /// Where the places heard without the server wait; a witness hands its own.
    var standQueue: () -> SyncQueue = { SyncQueue.shared }

    /// The server left the device (`AuthViewModel.forgetFormerServer`): the
    /// episodes it named and held unfinished are no baseline for the next
    /// server or account, neither the sets kept across starts nor this
    /// run's progress. The played marks queued for it go too: their ids name
    /// no server, and the next one may hold the same id. The marks stay on
    /// this device. The shows leave with them, or the next account would see
    /// them, and an answer still under way for the former one is dropped.
    /// `keepsMarks` where the marks queued now are of the one who stays.
    func forgetServerSets(keepsMarks: Bool = false) {
        if !keepsMarks {
            pendingPlayedWrites = [:]
            sentPositions = [:]
        }
        placesBefore = [:]
        serverTurn += 1
        awaitsServer = true
        failedAt = nil
        lastRefreshMissed = 0
        unreadFeedKeys = []
        hasPodcasts = false
        // Before the shows go: the device's search asks whether they are read.
        lastRefreshAt = nil
        replaceShows([], absToRSS: [:], rssToABS: [:], handles: [:])
        known.forget()
        heldUnfinished.forget()
        episodeProgress = [:]
        progressIsRead = false
    }

    /// The server's progress replaces the held one; an episode it finished
    /// that it held as unfinished before, in this run or the last answer of
    /// an earlier one, leaves Up Next, its RSS twin with it
    /// (`HeardElsewhere`, `equivalentIds`).
    private func adoptEpisodeProgress(_ fresh: [String: BookProgress]) {
        let finished = heldUnfinished.adopt(before: episodeProgress, after: fresh)
        episodeProgress = fresh
        progressIsRead = true
        answered?.note(fresh.keys)
        if server == nil { PodcastCloudSync.shared.serverAnswered { [weak self] in self?.progressWord(of: $0) ?? .unanswered } }
        if !finished.isEmpty { upNext?.markedPlayed(finished) }
    }

    private static let archiveKey = "abspod.archivedShows"

    /// The server this provider asks; nil asks the one the app is signed in to.
    private let server: APIClient?
    /// Keeps which shows the server named a progress of (`ServerShowRow`).
    private let answered: AnsweredShows?
    private var client: APIClient { server ?? AppSession.shared.apiClient }

    #if DEBUG
    /// Test seam: a provider of a witness's own, with its client and
    /// nothing kept across starts.
    static func witness(client: APIClient, answered: AnsweredShows? = nil) -> ABSPodcastProvider {
        ABSPodcastProvider(upNext: nil, known: ABSKnownEpisodes(database: nil),
                           heldUnfinished: HeldUnfinished(database: nil, kind: .absEpisodes), answered: answered, server: client)
    }
    #endif

    /// Counts the servers and accounts that left (`forgetServerSets`). An
    /// answer asked for before one left is dropped: it names what the
    /// former account held.
    private var serverTurn = 0
    /// A server left and nothing was asked since: the next one's shows are
    /// loaded when the sources change (`loadIfServerChanged`).
    private var awaitsServer = false

    /// The shows of the server that came after one left. Nothing to do
    /// while none is signed in, or when something asked meanwhile.
    func loadIfServerChanged() async {
        guard awaitsServer, client.holdsAccess else { return }
        await refresh()
    }

    /// Loaded shows with their episodes (for the podcast UI). Filled by
    /// `refresh()`.
    @Published private(set) var shows: [PodcastShow] = []
    /// Whether the server has podcast libraries. Drives tab visibility. Only
    /// true after a successful `refresh()`.
    @Published private(set) var hasPodcasts = false {
        // Availability flips must reach the tab bar live (the toggle's
        // refresh() probes and sets this on ANY of its paths).
        didSet { if oldValue != hasPodcasts { AppSession.shared.notifySourcesChanged() } }
    }
    /// Server progress per episode (key = `abspod:<item>:<episode>`). Basis for
    /// the played state of ABS episodes (there is nothing local for it).
    @Published private(set) var episodeProgress: [String: BookProgress] = [:]
    /// Whether the server signed in now named that progress in this run.
    private var progressIsRead = false

    /// What it said about one episode (`StandPerson.takes`).
    func progressWord(of itemId: String) -> StandPerson.ServerWord {
        progressIsRead ? .holds(episodeProgress[itemId]?.lastUpdate) : .unanswered
    }

    /// Bridge via the original feed `guid`: `abspod:` episode id ↔ `rss:` id of
    /// the same episode. So the RSS and ABS copy of an episode share one
    /// listening history (display bridge + server push).
    private var absToRSS: [String: String] = [:]
    private var rssToABS: [String: String] = [:]
    /// The feed's own handles of each episode (guid and enclosure as the
    /// feed carries them), by `abspod:` id. A foreign import matches its
    /// states on them; the episode's own fields are the server's.
    private(set) var episodeHandles: [String: ServerEpisodeHandle] = [:]
    /// Counts changes (shows/progress). Used as a `.task` id in the UI so
    /// "Up Next"/"Downloads" recompute after an ABS load or "played".
    @Published private(set) var changeToken = 0
    /// Archived shows (client-side): "end subscription" only hides, without
    /// deleting on the server. Show + history stay, reactivatable.
    @Published private(set) var archivedShowIds: Set<String> = []

    /// Shows without archived ones (for the active sections).
    var activeShows: [PodcastShow] { shows.filter { !archivedShowIds.contains($0.id) } }
    /// Only the archived shows (to reactivate).
    var archivedShows: [PodcastShow] { shows.filter { archivedShowIds.contains($0.id) } }

    /// Archive/reactivate a show (persisted, NO server interaction).
    func setArchived(_ showId: String, _ archived: Bool) {
        if archived { archivedShowIds.insert(showId) } else { archivedShowIds.remove(showId) }
        AppStorageKeys.set(Array(archivedShowIds), for: Self.archiveKey)
        changeToken += 1
        if #available(iOS 27, *) { SpotlightIndex.showsChanged() }
    }

    // MARK: - AudioProvider

    var providerId: String { "abspod" }
    var mediaTypes: Set<MediaType> { [.podcasts] }
    var keepsMarksOnDevice: Bool { false }
    func serverPlace(itemId: String) -> ServerPlace { .kept }
    var capabilities: ProviderCapabilities { [.progressSync, .downloadable, .downloadsTheOriginalFile] }
    var streamAuthHeaders: [String: String] { client.streamAuthHeaders }
    func streamAuthHeaders(forItemId itemId: String, to url: URL) -> [String: String]? {
        client.streamAuthHeaders(forItemId: itemId, to: url)
    }
    func confirmAccess() async { await client.confirmAccess() }
    /// Only when the user explicitly enabled ABS as a podcast source.
    var isAvailable: Bool { AppStorageKeys.absPodcastsActive && hasPodcasts }
    /// The server's access, read by the sign-in: its podcasts are not
    /// signed out while it could not be read.
    var accessUnknown: Bool { client.accessUnknown }

    func fetchLibraries() async throws -> [ABSLibrary] {
        try await client.fetchPodcastLibraries()
    }

    /// Library items here are the shows (not directly playable). The podcast UI
    /// loads via `refresh()`; this method is only the contract.
    func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] {
        try await client.fetchLibraryItems(libraryId: libraryId)
    }

    func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
        let (showId, episodeId) = Self.split(itemId)
        guard let episodeId else { throw ItemNotHere.episodeNotOnServer }
        return try await Self.fetchEpisodeDetail(itemId: itemId, showId: showId, episodeId: episodeId, client: client)
    }

    func serverProgress(itemId: String) async throws -> MediaProgress? {
        let (showId, episodeId) = Self.split(itemId)
        guard let episodeId else { throw ItemNotHere.episodeNotOnServer }
        return try await client.fetchEpisodeProgress(libraryItemId: showId, episodeId: episodeId)
    }

    /// The episode with the stand its server holds. The show's answer names
    /// none for its episodes, so the progress is read beside it. When that
    /// read fails the episode still starts, and the detail says that its
    /// progress is not known (`progressIsUnread`), not that there is none.
    static func fetchEpisodeDetail(itemId: String, showId: String, episodeId: String,
                                   client: APIClient) async throws -> LibraryItemDetail {
        let detail = try await client.fetchItemDetail(itemId: showId)
        guard let episode = detail.media.episodes?.first(where: { $0.id == episodeId }) else {
            throw ItemNotHere.episodeNotOnServer
        }
        do {
            let progress = try await client.fetchPodcastEpisodeProgress()[itemId]
            return episodeDetail(itemId: itemId, show: detail, episode: episode, progress: progress)
        } catch where !error.isCancellation {
            Logger.library.notice("ABSPOD detail without its progress, that did not read item=\(LogId.of(itemId), privacy: .public): \(FailureReason.of(error), privacy: .public)")
            var unread = episodeDetail(itemId: itemId, show: detail, episode: episode, progress: nil)
            unread.progressIsUnread = true
            return unread
        }
    }

    func coverURL(forItemId itemId: String) -> URL? {
        client.coverURL(forItemId: Self.split(itemId).show)   // the show's cover
    }

    func largeCoverURL(forItemId itemId: String) -> URL? {
        client.largeCoverURL(forItemId: Self.split(itemId).show)
    }

    func streamURL(forContentPath contentPath: String) -> URL? {
        client.streamURL(forContentPath: contentPath)
    }

    func fetchAllProgress() async throws -> [String: BookProgress] {
        try await client.fetchPodcastEpisodeProgress()
    }

    func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {
        let (showId, episodeId) = Self.split(itemId)
        guard let episodeId else { return }
        if !isFinished { noteSent(itemId, position: currentTime) }
        try await client.updateEpisodeProgress(
            libraryItemId: showId, episodeId: episodeId,
            currentTime: currentTime, duration: duration, isFinished: isFinished
        )
        // The later word: what a mark took out before it does not come back.
        placesBefore[itemId] = nil
    }

    /// The last position this device sent per episode, in this session, and
    /// the account it was sent for (nil where none is noted).
    private var sentPositions: [String: (position: Double, account: AccountStamp?)] = [:]

    /// One sent for somebody else is no place of this account.
    func sentPlace(itemId: String) -> Double? {
        sentPositions[itemId].flatMap { $0.account?.isCurrent() != false ? $0.position : nil }
    }

    /// Notes a position before it goes out (the player and the sync queue
    /// both send through `updateProgress`), with a waiting mark too: the
    /// server's stamp on it is no later word than that mark.
    private func noteSent(_ itemId: String, position: Double) {
        sentPositions[itemId] = (position, AccountStamp.now(.audiobookshelf))
        guard let moment = markMoment(of: itemId), !moment.sent.contains(position) else { return }
        markMoments[itemId] = moment.noting(position).stored
    }

    // ABS podcasts use no (book) bookmarks.
    func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
    func createBookmark(itemId: String, time: Double, title: String) async throws {}
    func deleteBookmark(itemId: String, time: Double) async throws {}

    // MARK: - Loading for the UI

    /// Only check whether podcast libraries exist (1 request). Drives tab
    /// visibility without loading all shows. Error/no login → false.
    func refreshAvailability() async {
        // ABS is opt-in as a podcast source. Without it enabled do NOT query the
        // server and do not assume podcasts exist.
        guard AppStorageKeys.absPodcastsActive else {
            if hasPodcasts { hasPodcasts = false }
            return
        }
        // Update ONLY on a successful response. A transient error (no net/brief
        // hiccup) must not flip `hasPodcasts` to false. Otherwise the podcast
        // tab disappears or goes empty. The failure is logged.
        let libs: [ABSLibrary]
        let turn = serverTurn
        do {
            libs = try await client.fetchPodcastLibraries()
        } catch {
            Logger.library.error("ABSPOD availability failed, kept: \(FailureReason.of(error), privacy: .public)")
            return
        }
        guard turn == serverTurn else { return }
        hasPodcasts = !libs.isEmpty
    }

    /// Timestamp of the last refresh that adopted the server's answer.
    /// Basis for the throttle below: a run that kept the stock because a
    /// fetch failed does not stamp it, so the next mount asks again.
    private var lastRefreshAt: Date?
    /// When the last refresh failed without adopting an answer: the
    /// implicit callers wait out its holdback instead of asking again.
    private var failedAt: Date?

    /// Whether the server's answer about its shows was adopted in this
    /// session. The shows are not stored, so before that an empty list
    /// says nothing about the server (`ServerHolding.unread`). With nobody
    /// signed in there is no server that could hold one.
    var showsRead: Bool { lastRefreshAt != nil || (!client.holdsAccess && !client.accessUnknown) }

    /// The server was asked for its shows and did not answer yet in this
    /// session: what the person has there is unknown.
    var didNotAnswer: Bool { !showsRead && failedAt != nil }

    /// How many shows the last refresh could not read and nothing here can
    /// name, one when the list of libraries itself did not come.
    /// A show missing from the list for that reason is still on the server,
    /// and the mirror of local subscriptions creates nothing while one is
    /// missing.
    private(set) var lastRefreshMissed = 0

    /// The feeds of shows the last refresh could not read and this device
    /// does not hold, as the list of their library names them: on the
    /// server, with nothing known of their episodes. A caller waits with
    /// these feeds alone (`ServerHolding.unread`).
    private(set) var unreadFeedKeys: Set<String> = []

    /// Whether a show missing from `shows` is missing on the server too:
    /// the last answer named every show.
    var showsReadWhole: Bool { showsRead && lastRefreshMissed == 0 }

    /// After a read that answered: the shows the person subscribed here
    /// while this server could not be read are settled against it.
    private func afterShowsRead() {
        Task { await PodcastSubscriptions.shared.settleUnchecked() }
    }

    /// The ONE way the shows change: the bridge with them, the episode
    /// handles, and the token the podcast tab recomputes on. Every caller
    /// names the handles, so shows and handles never part.
    private func replaceShows(_ next: [PodcastShow], absToRSS: [String: String], rssToABS: [String: String],
                              handles: [String: ServerEpisodeHandle]) {
        shows = next
        self.absToRSS = absToRSS
        self.rssToABS = rssToABS
        episodeHandles = handles
        changeToken += 1
        // The server's shows win over the same feed's subscription, so the
        // device's search follows them too, the first read among them.
        if #available(iOS 27, *) { SpotlightIndex.showsChanged() }
    }

    /// Throttled refresh for frequent, implicit callers (the podcast tab's
    /// mount task): skips when the catalog was loaded recently. Pull-to-refresh
    /// keeps calling `refresh()` directly for an unconditional reload.
    func refreshIfStale(maxAge: TimeInterval = 300) async {
        guard ABSPodcastRefreshRule.mayRefresh(lastRefreshAt: lastRefreshAt, failedAt: failedAt,
                                               now: Date(), maxAge: maxAge) else { return }
        await refresh()
    }

    /// Load shows + episodes of all podcast libraries. Best effort: individual
    /// failed shows are skipped, the rest stays usable. A pull that fails
    /// starts the same holdback as an implicit run, on purpose: it is the
    /// same evidence that the server does not answer now, and the tab's
    /// implicit runs wait as after any failed run.
    func refresh() async {
        // ABS is opt-in as a podcast source. Without it enabled load nothing and
        // clear the existing state (the user then uses ABS for audiobooks only).
        guard AppStorageKeys.absPodcastsActive else {
            if hasPodcasts || !shows.isEmpty {
                hasPodcasts = false
                replaceShows([], absToRSS: [:], rssToABS: [:], handles: [:])
            }
            return
        }
        let turn = serverTurn
        awaitsServer = false
        // Failed library fetch → KEEP the existing state, don't clear (this
        // refresh runs on every tab switch; a brief net hiccup would otherwise
        // empty the whole podcast tab). The failure is logged.
        let libraries: [ABSLibrary]
        do {
            libraries = try await client.fetchPodcastLibraries()
        } catch {
            Logger.library.error("ABSPOD libraries failed, shows kept: \(FailureReason.of(error), privacy: .public)")
            guard stillAsked(turn) else { return }
            if FetchHoldback.starts(after: error) { failedAt = Date() }
            // The list itself is missing: whatever it would have named. A
            // read the person left says nothing about the server.
            if !error.isCancellation { lastRefreshMissed = 1 }
            return
        }
        guard stillAsked(turn) else { return }
        guard !libraries.isEmpty else {
            // The server really has no podcast library: an answer, adopted.
            hasPodcasts = false
            replaceShows([], absToRSS: [:], rssToABS: [:], handles: [:])
            lastRefreshMissed = 0
            unreadFeedKeys = []
            lastRefreshAt = Date()
            afterShowsRead()
            return
        }
        hasPodcasts = true
        // Progress of all episodes in one go (for the played state); a
        // failure keeps the progress held and is logged.
        do {
            let progress = try await client.fetchPodcastEpisodeProgress()
            guard stillAsked(turn) else { return }
            adoptEpisodeProgress(progress)
        } catch {
            Logger.library.error("ABSPOD progress failed, kept: \(FailureReason.of(error), privacy: .public)")
        }

        let client = self.client
        let fetched = await Self.fetchShows(
            libraryIds: libraries.map(\.id),
            items: {
                try await client.fetchLibraryItems(libraryId: $0).map {
                    ListedShow(id: $0.id, feedURL: $0.media?.metadata?.feedUrl ?? "")
                }
            },
            detail: { try await client.fetchItemDetail(itemId: $0) })
        guard stillAsked(turn) else { return }
        // A read the person left says nothing about the server.
        if Task.isCancelled, fetched.failures > 0 { return }
        // A show that did not read but is known by its id keeps its held
        // version, its episodes still linked. So does every held show the
        // answer names neither as there nor as gone while a list is
        // missing: it may stand on that one.
        let failed = Set(fetched.failedShows.map { "abspod:\($0.id)" })
        let answered = Set(fetched.details.map(\.id) + fetched.goneShows).union(fetched.failedShows.map(\.id))
        let listMissing = fetched.failures > fetched.failedShows.count
        let kept = shows.filter { failed.contains($0.id) || (listMissing && !answered.contains(Self.split($0.id).show)) }
        let keptEpisodes = Set(kept.flatMap { $0.episodes.map(\.guid) })
        // Of the rest that failed, one whose feed the list names is told
        // apart by it; only one without is missing from the answer.
        let keptIds = Set(kept.map(\.id))
        let unheld = fetched.failedShows.filter { !keptIds.contains("abspod:\($0.id)") }
        lastRefreshMissed = fetched.failures - fetched.failedShows.count + unheld.filter(\.feedURL.isEmpty).count
        unreadFeedKeys = Set(unheld.filter { !$0.feedURL.isEmpty }.map { PodcastIdentity.feedKey($0.feedURL) })
        var loaded = kept
        var newAbsToRSS = absToRSS.filter { keptEpisodes.contains($0.key) }
        var newRSSToABS = rssToABS.filter { keptEpisodes.contains($0.value) }
        var newHandles = episodeHandles.filter { keptEpisodes.contains($0.key) }
        for detail in fetched.details {
            loaded.append(podcastShow(from: detail))
            // Build the feed-guid bridge → both ids (for shared history).
            let feedURL = detail.media.metadata?.feedUrl ?? ""
            guard !feedURL.isEmpty else { continue }
            let feedKey = PodcastIdentity.feedKey(feedURL)
            for ep in detail.media.episodes ?? [] {
                newHandles["abspod:\(detail.id):\(ep.id)"] = ServerEpisodeHandle(guid: ep.guid, enclosure: ep.enclosure?.url)
                guard let orig = ep.guid ?? ep.enclosure?.url, !orig.isEmpty else { continue }
                let rssId = "rss:\(feedKey):\(orig)"
                let absId = "abspod:\(detail.id):\(ep.id)"
                newAbsToRSS[absId] = rssId
                newRSSToABS[rssId] = absId
            }
        }

        if ABSPodcastRefreshRule.adopts(everyFetchAnswered: fetched.failures == 0,
                                        loadedAny: !fetched.details.isEmpty) {
            // Only an adopted refresh moves what the device knew.
            let found = known.adopt(loaded, complete: fetched.failures == 0)
            replaceShows(loaded, absToRSS: newAbsToRSS, rssToABS: newRSSToABS, handles: newHandles)
            lastRefreshAt = Date()
            afterShowsRead()
            failedAt = nil
            // After the bridge is new, so a twin already queued by its feed
            // is found.
            UpNextArrivals.take(found: found, queue: upNext)
            // The refresh is the natural reconnect point of the marks set
            // offline. Only now the two ids of an episode are linked, and
            // its length is known.
            await flushPendingPlayedWrites()
        } else if fetched.holdsBack {
            // Fetches failed and nothing came back: the stock stays, and the
            // loops that ask per feed wait out the holdback. Only a failure
            // that earns it starts one, by the same rule as the library list
            // above (`FetchHoldback.starts`); a cancellation is no failure.
            // A show deleted on the server is no failure either but an
            // answer (`FetchedShows.gone`), so a run of absences alone is
            // adopted above and never ends in neither.
            failedAt = Date()
        }
    }

    /// Whether the server a refresh began with is still the one here.
    private func stillAsked(_ turn: Int) -> Bool {
        guard turn == serverTurn else {
            Logger.library.notice("ABSPOD refresh dropped: the server left while it was asked")
            return false
        }
        return true
    }

    /// A show as the list of its library names it. The address of its feed
    /// is empty where the list carries none.
    nonisolated struct ListedShow: Sendable, Equatable {
        var id: String
        var feedURL = ""
    }

    /// What one refresh fetched: the show details that came back, how many
    /// fetches (item lists and details) failed, how many answered that
    /// their library or show is gone, and whether one of the failures earns
    /// a holdback (`FetchHoldback.starts`). A gone fetch is an answer, not a
    /// failure: the server said what it holds.
    nonisolated struct FetchedShows: Sendable {
        var details: [LibraryItemDetail]
        var failures: Int
        var holdsBack = false
        var gone = 0
        /// The shows a library named whose detail did not read; those gone
        /// are not among them.
        var failedShows: [ListedShow] = []
        /// The shows a library named and the server then said are gone, by
        /// the server's id.
        var goneShows: [String] = []
    }

    /// The item ids of every library, then their details in parallel,
    /// batched (at most five at once; serial was noticeably slow with many
    /// shows). Every failed fetch is logged with its reason and counted, so
    /// an empty answer can be told from "nothing came through"; a fetch that
    /// answers "gone" counts as an answer (`gone`).
    nonisolated static func fetchShows(
        libraryIds: [String],
        items: @escaping @Sendable (String) async throws -> [ListedShow],
        detail: @escaping @Sendable (String) async throws -> LibraryItemDetail
    ) async -> FetchedShows {
        var failures = 0
        var holdsBack = false
        var gone = 0
        var listed: [ListedShow] = []
        for libraryId in libraryIds {
            do {
                listed.append(contentsOf: try await items(libraryId))
            } catch {
                if FreeCatalog.isGone(error) { gone += 1 } else { failures += 1 }
                if FetchHoldback.starts(after: error) { holdsBack = true }
                Logger.library.error("ABSPOD items failed library=\(LogId.of(libraryId), privacy: .public): \(FailureReason.of(error), privacy: .public)")
            }
        }
        var details: [LibraryItemDetail] = []
        var failedShows: [ListedShow] = []
        var goneShows: [String] = []
        var i = 0
        while i < listed.count {
            let batch = listed[i..<min(i + 5, listed.count)]
            i += 5
            let results = await withTaskGroup(of: (ListedShow, Result<LibraryItemDetail, Error>).self) { group in
                for show in batch {
                    group.addTask {
                        do {
                            // The answer goes into a `let` before the tuple (`ToolSourceFormFenceTests`).
                            let loaded = try await detail(show.id)
                            return (show, .success(loaded))
                        } catch { return (show, .failure(error)) }
                    }
                }
                var out: [(ListedShow, Result<LibraryItemDetail, Error>)] = []
                for await result in group { out.append(result) }
                return out
            }
            for (show, result) in results {
                switch result {
                case .success(let loaded):
                    details.append(loaded)
                case .failure(let error):
                    if FreeCatalog.isGone(error) {
                        gone += 1
                        goneShows.append(show.id)
                    } else {
                        failures += 1
                        failedShows.append(show)
                    }
                    if FetchHoldback.starts(after: error) { holdsBack = true }
                    Logger.library.error("ABSPOD detail failed item=\(LogId.of(show.id), privacy: .public): \(FailureReason.of(error), privacy: .public)")
                }
            }
        }
        return FetchedShows(details: details, failures: failures, holdsBack: holdsBack, gone: gone,
                            failedShows: failedShows, goneShows: goneShows)
    }

    /// Equivalent ids of the same episode across both sources (self + bridge).
    func equivalentIds(_ id: String) -> [String] {
        if id.hasPrefix("abspod:"), let rss = absToRSS[id] { return [id, rss] }
        if id.hasPrefix("rss:"), let abs = rssToABS[id] { return [id, abs] }
        return [id]
    }

    /// The matching `abspod:` server episode for an `rss:` episode (if on server).
    func bridgedABSId(forRSS id: String) -> String? { rssToABS[id] }

    #if DEBUG
    /// Test seam: one bridged episode with the server's progress for it, as
    /// a refresh leaves them; nil takes the bridge and the progress away.
    func testBridge(rss rssId: String, abs absId: String, progress: BookProgress?) {
        absToRSS[absId] = progress == nil ? nil : rssId
        rssToABS[rssId] = progress == nil ? nil : absId
        episodeProgress[absId] = progress
    }
    #endif

    /// Push local (RSS) listening history to the matching server episodes. Only
    /// where the local state is newer than the server. Idempotent. Re-pull the
    /// server progress after the push. Applies only to episodes that exist on
    /// the server (downloaded); older ones stay via local+iCloud.
    func pushLocalHistoryToServer() async {
        // The server's progress is read first: a local stand goes only over
        // one the server holds now, never over one held from before a
        // failed read (`ForeignServerProgress.mayPush`).
        // Whose history it is and whose episodes: the next access holds
        // before the shows of the account that left are forgotten.
        let turn = serverTurn, round = AccountRound(.audiobookshelf)
        let fresh = await freshEpisodeProgress() != nil
        if !fresh { Logger.library.notice("ABSPOD history push held: the server's progress did not read") }
        var didPush = false
        for (absId, rssId) in absToRSS {
            guard turn == serverTurn, round.holds else { return }
            guard let arr = ListeningStore.backup(rssId),
                  arr.count >= 2 else { continue }
            let localTs = arr[1]
            let serverTs = episodeProgress[absId]?.lastUpdate ?? -1
            guard ForeignServerProgress.mayPush(localTs: localTs, serverTs: serverTs, fresh: fresh) else { continue }

            let (showId, episodeId) = Self.split(absId)
            guard let episodeId,
                  let ep = shows.first(where: { $0.id == "abspod:\(showId)" })?
                      .episodes.first(where: { $0.guid == absId }) else { continue }
            let duration = ep.duration
            // The one form of a write to the server, as the import sends it.
            let write = ForeignServerProgress.write(arr, duration: duration)
            do {
                try await client.updateEpisodeProgress(
                    libraryItemId: showId, episodeId: episodeId,
                    currentTime: write.time, duration: duration, isFinished: write.finished
                )
                didPush = true
            } catch {
                Logger.library.error("ABSPOD history push failed item=\(LogId.of(absId), privacy: .public): \(FailureReason.of(error), privacy: .public)")
            }
        }
        if didPush { await refreshProgress() }
    }

    /// Only re-pull the server progress (after playback/"mark as played").
    func refreshProgress() async {
        _ = await freshEpisodeProgress()
    }

    /// The server progress read now, or nil when the read failed. A failed
    /// request (offline!) KEEPS the cached server state and does not count
    /// the token: the surface would show the old state as a fresh one.
    func freshEpisodeProgress() async -> [String: BookProgress]? {
        let turn = serverTurn
        do {
            let fresh = try await client.fetchPodcastEpisodeProgress()
            guard stillAsked(turn) else { return nil }
            adoptEpisodeProgress(fresh)
            changeToken += 1
            return episodeProgress
        } catch {
            Logger.library.error("ABSPOD progress refresh failed, kept: \(FailureReason.of(error), privacy: .public)")
            return nil
        }
    }

    /// Writes one episode's progress, for a foreign import.
    func writeEpisodeProgress(_ itemId: String, time: Double, duration: Double, finished: Bool) async throws {
        let (showId, episodeId) = Self.split(itemId)
        guard let episodeId else { throw ForeignServerSideError.notAServerEpisode }
        try await client.updateEpisodeProgress(libraryItemId: showId, episodeId: episodeId,
                                               currentTime: time, duration: duration, isFinished: finished)
    }

    // MARK: - Pending played-writes (offline retry)

    /// Server writes that failed (usually offline). itemId → target state.
    /// Persisted so the intent survives an app kill; flushed on the next
    /// catalog refresh (tab entry / reconnect path).
    private var pendingPlayedWrites: [String: Bool] {
        get { (AppStorageKeys.dictionary(AppStorageKeys.absPendingPlayedWrites) as? [String: Bool]) ?? [:] }
        set {
            CorruptStore.setAsideUnlessTable(of: Bool.self, defaultsKey: AppStorageKeys.absPendingPlayedWrites,
                                             defaults: AppStorageKeys.store, label: "ABS pending played writes")
            AppStorageKeys.set(newValue, for: AppStorageKeys.absPendingPlayedWrites)
            markMoments = ABSPlayedWriteRetry.moments(markMoments, of: newValue)
        }
    }

    /// What stood when each queued mark was set, by its item id
    /// (`ABSPlayedWriteRetry.Moment`). Beside the queue, whose form an older
    /// build reads; a mark queued by one has none here.
    private var markMoments: [String: [Double]] {
        get { (AppStorageKeys.dictionary(AppStorageKeys.absPendingPlayedMoments) as? [String: [Double]]) ?? [:] }
        set {
            CorruptStore.setAsideUnlessTable(of: [Double].self, defaultsKey: AppStorageKeys.absPendingPlayedMoments,
                                             defaults: AppStorageKeys.store, label: "ABS moments of played marks")
            AppStorageKeys.set(newValue, for: AppStorageKeys.absPendingPlayedMoments)
        }
    }

    private func markMoment(of itemId: String) -> ABSPlayedWriteRetry.Moment? {
        markMoments[itemId].flatMap { ABSPlayedWriteRetry.Moment(stored: $0) }
    }

    /// Queues a mark the server did not take, or takes one that landed out
    /// (`played` nil). A mark set after this one stays: of two requests on
    /// their way the earlier one may end last.
    private func queueMark(_ itemId: String, played: Bool?, moment: ABSPlayedWriteRetry.Moment) {
        queueMarks([itemId: moment], played: played)
    }

    /// The same for the marks of one act, in one write.
    private func queueMarks(_ marks: [String: ABSPlayedWriteRetry.Moment], played: Bool?) {
        var moments = markMoments
        let due = marks.filter { id, moment in (moments[id]?.first ?? 0) <= moment.at }
        guard !due.isEmpty else { return }
        var queue = pendingPlayedWrites
        for (id, moment) in due {
            queue[id] = played
            moments[id] = moment.stored
        }
        pendingPlayedWrites = queue
        if played != nil { markMoments = moments }
    }

    /// The last mark per episode whose request has no answer yet.
    private var marksOnTheirWay: [String: Bool] = [:]

    /// The mark has its answer; one set after it stays noted.
    private func markIsThrough(_ itemId: String, _ played: Bool) {
        if marksOnTheirWay[itemId] == played { marksOnTheirWay[itemId] = nil }
    }

    /// What stands when a mark is set now. An earlier one still on its way is
    /// noted with it: it can reach the server after this one was set and is no
    /// later word.
    private func momentOfAMark(_ itemId: String) -> ABSPlayedWriteRetry.Moment {
        let onItsWay = marksOnTheirWay[itemId].map(ABSPlayedWriteRetry.ownMark)
        return ABSPlayedWriteRetry.Moment(at: Date().timeIntervalSince1970 * 1000, knownServerMs: episodeProgress[itemId]?.lastUpdate,
                                          sent: [sentPlace(itemId: itemId), onItsWay].compactMap { $0 })
    }

    /// The place that waited when a mark took its turn in the queue. In
    /// memory only.
    private var placesBefore: [String: SyncQueue.PendingUpdate] = [:]

    /// The server refused the last mark of the episode for good: what it
    /// took out of the queue waits there again.
    private func givePlaceBack(of itemId: String) async {
        guard let place = placesBefore.removeValue(forKey: itemId) else { return }
        await standQueue().putBack(place, of: itemId)
    }

    /// Retry queued played-writes; successful ones leave the queue. Until
    /// the shows are read the marks wait: the stand a mark made may lie
    /// under the id of the feed's copy, which only the read links.
    func flushPendingPlayedWrites() async {
        // The marks from before a sign-in come back into the queue once its
        // person is known to be the same (`LeftAccounts`).
        if server == nil { await AppSession.shared.authViewModel.learnUser() }
        // Signed out they stay noted for the one who left.
        if client.holdsAccess { LeftAccounts(defaults: AppStorageKeys.store).settleMarks() }
        let pending = pendingPlayedWrites
        let stood = markMoments.compactMapValues(\.first)
        /// Whether the queue still holds the wish this flush read, by its
        /// moment: a later one can say the same.
        func isAsRead(_ itemId: String) -> Bool {
            pendingPlayedWrites[itemId] == pending[itemId] && markMoments[itemId]?.first == stood[itemId]
        }
        guard !pending.isEmpty, showsRead else { return }
        /// Those the server refused for good.
        var refused: Set<String> = []
        // The ids that left the queue in this flush; the queue is written
        // back from what it holds then (`ABSPlayedWriteRetry.remaining`), so
        // a mark set while a request waited stays.
        var settled: Set<String> = []
        // All of them are of the one Audiobookshelf account.
        let account = pending.keys.first.flatMap { MusicAccountSwitch.stored(for: $0) }
        let stamp = AccountStamp.now(.audiobookshelf)
        let turn = serverTurn
        // Marks that came along to this address: a younger place there wins
        // (`LeftAccounts.movedMarks`). The place of a mark may be kept under
        // the id of the feed's episode; without one any place there is younger.
        func markedAt(_ itemId: String) -> Double {
            [itemId, absToRSS[itemId]].compactMap { $0.flatMap { ProgressMark.timestamp(ListeningStore.backup($0)) } }.max() ?? 0
        }
        let left = LeftAccounts(defaults: AppStorageKeys.store)
        // A sign-in or a sign-out meanwhile noted the whole queue for the
        // person who left, also what was sent for them by then.
        defer { if let stamp { left.landed(pending.filter { settled.contains($0.key) }, stood: stood, for: stamp) } }
        let fromBefore = left.movedMarks.intersection(pending.keys)
        // A mark goes only over a stand the server holds now, never over
        // one that came after it.
        let held: [String: BookProgress]
        do {
            held = try await client.fetchPodcastEpisodeProgress()
        } catch {
            Logger.library.notice("ABSPOD played marks wait: the server's progress did not read: \(FailureReason.of(error), privacy: .public)")
            return
        }
        for (itemId, played) in pending {
            // The marks of a server that left go to no other one.
            guard turn == serverTurn else { return }
            // Nor to a sign-in nobody can place yet: it noted them, they wait.
            guard !MusicAccountSwitch.isLeft(account, now: MusicAccountSwitch.stored(for: itemId)) else { return }
            // A mark set since, or on its way now, is the later wish.
            guard isAsRead(itemId), marksOnTheirWay[itemId] == nil else { continue }
            if fromBefore.contains(itemId), let there = held[itemId], there.lastUpdate > markedAt(itemId) {
                settled.insert(itemId)
                continue
            }
            let item = libraryItem(forEpisodeId: itemId)
            // An episode of a show the last read missed waits with it, also
            // when the list of its library named the show.
            guard item != nil || (lastRefreshMissed == 0 && unreadFeedKeys.isEmpty) else { continue }
            let duration = item?.media?.duration ?? 0
            // The newest stand of this device, under the episode's own id or its feed's.
            let stand = ProgressMark.newestStand(among: equivalentIds(itemId)) { ListeningStore.backup($0) }
                .flatMap { ListeningStore.backup($0.id) }
            let readsPlayed = ProgressMark.state(stored: stand, currentDuration: duration,
                                                 tail: PlayedTail.seconds(forItemId: itemId)) == .played
            guard ABSPlayedWriteRetry.stillMeant(played, moment: markMoment(of: itemId), stand: stand,
                                                 readsPlayed: readsPlayed, server: held[itemId]) else {
                settled.insert(itemId)
                Logger.library.notice("ABSPOD played mark dropped, a later stand replaced it: \(LogId.of(itemId), privacy: .public)")
                continue
            }
            let (showId, episodeId) = Self.split(itemId)
            guard let episodeId else { settled.insert(itemId); continue }
            marksOnTheirWay[itemId] = played
            defer { markIsThrough(itemId, played) }
            do {
                try await client.updateEpisodeProgress(
                    libraryItemId: showId, episodeId: episodeId,
                    currentTime: played ? duration : 0, duration: duration, isFinished: played
                )
                settled.insert(itemId)
            } catch {
                // A network outage, a server error, a pause or a sign-in
                // problem keeps the entry; a refusal for good (the episode is
                // gone, the write is rejected) drops it, said in the log. The
                // person's mark stays on this device either way.
                if !ABSPlayedWriteRetry.keeps(status: Self.refusalStatus(error)) {
                    settled.insert(itemId)
                    refused.insert(itemId)
                }
                Logger.library.error("ABSPOD played write failed item=\(LogId.of(itemId), privacy: .public) kept=\(ABSPlayedWriteRetry.keeps(status: Self.refusalStatus(error)), privacy: .public): \(FailureReason.of(error), privacy: .public)")
            }
        }
        // The last request waited too: the queue may be the next person's.
        guard stamp?.isCurrent() != false else { return }
        // A mark that landed settles it, also with a later one waiting.
        for itemId in settled.subtracting(refused) { placesBefore[itemId] = nil }
        settled = settled.filter(isAsRead)
        pendingPlayedWrites = ABSPlayedWriteRetry.remaining(sent: pending, settled: settled,
                                                            current: pendingPlayedWrites)
        left.movedMarks.subtract(settled)
        for itemId in refused where pendingPlayedWrites[itemId] == nil { await givePlaceBack(of: itemId) }
        if !settled.isEmpty { await refreshProgress() }
    }

    // MARK: - Management (create / remove subscription)

    /// The switch of the server signed in now, for everything private that
    /// goes there.
    private var takesPrivateFeeds: Bool {
        AppStorageKeys.absPrivateFeeds(server: AppStorageKeys.string(AppStorageKeys.absSignedInServer) ?? "")
    }

    /// The cover as far as it may go to the server
    /// (`PodcastSubscriptionSync.coverGoes`), which shows its address to
    /// every user of the library.
    private static func going(_ cover: String?, includePrivate: Bool) -> String? {
        guard let cover, !cover.isEmpty else { return nil }
        guard !PodcastSubscriptionSync.coverGoes(cover, includePrivate: includePrivate) else { return cover }
        Logger.library.notice("ABSPOD cover stays here: its address carries access")
        return nil
    }

    /// Subscribe to a podcast on the server (feed → create → reload). Returns
    /// `nil` on success, otherwise the sentence for the person; the failed
    /// step and its measured reason go to the log line (so there's no blind
    /// guessing at the untested endpoint), never to the page.
    /// - Parameter coverURL: optional high-resolution feed cover (our
    ///   `itunes:image`). Set server-side after creation because ABS often takes
    ///   the smaller RSS `<image>` on import.
    func subscribeOnServer(feedURL: String, coverURL: String? = nil,
                           autoDownload: Bool = true) async -> String? {
        let round = AccountRound(.audiobookshelf), includePrivate = takesPrivateFeeds
        do {
            guard let library = try await client.fetchPodcastLibraries().first else {
                Logger.library.error("ABSPOD new show step=libraries: no podcast library on the server")
                return String(localized: "This server has no podcast library.")
            }
            var metadata: PodcastFeedMetadata
            do { metadata = try await client.fetchPodcastFeed(rssFeed: feedURL) }
            catch {
                Logger.library.error("ABSPOD new show step=podcasts/feed failed: \(Self.logReason(error), privacy: .public)")
                return Self.serverSentence(error)
            }

            // Folders usually come with the list endpoint; otherwise detail.
            var folders = library.folders ?? []
            if folders.isEmpty {
                do { folders = try await client.fetchLibraryFolders(libraryId: library.id) }
                catch {
                    Logger.library.error("ABSPOD new show step=libraries/id failed: \(Self.logReason(error), privacy: .public)")
                    return Self.serverSentence(error)
                }
            }
            guard let folder = folders.first, let folderPath = folder.fullPath else {
                Logger.library.error("ABSPOD new show step=folders: no folder in the podcast library")
                return String(localized: "This library has no folder to import into.")
            }

            metadata.image = Self.going(metadata.image, includePrivate: includePrivate)
            let title = Self.sanitizePathComponent(metadata.title ?? "Podcast")
            let path = (folderPath as NSString).appendingPathComponent(title)
            // The library and its folder are of the account that was asked.
            guard round.holds else {
                Logger.library.notice("ABSPOD new show not created: the account was replaced while the feed was read")
                return ErrorSentence.of(SignInLeft())
            }
            do {
                try await client.createPodcast(libraryId: library.id, folderId: folder.id,
                                               path: path, metadata: metadata, autoDownload: autoDownload)
            } catch {
                Logger.library.error("ABSPOD new show step=POST podcasts failed: \(Self.logReason(error), privacy: .public)")
                return Self.serverSentence(error)
            }

            await refresh()
            guard round.holds else { return nil }
            // Push the high-resolution feed cover (prefer our itunes:image;
            // otherwise the one from the server feed response).
            await pushHighResCover(feedURL: feedURL, cover: Self.going(coverURL, includePrivate: includePrivate) ?? metadata.image)
            return nil
        } catch {
            Logger.library.error("ABSPOD new show step=libraries failed: \(Self.logReason(error), privacy: .public)")
            return Self.serverSentence(error)
        }
    }

    /// Lift the cover of an existing server show to a high-resolution feed
    /// cover. Best effort.
    func updateShowCover(showId: String, coverURL: String) async {
        guard showId.hasPrefix("abspod:"), let coverURL = Self.going(coverURL, includePrivate: takesPrivateFeeds) else { return }
        let itemId = String(showId.dropFirst("abspod:".count))
        do {
            try await client.updateItemCover(itemId: itemId, coverURL: coverURL)
        } catch {
            Logger.library.notice("ABSPOD cover not lifted show=\(LogId.of(itemId), privacy: .public): \(FailureReason.of(error), privacy: .public)")
        }
    }

    /// Apply the given cover to the freshly created show (found again by feed
    /// URL). Best effort. If it fails, the ABS cover stays.
    private func pushHighResCover(feedURL: String, cover: String?) async {
        guard let cover, !cover.isEmpty else { return }
        let norm = PodcastIdentity.normalizeFeedURL(feedURL)
        guard let show = shows.first(where: {
            PodcastIdentity.normalizeFeedURL($0.feedURL) == norm
        }) else { return }
        let itemId = String(show.id.dropFirst("abspod:".count))
        do {
            try await client.updateItemCover(itemId: itemId, coverURL: cover)
        } catch {
            Logger.library.notice("ABSPOD cover not pushed show=\(LogId.of(itemId), privacy: .public): \(FailureReason.of(error), privacy: .public)")
        }
    }

    /// The sentence a failed subscribe or episode download hands back. A
    /// refusal by the server is worded by its meaning, with its status
    /// behind the sentence (`ErrorSentence.with`); any other failure keeps
    /// its own sentence.
    nonisolated static func serverSentence(_ error: Error) -> String {
        guard let status = refusalStatus(error) else { return ErrorSentence.of(error) }
        let sentence = StatusMeaning.from(status: status) == .signIn
            ? String(localized: "Your server rejected the saved sign-in.")
            : String(localized: "The server refused the request.")
        return ErrorSentence.with(sentence, code: status)
    }

    /// The measured reason of a failed server step for the log line: the
    /// status of a refusal (the error type alone would not name it),
    /// otherwise the error's kind.
    nonisolated static func logReason(_ error: Error) -> String {
        refusalStatus(error).map { "HTTP \($0)" } ?? FailureReason.of(error)
    }

    /// The HTTP status of a refusal by the server, nil when no answer came.
    nonisolated static func refusalStatus(_ error: Error) -> Int? {
        if case APIError.http(let status, _) = error { return status }
        return nil
    }

    /// Feed episodes of an ABS show that are NOT yet on the server (loadable).
    /// Matched by `HeldFeedEntries`.
    /// A feed the server could not read is a failure, never an empty list.
    func availableEpisodes(for show: PodcastShow) async -> FetchAnswer<[FeedEpisode]> {
        guard !show.feedURL.isEmpty else { return .value([]) }
        let raw: [[String: Any]]
        do {
            raw = try await client.fetchFeedEpisodes(rssFeed: show.feedURL)
        } catch {
            Logger.library.error("ABSPOD feed episodes failed: \(FailureReason.of(error), privacy: .public)")
            return .from(error)
        }
        let feed = raw.map { dict in
            let publishedAt = (dict["publishedAt"] as? Double)
                ?? (dict["publishedAt"] as? Int).map(Double.init) ?? 0
            return FeedEntry(title: (dict["title"] as? String) ?? "", guid: dict["guid"] as? String,
                             enclosure: (dict["enclosure"] as? [String: Any])?["url"] as? String, publishedAt: publishedAt)
        }
        let held = HeldFeedEntries(held: show.episodes.map {
            let handle = episodeHandles[$0.guid]
            return FeedEntry(title: $0.title, guid: handle?.guid, enclosure: handle?.enclosure, publishedAt: $0.pubDate)
        }, feed: feed)
        let missing = zip(raw, feed).compactMap { dict, entry -> FeedEpisode? in
            guard !entry.title.isEmpty, let enclosure = entry.enclosure, !held.contains(entry) else { return nil }
            let duration = (dict["duration"] as? Double)
                ?? (dict["duration"] as? Int).map(Double.init) ?? 0
            return FeedEpisode(id: held.guid(of: entry) ?? enclosure, title: entry.title, publishedAt: entry.publishedAt,
                               duration: duration, enclosureUrl: enclosure, raw: dict)
        }
        return .value(missing.sorted { $0.publishedAt < $1.publishedAt })   // oldest first ("from the start")
    }

    /// Have a selected feed episode downloaded server-side. `nil` = ok.
    func downloadEpisode(showId: String, episode: FeedEpisode) async -> String? {
        do {
            try await client.downloadEpisodes(libraryItemId: Self.split(showId).show, episodes: [episode.raw])
            return nil
        } catch {
            Logger.library.error("ABSPOD episode download failed: \(Self.logReason(error), privacy: .public)")
            return Self.serverSentence(error)
        }
    }

    /// The server episodes of a show as this source holds them now.
    func episodes(ofShow showId: String) -> [PodcastEpisode] {
        shows.first { $0.id == showId }?.episodes ?? []
    }

    /// Which of a show's server episodes the download made. The server's
    /// `audioURL` is its own path, not the feed's enclosure, so the title
    /// leads; of several episodes with that title, one that stood on the
    /// server before the download (`before`) never is it, and of the rest
    /// the publication date nearest the feed's decides. Nil while the new
    /// one is not there yet: the poll asks again.
    nonisolated static func serverEpisodeId(in episodes: [PodcastEpisode], title: String,
                                            publishedAt: Double, before: Set<String>) -> String? {
        episodes.filter { $0.title == title && !before.contains($0.guid) }
            .min { abs($0.pubDate - publishedAt) < abs($1.pubDate - publishedAt) }?.guid
    }

    /// DELETE a show on the server (removes everything server-side incl.
    /// history. Only for the explicit "delete permanently" action, not archive).
    /// Nil when the server took it; otherwise the error, so the page can stay
    /// and say why instead of closing as if it were gone.
    func deleteShowOnServer(showId: String) async -> Error? {
        do {
            try await client.deleteLibraryItem(itemId: Self.split(showId).show)
            await refresh()
            return nil
        } catch {
            Logger.library.error("ABSPOD show delete failed: \(FailureReason.of(error), privacy: .public)")
            return error
        }
    }

    /// Replace invalid path characters for the server folder name.
    private static func sanitizePathComponent(_ s: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|")
        let cleaned = s.components(separatedBy: invalid).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Podcast" : cleaned
    }

    /// A mark that waits for the server, nil once it landed, where its person
    /// is: in the queue while they are signed in, else with those who left
    /// (`LeftAccounts.keep`). Signed out the queue is emptied for the next one.
    /// Without a noted sign-in the turn of the server decides. In the queue a
    /// mark set after this one stays, by its `moment`.
    private func keepMark(_ mark: Bool?, of itemId: String, moment: ABSPlayedWriteRetry.Moment, for account: AccountStamp?, turn: Int) {
        guard let account else {
            if turn == serverTurn { queueMark(itemId, played: mark, moment: moment) }
            return
        }
        // An access that cannot be read now is no sign-out.
        if account.isCurrent(), client.holdsAccess || client.accessUnknown {
            queueMark(itemId, played: mark, moment: moment)
        } else {
            LeftAccounts(defaults: AppStorageKeys.store).keep(mark, of: itemId, for: account, moment: moment.stored)
        }
    }

    /// Whether a mark has somebody it goes to or waits for: the account noted
    /// at the server, or an access, also one that cannot be read now. Without
    /// both it would wait for whoever signs in next.
    private func isOwedAMark(_ account: AccountStamp?) -> Bool {
        account != nil || client.holdsAccess || client.accessUnknown
    }

    /// Marks the episodes of one act. All of them stand in the queue before
    /// the first goes out: what the app does not get through goes with the
    /// next refresh, and the progress is read for all of them together.
    func setPlayed(_ items: [LibraryItem], _ played: Bool) async {
        let ids = Set(items.map(\.id).filter { Self.split($0).episode != nil })
        let (account, turn) = (AccountStamp.now(.audiobookshelf), serverTurn)
        guard isOwedAMark(account) else { return }
        let left = LeftAccounts(defaults: AppStorageKeys.store), queue = standQueue()
        for id in ids { left.dropMarks(of: id) }
        let moments = Dictionary(uniqueKeysWithValues: ids.map { ($0, momentOfAMark($0)) })
        // Signed out the marks wait for the one who left; an access that
        // cannot be read now is no sign-out.
        if let account, !client.holdsAccess, !client.accessUnknown {
            for (id, moment) in moments { left.keep(played, of: id, for: account, moment: moment.stored) }
            return
        }
        queueMarks(moments, played: played)
        // The places that wait now are older than the marks; one heard from
        // here on is newer and stays.
        let places = ids.compactMap { id in queue.pendingUpdate(itemId: id).map { (id: id, before: $0) } }
        for place in places { placesBefore[place.id] = place.before }
        for place in places { await queue.remove(itemId: place.id, ifStill: place.before) }
        guard turn == serverTurn else { return }
        await flushPendingPlayedWrites()
    }

    /// Mark an episode (un)played on the server and re-pull progress. The
    /// mark stands in the queue before it goes out: an end of the app before
    /// the answer leaves it to the next refresh.
    func setPlayed(_ item: LibraryItem, _ played: Bool) async {
        let (showId, episodeId) = Self.split(item.id)
        guard let episodeId else { return }
        // Whose mark it is, before the request.
        let (account, turn) = (AccountStamp.now(.audiobookshelf), serverTurn)
        guard isOwedAMark(account) else { return }
        LeftAccounts(defaults: AppStorageKeys.store).dropMarks(of: item.id)
        let duration = item.media?.duration ?? 0
        // The place that waited when the mark was set; one heard while it is
        // on its way is newer and stays. Asked before, not by the moments:
        // a stand's can follow a server's clock that runs ahead.
        let queue = standQueue()
        let queuedBefore = queue.pendingUpdate(itemId: item.id)
        let moment = momentOfAMark(item.id)
        marksOnTheirWay[item.id] = played
        defer { markIsThrough(item.id, played) }
        keepMark(played, of: item.id, moment: moment, for: account, turn: turn)
        // The older place would reach the server before a mark that waits
        // and look like the later word.
        if let queuedBefore {
            placesBefore[item.id] = queuedBefore
            await queue.remove(itemId: item.id, ifStill: queuedBefore)
            // Another person signed in meanwhile: the mark waits for its own.
            guard turn == serverTurn, account?.isCurrent() != false else { return }
        }
        /// The mark waits no more, neither here nor in the note a sign-out
        /// meanwhile made of the queue.
        func settle() {
            keepMark(nil, of: item.id, moment: moment, for: account, turn: turn)
            if let account {
                LeftAccounts(defaults: AppStorageKeys.store).landed([item.id: played], stood: [item.id: moment.at], for: account)
            }
        }
        do {
            try await client.updateEpisodeProgress(
                libraryItemId: showId, episodeId: episodeId,
                currentTime: played ? duration : 0, duration: duration, isFinished: played
            )
            settle()
            if turn == serverTurn { placesBefore[item.id] = nil }
        } catch {
            // Offline or server down: the mark waits and is retried on the
            // next refresh, and one whose person left waits for them; a
            // refusal for good is said and takes it out. The mark itself
            // stands on this device either way.
            let keeps = ABSPlayedWriteRetry.keeps(status: Self.refusalStatus(error))
            if keeps {
                // Gone from the queue only when a sign-in took it meanwhile.
                if markMoments[item.id]?.first != moment.at {
                    keepMark(played, of: item.id, moment: moment, for: account, turn: turn)
                }
            } else {
                settle()
                // A later mark that waits still stands over that place.
                if turn == serverTurn, pendingPlayedWrites[item.id] == nil { await givePlaceBack(of: item.id) }
            }
            Logger.library.error("ABSPOD mark played failed item=\(LogId.of(item.id), privacy: .public) queued=\(keeps, privacy: .public): \(FailureReason.of(error), privacy: .public)")
        }
        await refreshProgress()
    }

    /// Played state of an ABS episode from the server progress.
    /// `tail` nil is the person's own; 0 asks for the true end (the
    /// server's finished flag still counts).
    func state(forEpisodeId itemId: String, duration: Double, tail: Double? = nil) -> EpisodePlayState {
        guard let bp = episodeProgress[itemId] else { return .unplayed }
        return ProgressMark.serverState(isFinished: bp.isFinished, fraction: bp.fraction, duration: duration,
                                        tail: tail ?? PlayedTail.seconds(forItemId: itemId))
    }

    /// Single episode as a LibraryItem from the loaded cache (for
    /// resume/restore). Synchronous, no network.
    func libraryItem(forEpisodeId itemId: String) -> LibraryItem? {
        for show in shows {
            if let episode = show.episodes.first(where: { $0.guid == itemId }) {
                return podcastLibraryItem(show: show, episode: episode)
            }
        }
        return nil
    }

    // MARK: - Mapping

    /// Split `abspod:<showId>:<episodeId>`. ABS ids contain no colons, so
    /// maxSplits 2 is unambiguous.
    private static func split(_ itemId: String) -> (show: String, episode: String?) {
        let parts = itemId.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count >= 2, parts[0] == "abspod" else { return (itemId, nil) }
        return (String(parts[1]), parts.count >= 3 ? String(parts[2]) : nil)
    }

    private func podcastShow(from detail: LibraryItemDetail) -> PodcastShow {
        let meta = detail.media.metadata
        let episodes = (detail.media.episodes ?? []).map { ep in
            PodcastEpisode(
                guid: "abspod:\(detail.id):\(ep.id)",
                title: ep.title ?? String(localized: "Untitled Episode"),
                audioURL: ep.audioTrack?.contentUrl ?? "",
                pubDate: ep.publishedAt ?? 0,
                duration: ep.duration ?? ep.audioTrack?.duration ?? 0,
                description: ep.description,
                imageURL: nil
            )
        }
        return PodcastShow(
            id: "abspod:\(detail.id)",
            title: meta?.title ?? "",
            author: meta?.authorName,
            // Cover goes via coverURL(forItemId:). Pass it as a string here too
            // so the pure URL accesses of the RSS UI (ShowTile) work as well.
            artworkURL: client.coverURL(forItemId: detail.id)?.absoluteString,
            description: meta?.description,
            feedURL: meta?.feedUrl ?? "",
            episodes: episodes
        )
    }

    /// Server detail of a show + episode → LibraryItemDetail of the episode.
    private static func episodeDetail(itemId: String, show: LibraryItemDetail, episode: ABSPodcastEpisode,
                                      progress: BookProgress?) -> LibraryItemDetail {
        let track = episode.audioTrack.map {
            ABSAudioTrack(index: 0, startOffset: nil,
                          duration: episode.duration ?? $0.duration,
                          contentUrl: $0.contentUrl, metadata: $0.metadata)
        }
        let media = LibraryItemMedia(
            metadata: LibraryItemMetadata(
                title: episode.title,
                authorName: show.media.metadata?.title,   // show title as "author"
                narratorName: nil,
                seriesName: show.media.metadata?.title,
                genres: nil,
                publishedYear: nil,
                description: episode.description
            ),
            duration: episode.duration ?? track?.duration,
            chapters: episode.chapters,   // chapters delivered by the server
            tracks: track.map { [$0] }
        )
        let duration = media.duration ?? 0
        return LibraryItemDetail(id: itemId, media: media, userMediaProgress: progress.map {
            MediaProgress(currentTime: $0.currentTime ?? (duration > 0 ? $0.fraction * duration : nil), duration: media.duration,
                          progress: $0.fraction, isFinished: $0.isFinished, lastUpdate: $0.lastUpdate)
        })
    }
}
