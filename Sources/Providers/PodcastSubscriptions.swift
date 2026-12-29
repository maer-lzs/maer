// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Combine
import OSLog
import UIKit

/// A just-subscribed premium feed looks like an existing free
/// subscription. Offer to replace it (with progress takeover). Presented as a
/// QUESTION, never applied silently.
nonisolated struct PremiumReplacementOffer: Equatable {
    let freeShowId: String
    let premiumShowId: String
    let showTitle: String
}

#if DEBUG
/// A witness's subscriptions in the place of the app's, for the task that
/// set them and the tasks that task starts. The app never sets it.
nonisolated enum OwnSubscriptionStore {
    @TaskLocal static var current: PodcastSubscriptions?
}
#endif

@MainActor
final class PodcastSubscriptions: ObservableObject {
    static var shared: PodcastSubscriptions {
        #if DEBUG
        if let own = OwnSubscriptionStore.current { return own }
        #endif
        return app
    }

    private static let app = PodcastSubscriptions(
        fileURL: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("podcast_subscriptions.json"),
        database: .shared, defaults: .standard, isTheApp: true, upNext: PlayQueue.shared)

    /// Every way into the stock passes here: the shownotes leave it for the
    /// database (`PodcastNotes`) before the one assignment, so a change
    /// publishes once, rebuilds the caches once and bumps once. The index
    /// still answers for the stock before, so an unchanged text is not
    /// written again.
    private(set) var shows: [PodcastShow] {
        get { stock }
        set {
            let before = stock
            guard let split = PodcastNotes.split(newValue, stampBefore: { guid in
                episodeIndex[guid].flatMap { before.indices.contains($0.show) && before[$0.show].episodes.indices.contains($0.episode)
                    ? before[$0.show].episodes[$0.episode].notesStamp : nil }
            }) else {
                stock = newValue
                return
            }
            pendingNotes.merge(split.notes) { _, fresh in fresh }
            stock = split.shows
        }
    }

    /// Written only by the setter of `shows`.
    @Published private var stock: [PodcastShow] = [] {
        didSet {
            rebuildCaches()
            // A subscription that arrives (import, account adoption, the
            // person's own subscribe) changes what the episode rows show.
            ListeningRevision.shared.bump("subscriptions")
            // The device's search follows the shows on offer; the first
            // load from disk asks the first pass.
            if isTheApp, #available(iOS 27, *) { SpotlightIndex.showsChanged() }
            // A document can have named an episode this device just learned.
            if isTheApp { KnownEpisodes.app.changed() }
        }
    }

    /// Set when a new premium subscription matches an existing free one;
    /// the sources UI presents it as an alert. Cleared on accept/decline.
    @Published var pendingPremiumReplacement: PremiumReplacementOffer?
    /// The title of a feed that was just subscribed and brought no episode.
    /// Set by `subscribe`, consumed by the ONE host that shows it. Here and
    /// not in the three subscribe surfaces, because the store is the only
    /// place that knows what the parse yielded, and because there ARE three
    /// surfaces (settings page, cards, catalog page) and the message must
    /// exist once. Same shape as `pendingPremiumReplacement` above.
    @Published var emptyFeedNotice: String?

    /// A subscription the person asked for on a surface without its own
    /// line was set out because Audiobookshelf could not be read
    /// (`LocalSubscription.setOut`); the same host says it.
    @Published var serverUnreadNotice = false

    /// A subscribe tap on such a surface that subscribed nothing (the server
    /// refused, the feed did not load): the sentence the same host says.
    @Published var tapFailureNotice: String?
    /// Whether that tap's address counts as a show followed here, which the
    /// host says under its own headline (`SubscribeTap.failureTitle`).
    @Published var tapFailureAlreadyHeld = false

    /// Feeds from the account this device could not follow yet (feed key
    /// ⇒ address and reason). The Podcasts tab shows them with the reason;
    /// the adoption skips them until the person retries, signs in or
    /// removes them.
    @Published private(set) var feedsNotFollowed: [String: FeedAdoptionPending.Entry] = [:]

    #if DEBUG
    /// Test seam: replaces the network fetch of the adoption path.
    var _testFeedFetcher: ((URL) async -> FeedFetchOutcome)?
    #endif

    /// The Up Next a refresh's new episodes go into: the app's for the app's
    /// store, a test's own for a test, none for any other store.
    private let upNext: PlayQueue?

    /// Subscribed feeds whose access is lastingly refused (`FeedRefusal`):
    /// the show says so and offers a new link or a sign-in; the tile
    /// carries the mark. Feed keys; read from this device's record.
    @Published private(set) var refusedFeedKeys: Set<String> = []

    /// Subscribed feeds not asked because their login would go to a public
    /// http address without the consent of its origin: the show says so and
    /// offers the question. Feed keys, this run only; a refresh renews it.
    @Published private(set) var consentAwaitingFeedKeys: Set<String> = []

    /// Whether the show waits for the consent to send its login.
    func awaitsConsent(_ show: PodcastShow) -> Bool {
        !consentAwaitingFeedKeys.isEmpty && consentAwaitingFeedKeys.contains(PodcastIdentity.feedKey(show.feedURL))
    }

    /// Subscribed feeds whose server sends them on without encryption, not
    /// followed because they carry access: the show says so. Feed keys, this
    /// run only; a refresh renews it.
    @Published private(set) var httpFeedKeys: Set<String> = []

    /// Whether the show's feed is sent on from https to http.
    func leadsToHTTP(_ show: PodcastShow) -> Bool {
        !httpFeedKeys.isEmpty && httpFeedKeys.contains(PodcastIdentity.feedKey(show.feedURL))
    }

    /// A set lookup, cheap enough for a cell.
    func isAccessRefused(_ show: PodcastShow) -> Bool {
        isAccessRefused(feedURL: show.feedURL)
    }

    /// The same by the feed's address.
    func isAccessRefused(feedURL: String) -> Bool {
        !refusedFeedKeys.isEmpty && refusedFeedKeys.contains(PodcastIdentity.feedKey(feedURL))
    }

    /// THE question which lock a feed's artwork carries; every surface that
    /// shows the lock asks here (show tiles, Continue card, Latest
    /// Episodes). It reads the index of the locks and the refusals, both in
    /// memory: no keychain and no settings while a tile is drawn. Before, it
    /// read the keychain and three lists per tile, at every switch of the
    /// tabs.
    func lock(feedURL: String) -> FeedLock {
        FeedLock.of(isPremium: isPremium(feedURL: feedURL), isRefused: isAccessRefused(feedURL: feedURL))
    }

    /// Whether a feed is paid, for a surface that draws it: from the index.
    func isPremium(feedURL: String) -> Bool {
        lockIndex.isPremium(feedURL: feedURL)
    }

    /// What makes a feed paid, built outside of drawing: the keychain part
    /// after every change of the feed sign-ins (`PodcastFeedAuth.changed`)
    /// and when the device unlocks, the lists after every change of this
    /// store's settings.
    @Published private(set) var lockIndex = FeedLockIndex()

    /// The feed keys with a sign-in in the keychain; nil when it cannot be
    /// listed (a device not unlocked since it started). A test hands in its
    /// own.
    var feedAuthListing: () -> Set<String>? = { PodcastFeedAuth.signedInFeedKeys() }

    /// Builds the whole index: one listing of the keychain and the lists.
    /// A keychain that cannot be listed keeps the sign-ins the index held.
    func renewLockIndex() {
        var index = lockIndex
        if let listed = feedAuthListing() { index.signedIn = listed }
        Self.readLockLists(into: &index, defaults: defaults)
        if index != lockIndex { lockIndex = index }
    }

    /// The lists part alone, after a change of the settings: no keychain.
    private func renewLockLists() {
        var index = lockIndex
        Self.readLockLists(into: &index, defaults: defaults)
        if index != lockIndex { lockIndex = index }
    }

    private nonisolated static func readLockLists(into index: inout FeedLockIndex, defaults: UserDefaults) {
        index.mirrored = mirroredFeedKeys(defaults: defaults)
        index.blocked = blockedFeedKeys(defaults: defaults)
        index.manual = manualPremiumFeedKeys(defaults: defaults)
    }

    /// The observers that keep the index current.
    private var lockIndexObservers: [NSObjectProtocol] = []

    /// Runs `renew` on the main actor: at once when the signal comes on the
    /// main thread, so the next drawing sees it, otherwise as a task.
    private nonisolated static func onMain(_ renew: @escaping @MainActor @Sendable () -> Void) {
        if Thread.isMainThread { MainActor.assumeIsolated { renew() } } else { Task { @MainActor in renew() } }
    }

    /// The step of the update for feeds: a feed whose login went to a public
    /// http address before this build keeps working, its origin has the
    /// consent once, after the stored shows. Locked, the keychain's opening
    /// runs it again; the mark stands only after it ran. The app's store only.
    private func seedFeedConsents() {
        guard isTheApp, !AppStorageKeys.store.bool(forKey: AppStorageKeys.cleartextFeedConsentsSeeded) else { return }
        Task { [weak self] in
            await self?.ensureLoaded()
            guard let self else { return }
            CleartextConsent.seedFeedLogins(shows: shows.map(\.feedURL), made: PodcastFeedAuth.loginsMade())
        }
    }

    private func observeLockIndex() {
        let center = NotificationCenter.default
        lockIndexObservers = [
            center.addObserver(forName: PodcastFeedAuth.changedNotification, object: nil, queue: nil) { [weak self] _ in
                Self.onMain { [weak self] in self?.renewLockIndex() }
            },
            center.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil,
                               queue: nil) { [weak self] _ in
                Self.onMain { [weak self] in
                    self?.renewLockIndex()
                    self?.seedFeedConsents()
                }
            },
            center.addObserver(forName: UserDefaults.didChangeNotification, object: defaults, queue: nil) { [weak self] _ in
                Self.onMain { [weak self] in self?.renewLockLists() }
            },
        ]
        renewLockIndex()
    }

    /// Refusals in a row for the show's notice. A page read, not a cell's.
    func refusalCount(_ show: PodcastShow) -> Int {
        FeedRefusal.all(defaults: defaults)[PodcastIdentity.feedKey(show.feedURL)]?.count ?? 0
    }

    /// The clock of the refusal record. A test sets it to cross the day.
    var clock: () -> Double = { Date().timeIntervalSince1970 }

    // MARK: The free twin of a refused paid show

    /// The app's choice sync; nil for a store a test builds.
    private var choiceSync: UserChoiceCloudSync?
    /// When a feed the account's list took away was left on the other device,
    /// in milliseconds; nil when nobody knows. A witness hands in its own.
    lazy var leftElsewhereMs: @MainActor (_ feedKey: String) -> Double? = { [weak self] feedKey in
        self?.choiceSync?.localStamps()?[UserChoiceCatalog.subscriptionPrefix + feedKey]
    }
    #if DEBUG
    /// Test seam: the directory the free twin is searched in.
    var _testDirectory: (any PodcastDirectory)?
    #endif
    /// Bumped when an offer appears or is answered, so the page reads again.
    @Published private(set) var freeTwinRevision = 0
    /// Directory searches in flight, so one refusal never asks twice at once.
    private var freeTwinSearching: Set<String> = []

    /// What the show offers instead of its refused paid feed: the remembered
    /// free address first, else the one search's hit. None for a free show,
    /// an accepted feed or an offer the person declined here.
    func freeTwinOffer(_ show: PodcastShow) -> FreeTwin.Offer? {
        guard isAccessRefused(show), Self.isPremiumFeed(show.feedURL, defaults: defaults) else { return nil }
        let searched = defaults.dictionary(forKey: AppStorageKeys.podcastFreeTwinSearched) as? [String: [String]]
        let declined = AppStorageKeys.stringArray(AppStorageKeys.podcastFreeTwinDeclined, defaults: defaults) ?? []
        return FreeTwin.offer(remembered: defaults.string(forKey: AppStorageKeys.podcastFreeTwin(show.id)),
                              searched: searched?[show.id], declined: declined.contains(show.id))
    }

    /// The person's No: the question goes, the notice stays.
    func declineFreeTwin(_ show: PodcastShow) {
        var declined = AppStorageKeys.stringArray(AppStorageKeys.podcastFreeTwinDeclined, defaults: defaults) ?? []
        guard !declined.contains(show.id) else { return }
        declined.append(show.id)
        defaults.set(declined, forKey: AppStorageKeys.podcastFreeTwinDeclined)
        freeTwinRevision += 1
    }

    /// The free address, where the app sees it: it would be lost otherwise.
    /// Only the address, stripped of any user or password in it.
    private func rememberFreeTwin(_ freeURL: String, forPremium premiumId: String) {
        let key = AppStorageKeys.podcastFreeTwin(premiumId)
        let address = FreeTwin.address(freeURL)
        guard !address.isEmpty, defaults.string(forKey: key) != address else { return }
        defaults.set(address, forKey: key)
        choiceSync?.noteScalar(key: key, value: address)
    }

    /// The ONE directory search for a refused paid show that has no
    /// remembered free twin: the title goes out, nothing else. The answer is
    /// kept, "nothing found" too; a failed search keeps nothing and may ask
    /// once more at the next refresh. No directory chosen, no request.
    private func lookForFreeTwin(_ show: PodcastShow) async {
        guard isAccessRefused(show), Self.isPremiumFeed(show.feedURL, defaults: defaults),
              defaults.string(forKey: AppStorageKeys.podcastFreeTwin(show.id)) == nil,
              !freeTwinSearching.contains(show.id) else { return }
        var searched = defaults.dictionary(forKey: AppStorageKeys.podcastFreeTwinSearched) as? [String: [String]] ?? [:]
        guard searched[show.id] == nil else { return }
        #if DEBUG
        let seamDirectory = _testDirectory
        #else
        let seamDirectory: (any PodcastDirectory)? = nil
        #endif
        guard let directory = seamDirectory ?? (isTheApp ? PodcastDirectorySelection.directory() : nil) else {
            Logger.rss.notice("PODCAST free twin show=\(show.id, privacy: .private(mask: .hash)) not searched: no directory")
            return
        }
        freeTwinSearching.insert(show.id)
        defer { freeTwinSearching.remove(show.id) }
        do {
            let hits = try await directory.search(show.title)
            let index = FreeTwin.pick(hits: hits.map { ($0.title, $0.feedURL) }, showTitle: show.title,
                                      isPremium: { Self.isPremiumFeed($0, defaults: defaults) })
            searched = defaults.dictionary(forKey: AppStorageKeys.podcastFreeTwinSearched) as? [String: [String]] ?? [:]
            searched[show.id] = index.map { [hits[$0].feedURL, hits[$0].title] } ?? []
            CorruptStore.setAsideUnlessTable(of: [String].self, defaultsKey: AppStorageKeys.podcastFreeTwinSearched,
                                             defaults: defaults, label: "PODCAST free twin searched")
            defaults.set(searched, forKey: AppStorageKeys.podcastFreeTwinSearched)
            freeTwinRevision += 1
            Logger.rss.notice("PODCAST free twin show=\(show.id, privacy: .private(mask: .hash)) searched hits=\(hits.count) found=\(index != nil)")
        } catch {
            Logger.rss.notice("PODCAST free twin show=\(show.id, privacy: .private(mask: .hash)) search failed reason=\(FailureReason.of(error), privacy: .public)")
        }
    }

    /// The person's Yes: the free feed is followed past the twin skip, what
    /// was heard and downloaded goes over, the paid feed leaves the account,
    /// and its address leaves the device with it: it may carry a login or a
    /// token.
    func switchToFreeTwin(showId: String, notesCloud: Bool = true) async -> Bool {
        guard takesActs() else { return false }
        let turn = stockTurn
        await ensureLoaded()
        guard let paid = shows.first(where: { $0.id == showId }), let offer = freeTwinOffer(paid) else { return false }
        let outcome = await follow(urlString: offer.feedURL, notesCloud: notesCloud, isSingleUserAct: true,
                                   allowingFreeTwinOf: paid.id, turn: turn)
        // A new show, or the free show that was already subscribed: then
        // the follow refreshed it and the move goes onto that one. The show
        // is the one this follow holds; a show subscribed elsewhere while it
        // waited is never the target.
        guard case .followed(_, _, _, let freeId) = outcome,
              let free = shows.first(where: { $0.id == freeId }), free.id != paid.id else {
            Logger.rss.notice("SUBSCRIBE free twin for refused show: \(showId, privacy: .private(mask: .hash)) ok=false")
            return false
        }
        let carried = carryOver(from: paid, to: free)
        unsubscribe(id: paid.id, notesCloud: notesCloud)
        reloadProgress()
        Logger.rss.notice("SUBSCRIBE free twin for refused show: \(showId, privacy: .private(mask: .hash)) ok=true matched=\(carried.matched) moved=\(carried.moved) adopted=\(carried.adopted)")
        return true
    }

    /// guid → (show index, episode index) for O(1) lookup instead of a linear
    /// search over all episodes (which ran per cover cell and dragged after import).
    private var episodeIndex: [String: (show: Int, episode: Int)] = [:]
    /// Episode id to feed address, the first show winning
    /// (`EpisodeFeedLookup.index`); rebuilt with `episodeIndex`.
    private var feedIndex: [String: String] = [:]
    /// The guids of the mirrored shows' episodes (`mirroredGuids`).
    private(set) var mirroredGuidSet: Set<String> = []
    /// Cached, sorted full list (invalidated on a `shows` change).
    private var cachedAllEpisodes: [(show: PodcastShow, episode: PodcastEpisode)]?
    /// Shownotes taken from the stock and not yet in the database, keyed by
    /// guid. The next write carries them and lets go of what landed; a
    /// write that fails or is refused keeps them for the one after.
    private var pendingNotes: [String: String] = [:]

    /// The shownotes of a subscribed episode, read when it is opened: still
    /// waiting for their write, else from the rows. nil when there are none.
    func notes(guid: String) async -> String? {
        if let waiting = pendingNotes[guid] { return waiting }
        guard let rows = await openRows() else { return nil }
        do {
            return try await rows.notes(guid: guid)
        } catch {
            Logger.rss.error("SUBROWS notes read failed reason=\(String(describing: error), privacy: .public)")
            return nil
        }
    }

    private func rebuildCaches() {
        cachedAllEpisodes = nil
        episodeIndex = Self.buildEpisodeIndex(shows)
        feedIndex = EpisodeFeedLookup.index(shows)
        mirroredGuidSet = Self.mirroredGuids(shows)
        // Mirror the origin-carrying feed keys into the defaults
        // set the nonisolated premium truth reads. ONE maintenance point,
        // always in sync with the store (bootstrap heals existing stores).
        let mirrored = Set(shows.filter { $0.origin != nil }.map { PodcastIdentity.feedKey($0.feedURL) })
        if mirrored != Self.mirroredFeedKeys(defaults: defaults) {
            defaults.set(Array(mirrored).sorted(), forKey: AppStorageKeys.pinchflatMirroredFeedKeys)
        }
    }

    /// guid → (show index, episode index). Pure + static so tests can verify the
    /// index against fixtures.
    nonisolated static func buildEpisodeIndex(_ shows: [PodcastShow]) -> [String: (show: Int, episode: Int)] {
        var index: [String: (show: Int, episode: Int)] = [:]
        index.reserveCapacity(shows.reduce(0) { $0 + $1.episodes.count })
        for (s, show) in shows.enumerated() {
            for (e, ep) in show.episodes.enumerated() { index[ep.guid] = (s, e) }
        }
        return index
    }

    /// Where this store lives: its rows, its settings keys and the name its
    /// wipe note is written beside (the document's name from before the rows).
    /// The app has one store (`shared`); a test builds its own on a folder,
    /// a database and a defaults suite of its own, so it leaves nothing in
    /// the app's stock.
    private let fileURL: URL
    private let database: MaerDatabase
    private let defaults: UserDefaults
    /// Only the app's store connects to the rest of the app: the choice sync
    /// hooks and the co-listened refresh. A store built for a test does not,
    /// or it would replace the app's hooks and reach the network.
    let isTheApp: Bool

    /// Startup load. The full-store JSON decode used to run synchronously in
    /// init. On the main actor, BEFORE first paint (the singleton is created
    /// by the first observing view). The decode now runs off-main; the UI
    /// starts empty and fills one tick later. Startup callers that need the
    /// episode index (session restore, CarPlay) await `ensureLoaded()`.
    private var bootstrapTask: Task<Void, Never>?

    /// True once the bootstrap disk load finished (EVERY path).
    /// Save() refuses to persist before that, so a cold-start mutation can
    /// never wipe the good file with the still-empty in-memory state.
    private(set) var isLoaded = false
    /// Shows the person unsubscribed while the start was still reading:
    /// the list showed the heads, but the save waits for the load and the
    /// full stage would read them back from the rows.
    private var removedWhileLoading: Set<String> = []

    /// After the load: the unsubscribes it held are written now.
    private func saveWhatWasRemovedWhileLoading() {
        guard !removedWhileLoading.isEmpty else { return }
        Logger.rss.notice("SUBSTORE unsubscribed while loading, saved now count=\(self.removedWhileLoading.count)")
        removedWhileLoading = []
        save(emptying: .allowed)
    }

    /// After the load, once: what the feed key loses of these subscriptions
    /// (`PodcastIdentity.keyCensus`), numbers only. The measurement before
    /// the choice how two feeds under one key stay apart; a device archive
    /// carries it.
    private func noteKeyCensus() {
        let line = PodcastIdentity.keyCensus(shows.map(\.feedURL)).line(shows: shows.count)
        #if DEBUG
        _testCensusLine?(line)
        #endif
        Logger.rss.notice("\(line, privacy: .public)")
    }

    init(fileURL: URL, database: MaerDatabase, defaults: UserDefaults, isTheApp: Bool, upNext: PlayQueue? = nil) {
        self.fileURL = fileURL
        self.database = database
        self.defaults = defaults
        self.isTheApp = isTheApp
        self.upNext = upNext
        feedsNotFollowed = FeedAdoptionPending.pending(defaults: defaults)
        refusedFeedKeys = FeedRefusal.lasting(defaults: defaults)
        // Addresses of paid feeds that left, some with their token: nothing
        // reads them, and no login lies in the settings.
        for key in [AppStorageKeys.podcastPaidTwin, CorruptStore.asideKey(AppStorageKeys.podcastPaidTwin)] {
            defaults.removeObject(forKey: key)
        }
        // The subscription family of the choice sync reads the list through
        // the store and hands adopted statements back to it.
        if isTheApp {
            let choiceSync = UserChoiceCloudSync.shared
            self.choiceSync = choiceSync
            choiceSync.localSubscriptions = { [weak self] in self?.subscriptionsForCloud() }
            choiceSync.subscriptionAdopter = { [weak self] added, removed in
                self?.adoptCloudSubscriptions(added: added, removed: removed)
            }
            choiceSync.subscriptionsSignedOut = { [weak self] in self?.signedOut() }
            choiceSync.subscriptionsFollow = { [weak self] scope, previous in self?.follow(owner: scope, previous: previous) ?? true }
            accessObserver = NotificationCenter.default.addObserver(
                forName: FeedAdoptionPending.accessArrived, object: nil, queue: .main) { [weak self] note in
                    let by = note.userInfo?["by"] as? String ?? "-"
                    MainActor.assumeIsolated { self?.retryAfterAccess(by: by) }
                }
            seedFeedConsents()
        }
        bootstrapTask = Task { [weak self] in
            // The rows are the stock.
            let rows = await self?.openRows()
            var decoded: [PodcastShow]? = nil
            // What this run had standing: the heads, then the decoded stock.
            var seen: [PodcastShow] = []
            // What the rows hold after the start: known (read), fresh (read,
            // nothing there) or unknown (could not open or read every row),
            // carrying what this run had standing: a write removes only
            // those rows of it that are gone, never one nobody read.
            var base: RowBase<[PodcastShow]> = rows == nil ? .unknown(seen: nil) : .fresh
            // Whether the read failed as a whole (nothing seen): then the
            // chain holds every write until the rows are read and adopted.
            var readFailed = rows == nil
            // Rows that did not decode, for the chain's start line.
            var skippedAtStart = 0
            if let rows {
                do {
                    // Two stages: the show list first (heads, no episodes:
                    // measured 1 ms at 300 shows), so the tab has its list
                    // while the episodes (530 ms at 75000, off the main
                    // actor) still decode. Writers wait for the whole task
                    // (`ensureLoaded`), so nothing lands between the stages.
                    let started = Date()
                    let heads = try await rows.loadHeads()
                    if !heads.isEmpty, let self {
                        // Shown, never folded: heads carry no episodes, so
                        // "the fuller twin survives" has no ground here and
                        // would decide on order alone, tell the account and
                        // write a show without episodes. The full stage
                        // below folds once, on the real stock.
                        self.shows = heads
                        seen = heads
                        let headsMs = Int(Date().timeIntervalSince(started) * 1000)
                        #if DEBUG
                        if self._testFullReadFails { throw CocoaError(.fileReadCorruptFile) }
                        self._testBetweenStages?()
                        #endif
                        let (loaded, skipped) = try await rows.loadAllCounted()
                        Logger.rss.notice("SUBROWS start: heads=\(heads.count) in \(headsMs) ms, episodes=\(loaded.reduce(0) { $0 + $1.episodes.count }) skipped=\(skipped) in \(Int(Date().timeIntervalSince(started) * 1000)) ms")
                        skippedAtStart = skipped
                        if !loaded.isEmpty { decoded = loaded }
                        seen = loaded + heads.filter { head in !loaded.contains { $0.id == head.id } }
                        // Rows that did not decode make the rows unknown,
                        // never fresh; seen are the heads as well.
                        base = RowBase.afterLoad(rows: loaded.isEmpty ? nil : loaded, skipped: skipped)
                        if case .unknown = base { base = .unknown(seen: seen) }
                    } else {
                        // No heads: the rows may still hold rows nobody can
                        // read. Count them before calling the rows empty.
                        let (_, skipped) = try await rows.loadAllCounted()
                        skippedAtStart = skipped
                        if skipped > 0 { base = .unknown(seen: nil) }
                    }
                } catch {
                    // The heads read before the failure stand: seen.
                    base = .unknown(seen: seen.isEmpty ? nil : seen)
                    readFailed = seen.isEmpty
                    Logger.rss.error("SUBROWS load failed reason=\(String(describing: error), privacy: .public) base=unknown")
                }
            }
            // Startup diagnosis. A future loss must be READABLE
            // from the log, not reconstructed.
            Logger.rss.notice("SUBSTORE bootstrap: rows=\(rows != nil) shows=\(decoded?.count ?? 0)")
            defer {
                self?.isLoaded = true   // EVERY exit path unlocks save()
                self?.saveWhatWasRemovedWhileLoading()
                self?.noteKeyCensus()
            }
            if readFailed {
                self?.rowChain.startReadFailedAsAWhole(reason: rows == nil ? "rows not open" : "start read failed")
            } else {
                self?.rowChain.started(base: base, skipped: skippedAtStart)
            }
            guard let self, let decoded, !decoded.isEmpty else { return }
            // The base stays what the rows hold: the LOADED stock, set above.
            // A fold or re-key in `migrated` is written as a diff against it,
            // and `persist` moves the base once that write landed. Setting
            // the base to the folded stock here, before the queued write read
            // it, made that diff empty: the loser stayed in the rows and was
            // folded and told to the account again at every start (measured
            // 01.10.2026, `TokenTwinTwoStageTests`).
            // A show the person unsubscribed between the stages stays out:
            // the rows still hold it, and its save waited for the load.
            self.shows = self.migrated(decoded.filter { !self.removedWhileLoading.contains($0.id) })
            // Listen log: one-time backfill so the history of the CURRENT
            // subscriptions survives later unsubscribes/rotation.
            PodcastListenLog.shared.backfillIfNeeded(shows: self.shows)
            // The stock repair also runs at START, not only after a refresh:
            // measured on a device, `refreshAll` is reached by the background
            // task and the pull gesture alone. A user who imports and only
            // looks would never trigger it. It runs HERE, inside the load
            // task after the stock is set, so it can never see an empty
            // stock and pass as a sham run.
            self.healStoredProgress()
        }
        // The index of the locks, built before the first tile is drawn and
        // kept current from here on.
        observeLockIndex()
    }

    /// The feed address of an episode: from the subscriptions, else from
    /// the browsed halves (a listened episode of a show nobody subscribed to
    /// still has an address; the listen log used to get "" for it).
    /// The subscriptions answer from `feedIndex`, not by a search over every
    /// episode of every show (measured on a device: that search was most of
    /// the 846 ms of a switch to Start).
    func feedURL(forEpisodeId episodeId: String) -> String? {
        feedLookup(readsHeardOnce: false).feed(of: episodeId)
    }

    /// The same answer for a run that asks for many episodes: the heard half
    /// is read from the settings once, not once per episode.
    func episodeFeeds() -> EpisodeFeedLookup {
        feedLookup(readsHeardOnce: true)
    }

    private func feedLookup(readsHeardOnce: Bool) -> EpisodeFeedLookup {
        let browsed = BrowsedEpisodes.shared
        let heard = readsHeardOnce ? browsed.listenedFeeds() : nil
        return EpisodeFeedLookup(subscribed: feedIndex,
                                 session: { browsed.episode(guid: $0)?.show.feedURL },
                                 listened: { id in heard.map { $0[id] } ?? browsed.listened(guid: id)?.feedURL })
    }

    func ensureLoaded() async {
        await bootstrapTask?.value
    }

    // MARK: - Serialized row writes

    /// The row backend, opened once in the bootstrap. Nil when the database
    /// could not be opened: the stock then lives in memory for this run and
    /// the failure is in the log.
    /// The one opening of the rows: every caller awaits the same task, so a
    /// second caller never sees the flag before the store exists (measured
    /// in the simulator: the seed's save met a nil store and wrote nothing).
    private var rowsOpening: Task<PodcastRowStore?, Never>?

    private func openRows() async -> PodcastRowStore? {
        if let rowsOpening { return await rowsOpening.value }
        let opening = Task<PodcastRowStore?, Never> {
            do {
                return try await PodcastRowStore(connection: try database.connection())
            } catch {
                Logger.rss.error("SUBROWS open failed reason=\(String(describing: error), privacy: .public)")
                return nil
            }
        }
        rowsOpening = opening
        return await opening.value
    }

    /// The rows' one write chain (`RowChain`): what they hold as far as
    /// this run knows (known after a landed write, fresh, or unknown with
    /// the shows this run saw), the mark of a start read that failed as a
    /// whole, and the serial writes. Over rows the start could not read, a
    /// write reads them first and the list takes them (`adopted`).
    /// Rows carried at a hand-over (`also`) that have not landed yet: they
    /// go with every write until one lands, the mark never without them,
    /// like the keeper's (`RowKeeper.carrying`). Before, they went only with
    /// the write that carried them.
    private var carrying: [SQLiteConnection.Statement] = []

    private lazy var rowChain: RowChain<[PodcastShow]> = {
        let chain = RowChain<[PodcastShow]>(label: "SUBROWS")
        chain.adopt = { [weak self] read in
            guard let self else { return }
            self.shows = Self.adopted(read: read, run: self.shows)
        }
        return chain
    }()

    /// The rows could not be opened; a read after a failed start holds.
    private struct RowsNotOpen: Error {}

    /// Rows read after a failed start with the list of this run: the order
    /// of the rows, a show of the run in the place of its row and its
    /// episodes joined with the row's (an episode of the run wins by guid,
    /// an episode only the row holds stays), a show only the run holds at
    /// the end. Before the read the run holds only what it added.
    nonisolated static func adopted(read: [PodcastShow], run: [PodcastShow]) -> [PodcastShow] {
        let runById = Dictionary(run.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var out: [PodcastShow] = read.map { row in
            guard var show = runById[row.id] else { return row }
            let runGuids = Set(show.episodes.map(\.guid))
            show.episodes += row.episodes.filter { !runGuids.contains($0.guid) }
            return show
        }
        let readIds = Set(read.map(\.id))
        out += run.filter { !readIds.contains($0.id) }
        return out
    }

    /// How the last refused wipe of the rows spoke (`RowChain.lastRefusal`).
    var lastWipeRefusal: WipeRefusal? { rowChain.lastRefusal }

    /// `emptying` belongs to this write: `.allowed` only where the person's
    /// own unsubscribe may empty the list, and fixed at the call (`atCall`):
    /// it covers an empty list only when the unsubscribe left it empty.
    /// `take` gives the list when the write runs in the chain (the stock of
    /// that moment, never a picture frozen at the call).
    private func persist(emptying requested: RowEmptying, also: [SQLiteConnection.Statement] = [],
                         _ take: @escaping @MainActor () -> [PodcastShow]?) {
        let emptying = requested.atCall(memoryIsEmpty: take()?.isEmpty ?? true)
        carrying += also
        // Only the rows a change touched go to the database, in the order
        // the changes were made: each write waits for the one before it,
        // and the diff is taken against the stock of the write before.
        rowChain.write(narrowing: requested == .allowed && emptying == .refused, read: { [weak self] in
            guard let self, let rows = await self.openRows() else { throw RowsNotOpen() }
            let (loaded, skipped) = try await rows.loadAllCounted()
            return (loaded.isEmpty ? nil : loaded, skipped)
        }, take: take, apply: { [weak self] snapshot, base, refusal in
            guard let self, let rows = await self.openRows() else { return .skipped }
            // Known rows: the diff against them. Fresh rows: the diff
            // against nothing is the whole stock. Unknown rows: the diff
            // against the shows this run saw and that are gone now, so an
            // unsubscribe survives the restart, and rows nobody saw are not
            // buried. Last line of defense, the one rule of every row store
            // against the base the write really takes: an EMPTY snapshot
            // never removes rows unless the user explicitly emptied the
            // list. Refused loudly with a note, so the NEXT incident is
            // diagnosable instead of traceless; how it speaks says
            // `WipeRefusal` (a later write queued, or a removal of the
            // person's narrowed at its call: a notice and no note).
            if base.refuses(snapshot, emptying) {
                let count = base.removable?.count ?? 0
                switch refusal {
                case .laterQueued:
                    Logger.rss.notice("SUBSTORE wipe refused, a later write is queued: empty snapshot over \(count) shows")
                case .narrowedPermission:
                    Logger.rss.notice("SUBSTORE wipe refused: an unsubscribe given while shows stood does not cover this empty snapshot over \(count) shows")
                case .suspected:
                    Logger.rss.error("SUBSTORE wipe REFUSED: empty snapshot over \(count) shows without user intent plan=\(String(describing: base.plan), privacy: .public)")
                    let note = "wipe refused at \(Date()): empty snapshot, \(count) shows, isLoaded=\(self.isLoaded)\n"
                    let tombstone = self.fileURL.appendingPathExtension("wipe-refused.txt")
                    try? note.data(using: .utf8)?.write(to: tombstone)
                }
                return .refused(refusal)
            }
            let diff = PodcastRowDiff.compute(previous: base.previous(for: snapshot), current: snapshot)
            // The carried rows not landed yet, of this write and any before it.
            let also = self.carrying
            // Shownotes go with the last row that names them, unless a
            // resting stock expects them back. Read before the mark: the
            // read suspends, the mark is taken right before the write.
            let resting = also.isEmpty && (!diff.showsRemoved.isEmpty || !diff.episodesRemoved.isEmpty)
                ? await self.restingGuids() : nil
            // While a replacement is open, every write carries its mark.
            let mark = self.follower?.mark()
            // Never at a hand-over: the leaving account's notes stay for its return.
            var sweep: [SQLiteConnection.Statement] = []
            if mark == nil, let resting { sweep = [try PodcastRowStore.noteSweep(keeping: resting)] }
            // The shownotes waiting now go with this write, also when the
            // rows are unchanged; what landed is let go, a newer text taken
            // meanwhile stays.
            let notes = self.pendingNotes
            guard !diff.isEmpty || !notes.isEmpty || mark != nil || !also.isEmpty else { return .unchanged }
            let started = Date()
            // `also`: rows carried as they are at a hand-over, in the same
            // transaction as the diff and the mark.
            let counts = try await rows.apply(diff, notes: notes, also: also + sweep + (mark?.statements ?? []))
            self.carrying.removeFirst(also.count)
            for (guid, text) in notes where self.pendingNotes[guid] == text { self.pendingNotes[guid] = nil }
            mark?.landed()
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            Logger.rss.notice("SUBROWS save: shows=\(counts.shows)/-\(diff.showsRemoved.count) episodes=\(counts.episodes)/-\(diff.episodesRemoved.count) ms=\(ms) plan=\(String(describing: base.plan), privacy: .public)")
            // Only shownotes written: the rows themselves are unchanged.
            return diff.isEmpty && mark == nil && also.isEmpty ? .unchanged : .landed
        })
    }

    func awaitPendingWrites() async {
        await rowChain.awaitPendingWrites()
    }

    var hasSubscriptions: Bool { !shows.isEmpty }

    /// THE ONE playability check for episode item ids. Text-only
    /// rss: episodes (kept in the list, no enclosure) are never playable/
    /// queueable/downloadable; non-rss ids (abspod:, books, music) always are
    /// from this check's point of view.
    func isPlayableEpisode(itemId: String) -> Bool {
        Self.isPlayableEpisode(itemId: itemId, episode: episode(guid: itemId)?.episode)
    }

    /// The rule with the subscribed episode already in hand: only a kept
    /// feed episode can be text only, an unknown one plays.
    nonisolated static func isPlayableEpisode(itemId: String, episode: PodcastEpisode?) -> Bool {
        guard itemId.hasPrefix("rss:"), let episode else { return true }
        return episode.isPlayable
    }

    #if DEBUG
    /// Test seam: the full read after the heads fails. Set right after the
    /// init, before the start task first runs on the main actor.
    var _testFullReadFails = false
    /// Test seam: runs between the head stage and the full read, where a
    /// person can already act on the list. Set as `_testFullReadFails`.
    var _testBetweenStages: (() -> Void)?
    /// Test seam: takes each line of the key census. Set as `_testFullReadFails`.
    var _testCensusLine: ((String) -> Void)?
    /// Test seam: takes the summary line of each import.
    var _testImportSummary: ((String) -> Void)?
    /// UI-test seeding only (see UITestSeed). Injects deterministic shows.
    func _seedForUITest(_ shows: [PodcastShow]) { self.shows = shows }
    /// Drive the wipe guard + load gate deterministically.
    func _testPersist(_ snapshot: [PodcastShow]) { persist(emptying: .refused) { snapshot } }
    func _testSetLoaded(_ value: Bool) { isLoaded = value }
    /// The rows as after a start read that failed as a whole, or one that
    /// missed rows it could not decode.
    func _testRowsUnread() { rowChain.startReadFailedAsAWhole(reason: "witness") }
    func _testRowsMissed() { rowChain.noteRowsNotRead() }
    func _testSave() { save() }
    var _testFileURL: URL { fileURL }
    /// Where this store's rows and settings keys live, so a test can show
    /// that the app's store takes the app's.
    var _testDatabase: MaerDatabase { database }

    /// Whether the rows hold more than this run read (`RowChain.startIncomplete`).
    var startIncomplete: Bool { rowChain.startIncomplete }
    var _testDefaults: UserDefaults { defaults }
    /// What the rows hold, after `awaitPendingWrites`.
    func _testRowCounts() async -> PodcastRowStore.Counts? {
        guard let rows = await openRows() else { return nil }
        return try? await rows.counts()
    }
    #endif

    // MARK: - Stable ids + dedup (migration)

    /// Feeds whose CHANNEL states `<itunes:block>`/`<podcast:block>`.
    /// The standard "do not list publicly" signal. Persisted per feed key,
    /// filled while parsing (no extra request), and read by the premium test.
    nonisolated static func blockedFeedKeys(defaults: UserDefaults = AppStorageKeys.store) -> Set<String> {
        Set(AppStorageKeys.stringArray(AppStorageKeys.blockedFeedKeys, defaults: defaults) ?? [])
    }

    /// The feed's block mark as the fetch found it (`FeedBlockMark`): noted,
    /// cleared (the feed was read whole with its access and carries no
    /// tag), or kept as it stands.
    static func noteFeedBlocked(_ feedURL: String, _ mark: FeedBlockMark = .note,
                                defaults: UserDefaults = AppStorageKeys.store, sync: UserChoiceCloudSync = .shared) {
        // Written and said in one step, after a hand-over still owed: what a
        // fetch found under the account before is no word of the next one.
        let turn = sync.ownerTurn
        guard sync.settles(), sync.ownerTurn == turn else { return }
        var keys = blockedFeedKeys(defaults: defaults)
        let key = PodcastIdentity.feedKey(feedURL)
        switch mark {
        case .note: guard keys.insert(key).inserted else { return }
        case .clear: guard keys.remove(key) != nil else { return }
        case .keep: return
        }
        defaults.set(Array(keys).sorted(), forKey: AppStorageKeys.blockedFeedKeys)
        Logger.rss.notice("PREMIUM feed-blocked signal \(mark == .note ? "noted" : "cleared", privacy: .public): \(LogAddress.of(feedURL), privacy: .public)")
        // A block signal is a statement about the FEED, not about
        // this device. It travels with the choice family, its removal too.
        if mark == .note { sync.noteFeedBlock(key) } else { sync.noteFeedUnblock(key) }
    }

    nonisolated static func isFeedBlocked(_ feedURL: String,
                                          defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        blockedFeedKeys(defaults: defaults).contains(PodcastIdentity.feedKey(feedURL))
    }

    /// THE premium test: stored basic-auth credentials OR the token-URL class
    /// OR a known members-only host OR a MANUAL user marking (the escape
    /// hatch for unknown patterns; one truth feeds management, tab
    /// grouping, badges, the replace dialog AND the OPML-export guard).
    /// The premium feeds among these addresses, for the podcast sections'
    /// snapshot, from the index of the locks: the snapshot is taken on the
    /// main thread, and before it read the keychain once per show (the last
    /// keychain reads at a tab switch, measured on the simulator). The snapshot is
    /// taken in `taskOnPodcastChange`, whose scope observes this store, so a
    /// changed marking recomputes it.
    func premiumFeeds(among feedURLs: [String]) -> Set<String> {
        Set(feedURLs.filter { isPremium(feedURL: $0) })
    }

    nonisolated static func isPremiumFeed(_ feedURL: String,
                                          defaults: UserDefaults = AppStorageKeys.store,
                                          access: (String) -> PodcastFeedAuth.Access = { PodcastFeedAuth.access(feedKey: $0) }) -> Bool {
        premiumAnswer(feedURL, defaults: defaults, access: access) ?? false
    }

    /// Why a feed stays with the device, one reason: a user or password
    /// belongs to it (before its host, or a sign-in in the keychain, also
    /// one that cannot be read now), it lives on the person's own server,
    /// it is mirrored from Pinchflat, its access stands in its address, or
    /// it is premium by another sign. Nil when it may leave. The same set
    /// as `staysHome`.
    nonisolated enum HomeReason: Equatable, Sendable {
        case login, ownServer, mirrored, accessInAddress, premium
    }

    nonisolated static func homeReason(_ feedURL: String,
                                       defaults: UserDefaults = AppStorageKeys.store,
                                       ownHosts: Set<String>? = nil,
                                       access: (String) -> PodcastFeedAuth.Access = { PodcastFeedAuth.access(feedKey: $0) }) -> HomeReason? {
        let key = PodcastIdentity.feedKey(feedURL)
        let trimmed = feedURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = URLComponents(string: trimmed.contains("://") ? trimmed : "https://" + trimmed)
        if parsed?.user != nil || parsed?.password != nil { return .login }
        if mirroredFeedKeys(defaults: defaults).contains(key) { return .mirrored }
        if let host = parsed?.host?.lowercased(), (ownHosts ?? KnownServers.ownHosts()).contains(host) {
            return .ownServer
        }
        switch access(key) {
        case .present, .unknown: return .login
        case .absent: break
        }
        if PodcastFeedAddress.carriesAccess(feedURL) { return .accessInAddress }
        return premiumAnswer(feedURL, defaults: defaults, access: access) != false ? .premium : nil
    }

    /// Whether a feed address stays with the device and its own source:
    /// it carries access itself (a secret in its query, a user or password
    /// before its host), or the feed is premium, or its stored sign-in
    /// cannot be read now, or it lives on the person's own server (a
    /// mirrored Pinchflat feed, any host the person entered). Such an
    /// address goes to no directory and into no shared export: the way to
    /// the directory and the export ask here before they send.
    nonisolated static func staysHome(_ feedURL: String,
                                      defaults: UserDefaults = AppStorageKeys.store,
                                      ownHosts: Set<String>? = nil,
                                      access: (String) -> PodcastFeedAuth.Access = { PodcastFeedAuth.access(feedKey: $0) }) -> Bool {
        if PodcastFeedAddress.carriesAccess(feedURL) { return true }
        if mirroredFeedKeys(defaults: defaults).contains(PodcastIdentity.feedKey(feedURL)) { return true }
        let trimmed = feedURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if let host = URL(string: trimmed.contains("://") ? trimmed : "https://" + trimmed)?.host?.lowercased(),
           (ownHosts ?? KnownServers.ownHosts()).contains(host) {
            return true
        }
        return premiumAnswer(feedURL, defaults: defaults, access: access) != false
    }

    /// Whether the directory may be asked for the older episodes of this
    /// feed: it is on in the sources and the address may leave the device.
    nonisolated static func mayAskDirectory(for feedURL: String,
                                            defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        AppStorageKeys.podcastIndexActive && !staysHome(feedURL, defaults: defaults)
    }

    /// The premium rule with its third answer: nil while no other sign
    /// says paid and the feed's stored sign-in cannot be read now. A
    /// surface reads nil as free (the next pass after the unlock shows it
    /// right); a writer that would keep something waits. `access` is the
    /// read of the sign-in, the keychain unless a witness hands in its own;
    /// a caller that asked with its own access asks this step with it too.
    nonisolated static func premiumAnswer(_ feedURL: String,
                                          defaults: UserDefaults = AppStorageKeys.store,
                                          access: (String) -> PodcastFeedAuth.Access = { PodcastFeedAuth.access(feedKey: $0) }) -> Bool? {
        // The one rule (`FeedLockIndex.answer`), asked here with what the
        // keychain and the settings say now. A mirrored feed is answered
        // before the keychain is read, as it always was.
        let key = PodcastIdentity.feedKey(feedURL)
        if mirroredFeedKeys(defaults: defaults).contains(key) { return false }
        let signIn: FeedLockIndex.SignIn
        switch access(key) {
        case .present: signIn = .present
        case .absent: signIn = .absent
        case .unknown: signIn = .unknown
        }
        return FeedLockIndex.answer(feedURL: feedURL, signIn: signIn, mirrored: false,
                                    blocked: isFeedBlocked(feedURL, defaults: defaults),
                                    manual: manualPremiumFeedKeys(defaults: defaults).contains(key))
    }

    /// The mirrored-group feed keys (maintained in rebuildCaches).
    nonisolated static func mirroredFeedKeys(defaults: UserDefaults = AppStorageKeys.store) -> Set<String> {
        Set(AppStorageKeys.stringArray(AppStorageKeys.pinchflatMirroredFeedKeys, defaults: defaults) ?? [])
    }

    /// Manual premium markings (persisted feed keys).
    nonisolated static func manualPremiumFeedKeys(defaults: UserDefaults = AppStorageKeys.store) -> Set<String> {
        Set(AppStorageKeys.stringArray(AppStorageKeys.premiumMarkedFeeds, defaults: defaults) ?? [])
    }

    nonisolated static func isManuallyMarkedPremium(_ feedURL: String,
                                                    defaults: UserDefaults = AppStorageKeys.store) -> Bool {
        manualPremiumFeedKeys(defaults: defaults).contains(PodcastIdentity.feedKey(feedURL))
    }

    static func setManualPremium(_ marked: Bool, feedURL: String,
                                 defaults: UserDefaults = AppStorageKeys.store, sync: UserChoiceCloudSync = .shared) {
        // Settled before the write, and an un-marking only of a mark the
        // person saw.
        let turn = sync.ownerTurn
        guard sync.settles(), marked || sync.ownerTurn == turn else { return }
        var keys = manualPremiumFeedKeys(defaults: defaults)
        let key = PodcastIdentity.feedKey(feedURL)
        if marked { keys.insert(key) } else { keys.remove(key) }
        defaults.set(Array(keys).sorted(), forKey: AppStorageKeys.premiumMarkedFeeds)
        // The statement travels. An un-marking as its own tombstone,
        // so the other device cannot resurrect it. Said in the step of the
        // write: a switch in between would say it for the next account.
        sync.notePremiumMark(key, marked: marked)
        // And the surfaces re-read: the obligation belongs to the change,
        // not to whoever makes it.
        shared.objectWillChange.send()
    }

    /// Bring persisted shows to stable ids/guids and merge duplicate shows (same
    /// normalised feed URL). Idempotent. Later starts change nothing. When
    /// re-keying the guids the associated `localPosition` progress moves along
    /// (old→new) so the just-imported Apple progress is preserved.
    private func migrated(_ decoded: [PodcastShow]) -> [PodcastShow] {
        // The SAME re-keying rule as everywhere else. Including the
        // comparison the old private copy lacked.
        var retiredTwins: [(loser: String, survivor: String)] = []
        let (result, changed) = PodcastIdentity.migrate(decoded, moveProgress: { old, new in
            ListeningStore.move(from: old, to: new, in: defaults)
        }, retired: { retiredTwins.append(($0, $1)) })
        if changed {
            // Write back (serialized, off-main) so the cleanup is persistent.
            // The list holds `result` by the time the chain runs (the
            // caller sets it right after this returns).
            persist(emptying: .refused) { [weak self] in self?.shows }
        }
        // The held token addresses, once per load, for the comparison with
        // another device's adoption line. Hashes only.
        for show in result where PodcastFeedAddress.isTokenFeedURL(show.feedURL) {
            // Hashes only (`addressLine`), never the address.
            let measured = PodcastIdentity.addressLine(show.feedURL)
            Logger.rss.notice("FEEDURL held \(measured, privacy: .public)")
        }
        if !retiredTwins.isEmpty {
            // Said to the account after the load, not during it: the old
            // token's statement is withdrawn, the survivor's is stated.
            let turn = stockTurn
            Task { @MainActor in stateRetired(retiredTwins, turn: turn) }
        }
        return result
    }

    /// Withdraws the statement of each address that left and states the one
    /// that stays, for the account that held them.
    func stateRetired(_ twins: [(loser: String, survivor: String)], turn: Int) {
        guard stillHolds(turn, "retired address") else { return }
        for twin in twins {
            notesSubscription(twin.loser, false)
            notesSubscription(twin.survivor, true)
            Logger.rss.notice("PREMIUM token twin retired to the account: \(LogAddress.of(twin.loser), privacy: .public) -> \(LogAddress.of(twin.survivor), privacy: .public)")
        }
    }

    // MARK: - Subscriptions

    /// Subscribe to a feed (loads + parses immediately). Already-present feeds
    /// are only refreshed.
    /// `notesCloud`: a person subscribing (or importing) is a choice that
    /// travels; a server pull or a mirror is mechanics and never notes.
    /// `adopting`: the fetch serves the account's list, not the person's
    /// own request. A sign-in demand then marks the feed as needing one
    /// instead of failing silently and being retried on every reconcile.
    /// `isSingleUserAct`: did the person subscribe to THIS feed, one at a
    /// time? False for every mechanic AND for the bulk import, which reports
    /// its own summary. It is a fact of its own and not `notesCloud` in
    /// disguise: an imported subscription must still travel to the cloud.
    func subscribe(urlString: String, notesCloud: Bool = true, adopting: Bool = false,
                   isSingleUserAct: Bool = true,
                   statementT: Double? = nil) async -> Bool {
        await follow(urlString: urlString, notesCloud: notesCloud, adopting: adopting,
                     isSingleUserAct: isSingleUserAct, statementT: statementT).isHeld
    }

    /// What one subscribe did, as its own answer. A bulk run with several
    /// fetches in flight read this from a shared field before, and a twin
    /// skip could land on the wrong feed.
    enum FollowOutcome: Equatable {
        /// The show is held after the call; `wasNew` is false for a refresh.
        /// `showId` names the show this follow holds, so a caller never
        /// takes another one that came in while the follow waited.
        case followed(title: String, wasNew: Bool, episodes: Int, showId: String)
        /// The free twin of a held premium show: not subscribed, its stored
        /// progress moved onto the premium episodes.
        case freeTwin(title: String, redirected: Int)
        case notFollowed(FeedAdoptionPending.Reason, status: Int?)
        /// Subscribed on Audiobookshelf and not here: an import follows it
        /// there and subscribes nothing locally.
        case onServer(title: String)
        /// Not asked now: a sign-in the answer depends on cannot be read
        /// (`PodcastFeedAuth.Access.unknown`). Nothing is held or marked,
        /// and a later round asks again.
        case notAsked
        /// The address shares its key with a held show that is another
        /// feed, or cannot be told apart from it (`PodcastIdentity.sameKey`):
        /// no second subscription, and the held show stays as it was.
        /// `title` is the held show's.
        case keptApart(title: String)

        /// What `subscribe` has always answered: yes for a held show and
        /// for a twin that was deliberately skipped.
        var isHeld: Bool {
            switch self {
            case .notFollowed, .notAsked, .keptApart: return false
            case .followed, .freeTwin, .onServer: return true
            }
        }
    }

    /// `subscribe` with its answer spelled out. `patience` is `.bulk` in a
    /// run over many feeds: one attempt with a short silence limit. `turn`:
    /// the stock the caller decided for (`stockTurn`), the one of now
    /// without it. Once it is another account's, nothing is taken in and
    /// nothing marked (`notAsked`). `mirror`: a server's mirror follows the
    /// feed (`MirrorMembership`), nil for everyone else.
    func follow(urlString: String, notesCloud: Bool = true, adopting: Bool = false,
                isSingleUserAct: Bool = true, statementT: Double? = nil,
                patience: FeedFetchPatience = .patient,
                allowingFreeTwinOf paidShowId: String? = nil, turn: Int? = nil,
                mirror: MirrorMembership? = nil) async -> FollowOutcome {
        let turn = turn ?? stockTurn
        await ensureLoaded()   // No mutation before the disk load
        guard stillHolds(turn, "follow") else { return .notAsked }
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = normalizedFeedURL(trimmed) else { return .notFollowed(.unreadable, status: nil) }
        let key = PodcastIdentity.feedKey(url.absoluteString)
        let left = departures[key]
        let arrivals = accessArrivals
        let outcome: FeedFetchOutcome
        #if DEBUG
        if let fetcher = _testFeedFetcher {
            outcome = await fetcher(url)
        } else {
            outcome = await Self.fetchOutcome(feedURL: url, patience: patience)
        }
        #else
        outcome = await Self.fetchOutcome(feedURL: url, patience: patience)
        #endif
        guard mayLand(turn) else { return .notAsked }
        if let mirror, !mirror.stillRuns() { return .notAsked }
        if case .accessUnknown = outcome {
            Logger.rss.notice("SUBSCRIBE not asked, the sign-in cannot be read now: \(PodcastIdentity.feedKey(url.absoluteString), privacy: .private(mask: .hash))")
            return .notAsked
        }
        // A feed left on another device meanwhile stays away.
        if adopting, departures[key] != left {
            Logger.rss.notice("SUBSCRIBE dropped, left while the feed loaded: \(PodcastIdentity.feedKey(url.absoluteString), privacy: .private(mask: .hash))")
            return .notAsked
        }
        guard case .show(let show) = outcome else {
            let reason: FeedAdoptionPending.Reason
            var status: Int?
            switch outcome {
            case .status(let code):
                reason = FeedAdoptionPending.Reason.from(
                    meaning: StatusMeaning.from(status: code),
                    tokenAddress: PodcastFeedAddress.isTokenFeedURL(url.absoluteString),
                    signIn: PodcastFeedAuth.signInHeld(feedKey: PodcastIdentity.feedKey(url.absoluteString)))
                status = code
            case .failed(let why):
                reason = why
            case .awaitsConsent:
                reason = .consent
            case .leadsToHTTP:
                reason = .withoutEncryption
            case .show, .accessUnknown:
                reason = .unreadable
            }
            // Every failed adoption gets a visible reason, not a silent
            // retry on the next reconcile.
            if adopting, PodcastFeedAddress.isTokenFeedURL(url.absoluteString) {
                // Hashes only (`addressLine`), never the address.
                let measured = PodcastIdentity.addressLine(url.absoluteString)
                Logger.rss.notice("FEEDURL adopted \(measured, privacy: .public) status=\(status ?? 0) reason=\(reason.rawValue, privacy: .public)")
            }
            if adopting {
                /// Whether this feed is one a round for an arrived access asks.
                func asksOnAccess() -> Bool {
                    !FeedAdoptionPending.retryOnNewAccess(feedsNotFollowed.filter { $0.key == key }).isEmpty
                }
                // The access came while this request was on its way, and its
                // round had not known the feed yet.
                let passedBy = arrivals != accessArrivals && !asksOnAccess()
                markNotFollowed(feedURL: url.absoluteString, reason: reason, status: status,
                                statementT: statementT)
                if passedBy, asksOnAccess() {
                    Logger.rss.notice("SUBSCRIBE asked again, access arrived during the request: \(key, privacy: .private(mask: .hash))")
                    retryAdoption(feedKey: key)
                }
            }
            return .notFollowed(reason, status: status)
        }
        // The OTHER direction of the premium offer below: the ARRIVING feed is
        // the free twin of a show already subscribed as premium (the Apple
        // import walks Apple's list, which still carries the free feed). The
        // exact-address check cannot see that, so the import subscribed the
        // free ZEIT copy next to the paid one. Skipped here. And any stored
        // progress under the skipped feed's guids is redirected onto the
        // premium episodes first (target-empty guard, the replacement path's
        // rule), so nothing the twin knew is lost. The person switching a
        // refused paid show to its free twin passes the paid show's id, and
        // only that one act follows the twin.
        // Whether a held show is paid may wait on a sign-in the keychain
        // cannot give out now: then the twin question has no answer, and
        // following the feed would keep the free copy next to the paid one
        // for good. Not asked and not marked; the next round asks again.
        if paidShowId == nil, shows.first(where: { $0.id == show.id }) == nil,
           shows.contains(where: {
               Self.premiumAnswer($0.feedURL, defaults: defaults) == nil
                   && PodcastPremiumMatch.sameShow(titleA: $0.title, titleB: show.title)
           }) {
            Logger.rss.notice("SUBSCRIBE not asked, a twin's sign-in cannot be read now: \(show.id, privacy: .private(mask: .hash))")
            return .notAsked
        }
        if paidShowId == nil,
           shows.first(where: { $0.id == show.id }) == nil,
           !Self.isPremiumFeed(show.feedURL, defaults: defaults),
           let premium = shows.first(where: {
               Self.isPremiumFeed($0.feedURL, defaults: defaults)
                   && PodcastPremiumMatch.sameShow(titleA: $0.title, titleB: show.title)
           }) {
            let matches = PodcastPremiumMatch.episodeMatches(free: show.episodes,
                                                             premium: premium.episodes)
            // The FRESH case needs a bridge, not only the redirect below:
            // Apple's progress rows arrive AFTER this skip and carry the free
            // feed's enclosures. Without the bridge only the title fallback
            // caught some of them, the rest fell silently.
            twinEnclosureBridge.merge(
                PodcastPremiumMatch.enclosureBridge(free: show.episodes,
                                                    premium: premium.episodes)) { old, _ in old }
            var redirected = 0
            for (freeGuid, premiumGuid) in matches {
                guard let stored = ListeningStore.backup(freeGuid, in: defaults),
                      !ListeningStore.hasStand(premiumGuid, in: defaults) else { continue }
                ListeningStore.store(premiumGuid, entry: stored, epoch: nil, in: defaults)
                redirected += 1
            }
            Logger.rss.notice("SUBSCRIBE skipped free twin of premium \(OutwardShowTitle.withoutAddress(show.title), privacy: .public): progress redirected=\(redirected)")
            if redirected > 0 { reloadProgress() }
            rememberFreeTwin(show.feedURL, forPremium: premium.id)
            // The held paid show stands for it: nothing waits any more.
            forgetNotFollowed([url.absoluteString, show.feedURL])
            answeredTwins[PodcastIdentity.feedKey(url.absoluteString)] = premium.id
            return .freeTwin(title: show.title, redirected: redirected)
        }
        let wasNew = !shows.contains { $0.id == show.id }
        if let held = shows.first(where: { $0.id == show.id }),
           let apart = keptApart(held: held, fresh: show, by: "follow") {
            return apart
        }
        if let idx = shows.firstIndex(where: { $0.id == show.id }) {
            // Re-subscribe must not blindly replace: a weak parse (valid title,
            // few/zero episodes) would drop the cached episodes. Union instead.
            let stored = shows[idx]
            var merged = PodcastIdentity.merge(stored, show)
            // A mirrored show stays in the group its mirror names; anybody
            // else who follows it is the person, and it becomes theirs.
            merged.origin = stored.origin == nil ? nil : mirror?.origin
            shows[idx] = merged
            // A show followed already: what arrived here would not arrive
            // again at the next refresh.
            UpNextArrivals.take([(stored: stored, merged: shows[idx])], queue: upNext, store: defaults)
        } else {
            // The first subscription is the show's backlog, not news: it
            // hands nothing to Up Next.
            var arrived = show
            arrived.origin = mirror?.origin
            shows.insert(arrived, at: 0)
            if PodcastSubscribeNotice.shouldTell(episodeCount: show.episodes.count,
                                                 isSingleUserAct: isSingleUserAct,
                                                 isFirstSubscribe: true) {
                emptyFeedNotice = show.title
            }
            // A NEW premium feed of ANY class (credentials, token URL,
            // members host, manual mark) that looks like an existing free
            // subscription → offer the replacement.
            // Conservative same-show test; the user decides.
            if Self.isPremiumFeed(show.feedURL, defaults: defaults),
               let free = shows.first(where: {
                   $0.id != show.id
                       && !Self.isPremiumFeed($0.feedURL, defaults: defaults)
                       && PodcastPremiumMatch.sameShow(titleA: $0.title, titleB: show.title)
               }) {
                pendingPremiumReplacement = PremiumReplacementOffer(
                    freeShowId: free.id, premiumShowId: show.id, showTitle: show.title)
            }
        }
        save()
        forgetNotFollowed([url.absoluteString, show.feedURL])
        if notesCloud {
            notesSubscription(show.feedURL, true)
        }
        return .followed(title: show.title, wasNew: wasNew, episodes: show.episodes.count, showId: show.id)
    }

    /// Move the matched episodes' local progress free→premium
    /// (the migrateLocalPosition pattern: target-empty guard), adopt their
    /// downloads, then unsubscribe the free show. Unmatched free episodes keep
    /// nothing to lose. Their progress keys simply become orphaned history.
    @discardableResult
    func replaceFreeWithPremium(_ offer: PremiumReplacementOffer,
                                notesCloud: Bool = true) -> (progressMoved: Int, downloadsAdopted: Int) {
        defer { pendingPremiumReplacement = nil }
        guard takesActs() else { return (0, 0) }
        guard let free = shows.first(where: { $0.id == offer.freeShowId }),
              let premium = shows.first(where: { $0.id == offer.premiumShowId }) else { return (0, 0) }
        let carried = carryOver(from: free, to: premium)
        rememberFreeTwin(free.feedURL, forPremium: premium.id)
        unsubscribe(id: free.id, notesCloud: notesCloud)
        reloadProgress()
        // The takeover is visible in the log (titles only, no URLs.
        // Premium URLs can carry secrets).
        Logger.rss.notice("premium replacement: \(OutwardShowTitle.withoutAddress(offer.showTitle), privacy: .public) — \(carried.matched) matched, \(carried.moved) progress moved, \(carried.adopted) downloads adopted")
        return (carried.moved, carried.adopted)
    }

    /// THE move from one show to the show that replaces it (free to
    /// premium, a new link for a refused feed): matched episodes carry their
    /// stand and their download over. An episode that keeps its guid needs
    /// no move; skipping it spares the announcement, the store itself
    /// already refuses a move onto itself.
    private func carryOver(from old: PodcastShow, to new: PodcastShow) -> (matched: Int, moved: Int, adopted: Int) {
        let matches = PodcastPremiumMatch.episodeMatches(free: old.episodes, premium: new.episodes)
            .filter { $0.key != $0.value }
        var moved = 0
        var adopted = 0
        for (oldGuid, newGuid) in matches {
            if ListeningStore.hasStand(oldGuid, in: defaults) {
                // ONE re-keying, one rule. This used to be a second
                // implementation beside the stock's: it SKIPPED any occupied
                // target, so an OLDER stand there was never healed. The same
                // defect as the unconditional overwrite, turned the other way.
                ListeningStore.move(from: oldGuid, to: newGuid, in: defaults)
                moved += 1
            }
            if DownloadManager.shared.adoptDownload(from: oldGuid, to: newGuid) {
                adopted += 1
            }
        }
        return (matches.count, moved, adopted)
    }

    /// A new link for a subscribed show whose access is refused: the
    /// new address is followed, what was heard and downloaded goes over,
    /// and the old address leaves the account as the person's unsubscribe.
    /// The same address typed again only asks the feed once more. A link
    /// that counts as a followed show of another feed (`keptApart`) is
    /// said as such. A link that is another show already subscribed
    /// merges into it, the same move as for a new one, and says so
    /// (`merged`); before, it reported followed while nothing moved.
    func replaceShowLink(showId: String, newURL: String, notesCloud: Bool = true) async -> NewLink {
        guard takesActs() else { return .failed }
        let turn = stockTurn
        await ensureLoaded()
        guard let old = shows.first(where: { $0.id == showId }) else { return .failed }
        let outcome = await follow(urlString: newURL, notesCloud: notesCloud, isSingleUserAct: true, turn: turn)
        if case .keptApart(let title) = outcome { return .keptApart(title: title) }
        guard case .followed(_, let wasNew, _, let newId) = outcome else {
            Logger.rss.notice("SUBSCRIBE new link for refused show: \(showId, privacy: .private(mask: .hash)) ok=false")
            return .failed
        }
        guard let new = shows.first(where: { $0.id == newId }), new.id != old.id else {
            // The same feed: the fetch above was the fresh answer.
            await recheckAccess(showId: showId)
            return .followed
        }
        let carried = carryOver(from: old, to: new)
        // The unsubscribe also clears the old address's refusal record.
        unsubscribe(id: old.id, notesCloud: notesCloud)
        reloadProgress()
        Logger.rss.notice("SUBSCRIBE new link for refused show: \(showId, privacy: .private(mask: .hash)) ok=true merged=\(!wasNew) matched=\(carried.matched) moved=\(carried.moved) adopted=\(carried.adopted)")
        return wasNew ? .followed : .merged(title: new.title)
    }

    /// What a new link for a show did.
    enum NewLink: Equatable {
        case followed
        /// The link counts as a followed show that is another feed.
        case keptApart(title: String)
        /// The link is another show already subscribed: what was heard
        /// went to it, and the old show left.
        case merged(title: String)
        case failed
    }

    /// A follow a server's mirror makes. The show it brings in carries the
    /// `origin` from its first moment, and one mirrored before, under
    /// another address of the server, takes it. One held without an origin
    /// is the person's and never joins a group; one of a group the person
    /// follows themselves leaves it and is theirs. Once the pass no
    /// longer runs (`stillRuns`, asked after the feed answered), nothing
    /// comes in.
    struct MirrorMembership {
        let origin: String
        let stillRuns: () -> Bool
    }

    /// The guids of every episode of a show held on a mirror server. Hosts
    /// resolve membership ONCE per render and hand rows a Bool (cell-cost
    /// rule: no per-row shows×episodes scan).
    nonisolated static func mirroredGuids(_ shows: [PodcastShow]) -> Set<String> {
        Set(shows.filter { $0.origin != nil }.flatMap { $0.episodes.map(\.guid) })
    }

    /// Kept with the episode index, so a drawing that asks gathers nothing.
    func mirroredEpisodeGuids() -> Set<String> {
        mirroredGuidSet
    }

    /// Does this feed belong to a mirrored group? Carried by the
    /// `origin` field only. Never a URL heuristic. Drives the
    /// "YouTube" origin capsule on surfaces OUTSIDE the group row.
    func isMirrored(feedURL: String) -> Bool {
        let normalized = PodcastIdentity.normalizeFeedURL(feedURL)
        return shows.contains {
            $0.origin != nil && PodcastIdentity.normalizeFeedURL($0.feedURL) == normalized
        }
    }

    /// Whether the person follows this feed themselves: held here, and in
    /// no mirrored group.
    func isFollowedByHand(feedURL: String) -> Bool {
        let normalized = PodcastIdentity.normalizeFeedURL(feedURL)
        return shows.contains {
            $0.origin == nil && PodcastIdentity.normalizeFeedURL($0.feedURL) == normalized
        }
    }

    /// Whether the person follows this feed and it could not be followed
    /// here yet (`feedsNotFollowed`). One in a mirrored group is the group's.
    func waitsToBeFollowed(feedURL: String) -> Bool {
        feedsNotFollowed[PodcastIdentity.feedKey(feedURL)] != nil && !isMirrored(feedURL: feedURL)
    }

    /// Whether a feed other than `address` itself, followed or waiting, has a
    /// login that goes to the origin of `address`
    /// (`PremiumFeedEditor.originStaysInUse`).
    static func holdsLogin(atOriginOf address: String) -> Bool {
        let subs = PodcastSubscriptions.shared
        return PremiumFeedEditor.originStaysInUse(address, feeds: subs.shows.map(\.feedURL) + subs.feedsNotFollowed.values.map(\.feedURL),
                                                  held: { PodcastFeedAuth.signInHeld(feedKey: $0) })
    }

    /// Whether "Not followed yet" shows this feed: it waits, and the person
    /// did not dismiss it here.
    func standsAsNotFollowed(feedURL: String) -> Bool {
        waitsToBeFollowed(feedURL: feedURL)
            && feedsNotFollowed[PodcastIdentity.feedKey(feedURL)]?.reason != .dismissed
    }

    /// A SERVER-driven remove (channel left the mirror).
    /// Deliberately NOT the user-unsubscribe: it must not join the gpodder
    /// user-intent set. The mirrored group is no subscription set of the
    /// user's, and progress stays like any unsubscribe.
    func removeMirrored(feedURL: String) {
        shows.removeAll { $0.feedURL == feedURL }
        save()
    }

    /// The person hid a mirrored channel: their own act, like an unsubscribe,
    /// so this one write may empty the list. The mirror pass removes through
    /// `removeMirrored` and stays refused.
    func hideMirrored(feedURL: String) {
        guard takesActs() else { return }
        shows.removeAll { $0.feedURL == feedURL }
        save(emptying: .allowed)
    }

    /// `notesCloud: false` for removals a MECHANISM performs (a gpodder
    /// server drop): the account's family carries the person's decisions
    /// only, and a tombstone written by mechanics would bury the feed on
    /// every device of the account.
    func unsubscribe(id: String, notesCloud: Bool = true) {
        guard takesActs() else { return }
        // A user unsubscribe may legitimately empty the
        // store; the normalized URL joins the user-intent set so the gpodder
        // sync may propagate THIS single remove immediately (derived removes
        // wait for the two-sync confirmation instead).
        var removedFeedURL: String?
        if let show = shows.first(where: { $0.id == id }) {
            noteForGPodder(show.feedURL, leftMs: Date().timeIntervalSince1970 * 1000)
            removedFeedURL = show.feedURL
            PodcastAutoDownload.forgetLocal(show.id, defaults: defaults)
        }
        shows.removeAll { $0.id == id }
        // Between the two stages of the start the save waits for the load,
        // and the full stage leaves this show out.
        if !isLoaded { removedWhileLoading.insert(id) }
        // ONLY the person's own unsubscribe may empty the list.
        save(emptying: .allowed)
        if let removedFeedURL { forgetMarks(ofFeed: PodcastIdentity.feedKey(removedFeedURL)) }
        // The person's unsubscribe travels as a tombstone.
        if notesCloud, let removedFeedURL {
            notesSubscription(removedFeedURL, false)
        }
    }

    /// What a feed that left was marked with goes along: a refusal, and that
    /// it is not followed yet. A later subscription begins without them.
    private func forgetMarks(ofFeed key: String) {
        departures[key, default: 0] += 1
        FeedRefusal.forget(feedKey: key, defaults: defaults)
        // Published only on a change: an unsubscribe announces once.
        let lasting = FeedRefusal.lasting(defaults: defaults)
        if lasting != refusedFeedKeys { refusedFeedKeys = lasting }
        forgetNotFollowed(keys: [key])
    }

    /// Subscriptions adopted from the account (a device without a podcast
    /// server follows the account's list): leave what the others left,
    /// follow what they follow. Following fetches the feeds one by one in
    /// the background, throttled like a refresh; no automatic download and
    /// no "new episode" notification for what merely arrives. The states
    /// already in the pot then apply to the episodes.
    /// The pass is the account's whose statements it was handed: once
    /// another account signed in it ends whole and writes nothing more, no
    /// removal, no feed, no mark and no line of the sync history. The feeds
    /// it did not follow stay open, so the account's next sign-in offers
    /// them again. A removal is stamped before it comes here and is not
    /// offered twice, so it is done at once, before anything waits; only
    /// over a stock not loaded yet it waits for the load.
    /// The adoption runs in its own task, which is handed back: a witness
    /// waits for it instead of a time; the app does not.
    @discardableResult
    func adoptCloudSubscriptions(added: [(feedURL: String, t: Double)], removed: [String]) -> Task<Void, Never> {
        let turn = stockTurn
        let removedAtOnce = isLoaded ? leaveAdopted(removed) : nil
        let run = Task { [weak self] in
            guard let self else { return }
            await self.ensureLoaded()
            guard self.stillHolds(turn, "adoption") else {
                Logger.rss.notice("SUBSCRIBE cloud change dropped before the load: offered=\(added.count) removed=\(removedAtOnce == nil ? removed.count : 0)")
                return
            }
            let removedTitles = removedAtOnce ?? self.leaveAdopted(removed)
            let pendingBefore = Set(self.feedsNotFollowed.keys)
            var followed = 0
            let departed = self.departures
            for entry in added.sorted(by: { $0.t < $1.t }) {
                guard self.stillHolds(turn, "adoption") else { return }
                let key = PodcastIdentity.feedKey(entry.feedURL)
                // Left on another device while the feeds before it were asked.
                guard self.departures[key] == departed[key] else { continue }
                guard !self.shows.contains(where: { PodcastIdentity.feedKey($0.feedURL) == key }) else { continue }
                // The account offers an unfollowed feed on EVERY reconcile
                // (the statement stays open until this device holds it), so
                // a run that is still fetching must not fetch it twice.
                guard !self.adoptingFeedKeys.contains(key) else {
                    Logger.rss.notice("SUBSCRIBE cloud adoption skipped, already fetching: \(key, privacy: .private(mask: .hash))")
                    continue
                }
                // A feed that failed or was dismissed here is not fetched
                // again until the person retries, signs in, or the account
                // brings a newer statement (no endless retry).
                guard FeedAdoptionPending.shouldAttempt(feedKey: key, statementT: entry.t, defaults: defaults) else {
                    let reason = self.feedsNotFollowed[key]?.reason.rawValue ?? "none"
                    Logger.rss.notice("SUBSCRIBE cloud adoption skipped, not followed reason=\(reason, privacy: .public): \(key, privacy: .private(mask: .hash))")
                    continue
                }
                self.adoptingFeedKeys.insert(key)
                let answer = await self.subscribeUnlessOnServer(urlString: entry.feedURL, notesCloud: false,
                                                                adopting: true, isSingleUserAct: false,
                                                                statementT: entry.t, turn: turn)
                // The key may be the next account's own fetch by now.
                guard self.stillHolds(turn, "adoption") else { return }
                self.adoptingFeedKeys.remove(key)
                let ok = answer == .subscribed
                if ok { followed += 1 }
                // Held on Audiobookshelf the statement is followed there; set
                // out, it stays open and unmarked, and a later round asks again.
                let outcome: String
                switch answer {
                case .onServer: outcome = "onServer"
                case .setOut: outcome = "setOut"
                case .subscribedUnchecked: outcome = "subscribedUnchecked"
                case .keptApart: outcome = "keptApart"
                case .accountChanged: return
                case .subscribed, .notSubscribed, .notReached:
                    outcome = FeedAdoptionPending.outcome(
                        ok: ok, held: self.shows.contains { PodcastIdentity.feedKey($0.feedURL) == key },
                        reason: self.feedsNotFollowed[key]?.reason)
                }
                Logger.rss.notice("SUBSCRIBE cloud adopted: \(key, privacy: .private(mask: .hash)) ok=\(ok) outcome=\(outcome, privacy: .public)")
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            // The history says what iCloud DID here: feeds followed, feeds
            // removed by name (a removal is a possible loss and must be
            // inspectable), feeds waiting for a login. Nothing for a run
            // that changed nothing. The history is the app's; a test
            // instance must not write the host's file.
            guard self.stillHolds(turn, "adoption") else { return }
            let newlyPending = Set(self.feedsNotFollowed.keys).subtracting(pendingBefore)
            let needSignIn = newlyPending.filter { self.feedsNotFollowed[$0]?.reason == .signIn }.count
            let otherFailures = newlyPending.count - needSignIn
            if followed + removedTitles.count + newlyPending.count > 0, self === Self.shared {
                SyncHistoryStore.shared.append(SyncHistory.entry(
                    service: .iCloud, direction: .down,
                    counters: [.init(key: .subscriptionsDown, value: followed),
                               .init(key: .subscriptionsRemovedLocally, value: removedTitles.count),
                               .init(key: .subscriptionsNeedingSignIn, value: needSignIn),
                               .init(key: .subscriptionsNotFollowed, value: otherFailures)],
                    duration: 0, removedFeeds: removedTitles,
                    deviceId: SyncHistoryStore.entryDeviceId))
            }
        }
        adoptions = Task { [adoptions] in
            await adoptions?.value
            await run.value
        }
        return run
    }

    /// Ends with the last adoption handed over so far.
    private var adoptions: Task<Void, Never>?

    /// Returns once every adoption handed over so far has ended.
    func adoptionsSettled() async { await adoptions?.value }

    /// The shows of `removed` leave, the person's unsubscribe made on
    /// another device; the titles of those that did.
    private func leaveAdopted(_ removed: [String]) -> [String] {
        var removedTitles: [String] = []
        for feedKey in removed {
            forgetMarks(ofFeed: feedKey)
            if let show = shows.first(where: { PodcastIdentity.feedKey($0.feedURL) == feedKey }),
               show.origin == nil {
                // The family carries the person's decisions only, so a
                // tombstone is the person's unsubscribe made elsewhere:
                // it joins the user-intent set, and the next gpodder
                // round pushes THIS single remove at once instead of
                // holding it as a derived one. Stands stay, here and on
                // the server: an unsubscribe removes the feed, never
                // what was heard. Being the person's unsubscribe, it
                // may empty the list like `unsubscribe` does; refused,
                // every write would take the same empty list and the
                // shows came back at the next start.
                // Without the moment it was left there, every subscription
                // since the beginning counts as a later one.
                noteForGPodder(show.feedURL, leftMs: leftElsewhereMs(feedKey) ?? 0)
                PodcastAutoDownload.forgetLocal(show.id, defaults: defaults)
                shows.removeAll { $0.id == show.id }
                save(emptying: .allowed)
                removedTitles.append(show.title)
                Logger.rss.notice("SUBSCRIBE cloud tombstone applied: \(feedKey, privacy: .private(mask: .hash))")
            }
        }
        return removedTitles
    }

    /// How often each feed left in this run of the app. An adoption that
    /// waited compares it: a feed left meanwhile is not followed.
    private var departures: [String: Int] = [:]

    /// Feed keys an adoption run is fetching right now.
    private var adoptingFeedKeys: Set<String> = []

    // MARK: - Feeds not followed yet (adoption failed, with its reason)

    /// Followed, on whatever way, a feed waits no longer.
    private func forgetNotFollowed(_ feedURLs: [String]) {
        forgetNotFollowed(keys: feedURLs.map { PodcastIdentity.feedKey($0) })
    }

    private func forgetNotFollowed(keys: [String]) {
        let marked = keys.filter { feedsNotFollowed[$0] != nil }
        guard !marked.isEmpty else { return }
        for key in marked { FeedAdoptionPending.clear(feedKey: key, defaults: defaults) }
        feedsNotFollowed = FeedAdoptionPending.pending(defaults: defaults)
    }

    private func markNotFollowed(feedURL: String, reason: FeedAdoptionPending.Reason, status: Int? = nil,
                                 statementT: Double? = nil) {
        let key = PodcastIdentity.feedKey(feedURL)
        FeedAdoptionPending.mark(feedKey: key, feedURL: feedURL, reason: reason, status: status,
                                 statementT: statementT, defaults: defaults)
        feedsNotFollowed = FeedAdoptionPending.pending(defaults: defaults)
        // Adoption and import both mark here, so the line names neither.
        Logger.rss.notice("SUBSCRIBE marked not followed: \(key, privacy: .private(mask: .hash)) reason=\(reason.rawValue, privacy: .public) status=\(status ?? 0)")
    }

    /// A retry (the button, or a saved login) reopens the way: one fresh
    /// attempt, in the background. A second failure marks the feed again.
    /// No-op for unmarked feeds, so the login form may call this for every
    /// save. The attempt's task is handed back (nil for an unmarked feed):
    /// a witness waits for it instead of a time; the app does not.
    @discardableResult
    func retryAdoption(feedKey: String) -> Task<Void, Never>? {
        guard takesActs() else { return nil }
        guard let entry = feedsNotFollowed[feedKey] else { return nil }
        let turn = stockTurn
        return Task { [weak self] in
            guard let self else { return }
            let answer = await self.subscribeUnlessOnServer(urlString: entry.feedURL, notesCloud: false, adopting: true,
                                                            isSingleUserAct: false, turn: turn)
            // The marks are the next account's then.
            guard self.stillHolds(turn, "retry") else { return }
            // The mark goes once the feed is followed here or held on the
            // server; a refusal marks again on its own, every other answer
            // (not asked, set out, kept apart) keeps it. Before, the mark
            // went before the attempt, and such an answer left the feed
            // with none.
            if Self.retryClearsMark(answer) {
                FeedAdoptionPending.clear(feedKey: feedKey, defaults: self.defaults)
                self.feedsNotFollowed = FeedAdoptionPending.pending(defaults: self.defaults)
            }
            Logger.rss.notice("SUBSCRIBE cloud adoption retried: \(feedKey, privacy: .private(mask: .hash)) answer=\(answer.logName, privacy: .public)")
        }
    }

    /// Whether a retried adoption's answer takes the feed's mark away. Pure.
    nonisolated static func retryClearsMark(_ answer: LocalSubscription) -> Bool {
        switch answer {
        case .subscribed, .subscribedUnchecked, .onServer: true
        case .notSubscribed, .notReached, .setOut, .keptApart, .accountChanged: false
        }
    }

    /// The ONE place a statement about a subscription goes to the account:
    /// subscribing, unsubscribing, a retired token twin, a new link.
    /// Every statement of this store passes here: the seam a witness
    /// counts, `stateSubscription` everywhere else.
    var notesSubscription: (String, Bool) -> Void = { PodcastSubscriptions.stateSubscription($0, subscribed: $1) }

    static func stateSubscription(_ feedURL: String, subscribed: Bool) {
        UserChoiceCloudSync.shared.noteSubscription(feedURL: feedURL, subscribed: subscribed)
    }

    /// Whether following a new link withdraws the old address from the
    /// account: only when the two are different feeds. The key is the
    /// subscription's identity, so the same link in another spelling is the
    /// same subscription.
    nonisolated static func withdrawsOldAddress(oldFeedURL: String, newURL: String) -> Bool {
        PodcastIdentity.feedKey(oldFeedURL) != PodcastIdentity.feedKey(newURL)
    }

    /// A refused feed gets a new link from the person: the new address is
    /// followed and stated, the old statement withdrawn. A new link that
    /// fails too marks the old one again, so nothing silently disappears,
    /// and its answer is handed back for the sentence the page says (nil for
    /// a feed that is not marked, and while a hand-over is held).
    @discardableResult
    func replaceAdoption(feedKey: String, newURL: String) -> Task<SubscribeTap?, Never>? {
        guard takesActs() else { return nil }
        guard let entry = feedsNotFollowed[feedKey] else { return nil }
        FeedAdoptionPending.clear(feedKey: feedKey, defaults: defaults)
        feedsNotFollowed = FeedAdoptionPending.pending(defaults: defaults)
        let turn = stockTurn
        return Task { [weak self] in
            guard let self else { return nil }
            let answer = await self.subscribeUnlessOnServer(urlString: newURL, notesCloud: true, adopting: false,
                                                            isSingleUserAct: true, turn: turn)
            switch answer {
            case .accountChanged:
                // The old address was the other account's; its statement is
                // open there, and only the person hears of it here.
                self.tapFailureAlreadyHeld = false
                self.tapFailureNotice = Self.accountChangedSentence
            case .subscribed, .subscribedUnchecked:
                // The same feed under the same key (the same link, other
                // case, tracking parameters): withdrawing the old address
                // would withdraw the subscription just stated.
                if Self.withdrawsOldAddress(oldFeedURL: entry.feedURL, newURL: newURL) {
                    self.notesSubscription(entry.feedURL, false)
                }
            case .onServer:
                // Held on Audiobookshelf: nothing was stated here, so the old
                // address is not withdrawn either, and nothing waits.
                break
            case .notSubscribed, .notReached, .setOut, .keptApart:
                self.markNotFollowed(feedURL: entry.feedURL, reason: entry.reason, status: entry.status,
                                     statementT: entry.statementT)
            }
            Logger.rss.notice("SUBSCRIBE new link for refused feed: \(feedKey, privacy: .private(mask: .hash)) answer=\(answer.logName, privacy: .public)")
            return SubscribeTap.local(answer)
        }
    }

    /// Access may have arrived: every feed waiting for a sign-in gets its
    /// one fresh attempt (a second failure marks it again). While a
    /// hand-over is held the feeds that wait are the account's before: it is
    /// tried first, and none is asked while it stays held.
    func retryAfterAccess(by occasion: String) {
        accessArrivals += 1
        guard settlesHold() else {
            Logger.rss.notice("SUBSCRIBE no retry after access by=\(occasion, privacy: .public): the hand-over is held")
            return
        }
        let keys = FeedAdoptionPending.retryOnNewAccess(feedsNotFollowed)
        Logger.rss.notice("SUBSCRIBE retry after access by=\(occasion, privacy: .public) feeds=\(keys.count)")
        for key in keys { retryAdoption(feedKey: key) }
    }

    /// How often access arrived in this run. A feed refused after its request
    /// saw another number than before it is asked once more (`follow`).
    private var accessArrivals = 0

    private var accessObserver: NSObjectProtocol?

    /// The person dismisses the placeholder: a LOCAL choice. The account
    /// keeps the subscription (unsubscribing lives at the show, on a device
    /// that holds it); this device stops offering the feed until the
    /// account brings a newer statement than the one dismissed.
    func removeNotFollowed(feedKey: String) {
        guard takesActs() else { return }
        guard let entry = feedsNotFollowed[feedKey] else { return }
        FeedAdoptionPending.mark(feedKey: feedKey, feedURL: entry.feedURL, reason: .dismissed,
                                 statementT: entry.statementT, defaults: defaults)
        feedsNotFollowed = FeedAdoptionPending.pending(defaults: defaults)
        Logger.rss.notice("SUBSCRIBE cloud adoption dismissed here: \(feedKey, privacy: .private(mask: .hash))")
    }

    /// A placeholder show for the surfaces that take a `PodcastShow` (the
    /// login form): host as title, no episodes, nothing persisted.
    nonisolated static func placeholderShow(feedKey: String, feedURL: String) -> PodcastShow {
        let host = PodcastIdentity.feedHost(feedURL)
        return PodcastShow(id: feedKey, title: host.isEmpty ? feedURL : host, author: nil,
                    artworkURL: nil, description: nil, feedURL: feedURL, episodes: [])
    }

    /// The family's view of the local list: feed key ⇒ address, mirrors
    /// excluded (a mirror is the server's list, not a choice); nil until
    /// the store has loaded, so nothing reads an unloaded store as empty.
    func subscriptionsForCloud() -> [String: String]? {
        guard isLoaded else { return nil }
        var out: [String: String] = [:]
        for show in shows where show.origin == nil {
            out[PodcastIdentity.feedKey(show.feedURL)] = show.feedURL
        }
        return out
    }

    // MARK: - The owner of the subscriptions

    static let shelfFamily = "subscriptions"
    /// The subscriptions' way through the shelf (`ShelfFollower`); nil
    /// without a shelf.
    private lazy var follower: ShelfFollower? = database.restingShelf.map {
        ShelfFollower(family: Self.shelfFamily, shelf: $0, label: "SUBSTORE")
    }

    /// What rests for an account: its whole shows with their episodes (the
    /// way back needs no feed), and the feeds of its account still waiting
    /// for a sign-in, as stored. Downloads are files of the device and stay.
    nonisolated struct Resting: Codable, Equatable {
        var shows: [PodcastShow]
        var waiting: Data?
        /// Rows of the account this build could not decode, as stored. They
        /// rest with the account and come back to its rows unread.
        var unread: PodcastRowStore.RawRows? = nil
        /// The feeds of the account followed without having read
        /// Audiobookshelf (`uncheckedFeedKeys`): the same feed followed by
        /// the next account is not theirs to settle.
        var unchecked: [String]? = nil
    }

    /// The guids a resting stock of this family expects back; empty without
    /// a shelf, nil when a rest cannot be read (then no shownotes go).
    private func restingGuids() async -> Set<String>? {
        guard let shelf = database.restingShelf else { return [] }
        let found = await Self.restingGuids(on: shelf, family: Self.shelfFamily)
        if found == nil { Logger.rss.error("SUBROWS notes kept: a resting stock could not be read") }
        return found
    }

    /// Reads every rest of `family` off the main actor: a rest holds whole
    /// shows with their episodes. The holder's own rest is skipped: it stays
    /// on the shelf after a way back, and its stock is the one in the rows.
    @concurrent
    private nonisolated static func restingGuids(on shelf: RestingShelf, family: String) async -> Set<String>? {
        do {
            var guids: Set<String> = []
            let holder = try shelf.holding(of: family)?.owner
            for owner in try shelf.owners(of: family) where owner != holder {
                guard let rest = try shelf.rest(Resting.self, of: family, owner: owner) else { continue }
                for show in rest.shows { guids.formUnion(show.episodes.map(\.guid)) }
                guids.formUnion(rest.unread?.episodes.map(\.guid) ?? [])
            }
            return guids
        } catch {
            return nil
        }
    }

    /// The rows this build cannot decode, as stored; nil when there are
    /// none. Only a start that missed rows, or rows that came back, can
    /// leave such rows. Reading them decodes every episode, so it runs off
    /// the main actor: until it has run, this throws and the hand-over
    /// holds, and the next round finds them read.
    private func undecodedRows() throws -> PodcastRowStore.RawRows? {
        guard rowChain.startIncomplete else { return nil }
        if let rawRows { return rawRows.isEmpty ? nil : rawRows }
        if rawReading == nil {
            let database = self.database
            rawReading = Task { [weak self] in
                // Read after the chain, never beside it (the chain's one
                // rule): a hand-over right after a replacement would see the
                // rows before its write landed. A write handed over meanwhile
                // makes the read stale, and the next question reads again.
                guard let chain = self?.rowChain else { return }
                let read = await chain.readAfterTheChain { await Self.readUndecoded(database) }
                guard let self else { return }
                self.rawReading = nil
                guard let read else {
                    Logger.rss.notice("SUBSTORE unread rows read beside a write; read again at the next question")
                    return
                }
                switch read {
                case .success(let raw): self.rawRows = raw
                case .failure(let error):
                    Logger.rss.error("SUBSTORE unread rows not read: \(FailureReason.of(error), privacy: .public)")
                }
            }
        }
        Logger.rss.notice("SUBSTORE owner held: the unread rows are being read")
        throw RawRowsNotReadYet()
    }

    /// The read itself, off the caller's executor (`@concurrent`): it
    /// decodes every episode.
    @concurrent nonisolated private static func readUndecoded(_ database: MaerDatabase) async -> Result<PodcastRowStore.RawRows, Error> {
        do {
            guard let reader = try database.readerNow() else { return .success(.init()) }
            return .success(try PodcastRowStore.undecodedNow(reader: reader))
        } catch {
            return .failure(error)
        }
    }

    /// The undecodable rows as read off the main actor; nil until read.
    private var rawRows: PodcastRowStore.RawRows?
    private var rawReading: Task<Void, Never>?
    private struct RawRowsNotReadYet: Error {}

    /// Hands the subscriptions to the account signed in now (`scope`) by the
    /// shelf's one rule (`RestingShelf.handOver`). False while that cannot
    /// happen (the stock not loaded or its rows unread, a rest not laid);
    /// the choice runner then holds its round, since the round would carry
    /// the holder's shows to `scope`. The replacement unsubscribes nothing:
    /// no removal is told to the account, a gpodder server or the history.
    func follow(owner scope: String, previous: String? = nil) -> Bool {
        guard let follower else { return true }
        let rested = shows.count
        guard let step = follower.follow(
            to: scope, previous: previous, unread: !isLoaded || rowChain.startReadFailed, landing: .marked,
            landed: { [database] name in
                try OwnerMark.stands(family: Self.shelfFamily, replacement: name, database: database)
            },
            current: {
                // The picture of the holder's stock is taken here, at the
                // lay, with the rows this build cannot read.
                // An unread episode whose show was unsubscribed since left
                // the rows with it (cascade); the rows read before still name
                // it, and it does not rest.
                let read = try undecodedRows()
                let unread = read?.standing(under: Set(shows.map(\.id)))
                let gone = (read?.episodes.count ?? 0) - (unread?.episodes.count ?? 0)
                Logger.rss.notice("SUBSTORE owner rest taken at=\(Date().timeIntervalSince1970, privacy: .public) shows=\(self.shows.count) unreadShows=\(unread?.shows.count ?? 0) unreadEpisodes=\(unread?.episodes.count ?? 0) gone=\(gone)")
                let unchecked = uncheckedFeedKeys().sorted()
                return Resting(shows: shows, waiting: try waitingFeeds(), unread: unread, unchecked: unchecked.isEmpty ? nil : unchecked)
            },
            replace: { rest, owner, _ in try replace(with: rest, for: owner) }) else {
            noteHeld(for: scope, previous: previous)
            return false
        }
        if step != .unread {
            // A hold for another account ends without its hand-over.
            if heldFor?.scope == scope { heldFor = nil } else { endHold() }
        }
        switch step {
        case .kept: return true
        case .first: Logger.rss.notice("SUBSTORE owner first shows=\(rested)")
        case .unread:
            noteHeld(for: scope, previous: previous)
            Logger.rss.notice("SUBSTORE owner held: stock not loaded")
        case .moved: Logger.rss.notice("SUBSTORE owner moved rested=\(rested) shows=\(self.shows.count)")
        }
        return step != .unread
    }

    /// Counts the changes of the account the stock is for. What begins under
    /// one account and waits (the disk, a feed, the server) carries the
    /// count and asks it before every write, or it lands with the next one.
    private(set) var stockTurn = 0
    /// The account a held hand-over waits for and the one before it: the
    /// stock is still that one's, which is not signed in any more.
    private var heldFor: (scope: String, previous: String?)?

    /// Every pass of the account before ends, and none of its fetches keeps
    /// this account from asking the same feed.
    private func leaveStock() {
        // A hold begins and ends without a change of the shows, and the tab
        // reads both (`stockTurn`, `awaitsHandOver`).
        objectWillChange.send()
        stockTurn += 1
        adoptingFeedKeys = []
        answeredTwins = [:]
    }

    /// A hand-over that cannot happen yet: with another account than the
    /// holder signed in, the passes of the holder end here already. A
    /// holding that names nobody or does not read names no other account:
    /// then only an owner before this one (`previous`) does, or the account
    /// that always was here could follow no feed again.
    private func noteHeld(for scope: String, previous: String?) {
        guard heldFor?.scope != scope else { return }
        var before = previous
        do {
            before = try follower?.stockHolder() ?? previous
        } catch {
            Logger.rss.notice("SUBSTORE holder not read while held reason=\(FailureReason.of(error), privacy: .public)")
        }
        guard let before else { return }
        // The holder is back: the stock is its own and waits for nobody.
        guard before != scope else { return endHold() }
        heldFor = (scope, previous)
        leaveStock()
    }

    /// A hold ends without its hand-over: the stock stays the holder's, and
    /// what the account in between began under the hold ends with it.
    private func endHold() {
        guard heldFor != nil else { return }
        heldFor = nil
        leaveStock()
    }

    /// Nobody is signed in: the stock stays with this device, and no
    /// hand-over is waited for. The next sign-in asks anew.
    func signedOut() { endHold() }

    /// Whether an act of the person on a show or on a feed that waits may
    /// go on. While a hand-over is held the pages show the account before:
    /// the act tries the hand-over again and ends, also when it succeeds now.
    /// What it meant is not of the account signed in, whose own of the same
    /// feed stays.
    func takesActs() -> Bool {
        guard heldFor != nil else { return true }
        let settled = settlesHold()
        Logger.rss.notice("SUBSTORE act not done, the hand-over was held handedOverNow=\(settled)")
        return false
    }

    /// Whether the stock is still the one `turn` was taken for; a line when
    /// it is not.
    private func stillHolds(_ turn: Int, _ what: String) -> Bool {
        if turn == stockTurn { return true }
        Logger.rss.notice("SUBSCRIBE \(what, privacy: .public) ended: the subscriptions are another account's since")
        return false
    }

    /// Whether a feed decided at `turn` may come into the stock now. A held
    /// hand-over is tried again first: with the sync switch off no round
    /// asks for it.
    private func mayLand(_ turn: Int) -> Bool { settlesHold() && stillHolds(turn, "follow") }

    /// Tries a held hand-over again; true when none is held any more. A pass
    /// over the whole stock begins with it: the hold counted the change
    /// already, so one that began under it would not see the hand-over.
    private func settlesHold() -> Bool {
        if let held = heldFor { _ = follow(owner: held.scope, previous: held.previous) }
        return heldFor == nil
    }

    /// The stock an answer is asked for, taken before its fetch: a held
    /// hand-over is tried first, and there is none while it stays held.
    func settledTurn() -> Int? { settlesHold() ? stockTurn : nil }

    /// Whether a hand-over is held: the stock is still the one of an account
    /// that is not signed in any more.
    var awaitsHandOver: Bool { heldFor != nil }

    /// The same for the account signed in now, also after a start that no
    /// longer remembers the hold (`ShelfFollower.awaits`).
    func awaitsHandOver(to account: String?) throws -> Bool {
        if awaitsHandOver { return true }
        guard let account, let follower else { return false }
        return try follower.awaits(account)
    }

    /// Tries that hand-over again.
    func takeUpHandOver(to account: String) {
        _ = follow(owner: account, previous: heldFor?.previous)
    }

    /// The feeds waiting for a sign-in, as stored.
    private func waitingFeeds() throws -> Data? {
        try defaults.object(forKey: AppStorageKeys.podcastFeedsNeedingSignIn).map {
            try PropertyListSerialization.data(fromPropertyList: $0, format: .binary, options: 0)
        }
    }

    /// The shows of the new owner replace the ones here; the holding settles
    /// once the rows hold them.
    private func replace(with incoming: Resting?, for owner: String) throws {
        // Everything that can throw comes first: a replacement that throws
        // touches nothing (the hand-over of an unfinished replacement asks
        // here without asking `current()` before, so the read of the unread
        // rows may start only now).
        let leaving = try undecodedRows() ?? .init()
        let waiting = try incoming?.waiting.map { try PropertyListSerialization.propertyList(from: $0, format: nil) }
        // The hold counted this change already: what the new account began
        // since is its own.
        if heldFor?.scope != owner { leaveStock() }
        defaults.set(waiting, forKey: AppStorageKeys.podcastFeedsNeedingSignIn)
        feedsNotFollowed = FeedAdoptionPending.pending(defaults: defaults)
        defaults.set(incoming?.unchecked, forKey: AppStorageKeys.podcastServerUncheckedFeeds)
        shows = incoming?.shows ?? []
        // The owner changed, and the shows before rest on the shelf, the
        // rows this build cannot read with them. In the same transaction as
        // the new shows and the mark: those rows leave the tables, and the
        // unread rows of the incoming account come back as they are.
        let carried = PodcastRowStore.carriedRows(leaving: leaving, coming: incoming?.unread ?? .init(),
                                                  keptShows: Set(shows.map(\.id)),
                                                  keptEpisodes: Set(shows.flatMap { $0.episodes.map(\.guid) }))
        save(emptying: .allowed, also: carried)
        // What stands unread in the rows now follows the write that lands,
        // never its intent: the write may fail or be refused. So the memo
        // goes, and the next question reads the table again.
        rawRows = nil
        if !(incoming?.unread?.isEmpty ?? true) { rowChain.noteRowsNotRead() }
    }

    /// The person's unsubscribe for gpodder's next round. Its list is of the
    /// account gpodder follows, so nothing is noted while another one holds
    /// the subscriptions, or while nobody can say whose they are: the round
    /// of the account before would take the feed from its server.
    /// One left while gpodder is off keeps its moment, `leftMs`.
    private func noteForGPodder(_ feedURL: String, leftMs: Double) {
        do {
            guard try !awaitsHandOver(to: AccessFollowers.identity),
                  try follower?.shelf.isLeft(GPodderSync.shelfFamily, byHolderOf: Self.shelfFamily) != true else { return }
        } catch {
            Logger.gpodder.error("GPODDER unsubscribe not noted, the account it follows does not read reason=\(FailureReason.of(error), privacy: .public)")
            return
        }
        Self.recordUserRemovedFeed(GPodderVisibleSubscriptions.form(feedURL), address: feedURL,
                                   leftOffMs: defaults.bool(forKey: AppStorageKeys.gpodderEnabled) ? nil : leftMs, defaults: defaults)
    }

    /// The feeds the USER unsubscribed under the gpodder account signed in
    /// now, in gpodder's form (`GPodderVisibleSubscriptions.form`). The only
    /// removes the gpodder sync may push to the server without the two-sync
    /// confirmation.
    nonisolated static func userRemovedFeeds(defaults: UserDefaults = AppStorageKeys.store) -> Set<String> {
        Set(GPodderUnsubscribe.waiting(in: defaults).filter { $0.goesOut(in: defaults) }.map(\.feed))
    }

    /// `address`: the one it was followed under; only its mark is kept,
    /// beside those of the other podcasts of this form that wait already.
    /// `leftOffMs`: when it was left, for one left while gpodder is off.
    nonisolated static func recordUserRemovedFeed(_ norm: String, address: String? = nil, leftOffMs: Double? = nil,
                                                  defaults: UserDefaults = AppStorageKeys.store) {
        let waiting = GPodderUnsubscribe.waiting(in: defaults)
        let isThis = { (entry: GPodderUnsubscribe) in entry.feed == norm && entry.goesOut(in: defaults) }
        var places = Set(waiting.filter(isThis).flatMap { $0.places ?? [] })
        if let address { places.insert(GPodderUnsubscribe.place(of: address)) }
        GPodderUnsubscribe.keep(waiting.filter { !isThis($0) } + [
            .init(feed: norm, account: AccountStamp.now(.gpodder, in: defaults), leftOffMs: leftOffMs,
                  places: places.isEmpty ? nil : places.sorted()),
        ], in: defaults)
    }

    /// Which podcasts the entries of `userRemovedFeeds` mean, by their form.
    nonisolated static func userRemovedPlaces(defaults: UserDefaults = AppStorageKeys.store) -> [String: Set<String>] {
        Dictionary(GPodderUnsubscribe.waiting(in: defaults).filter { $0.goesOut(in: defaults) }.map { ($0.feed, Set($0.places ?? [])) },
                   uniquingKeysWith: { $0.union($1) })
    }

    /// Takes the sent ones out, and those made with no gpodder set up once
    /// one is: they never go to it. One of another gpodder account waits
    /// until that one is back.
    nonisolated static func consumeUserRemovedFeeds(_ applied: Set<String>, defaults: UserDefaults = AppStorageKeys.store) {
        GPodderUnsubscribe.keep(GPodderUnsubscribe.waiting(in: defaults).filter {
            $0.goesOut(in: defaults) ? !applied.contains($0.feed) : $0.account != nil
        }, in: defaults)
    }

    /// A fresh parse under a held show's key that is not that show
    /// (`PodcastIdentity.sameKey`) leaves the show as it was: the merge
    /// takes the fresh title and address, and the held feed would be
    /// fetched no more. A line says why, the addresses as hashes; nil for
    /// the same feed, and for a held show without episodes that takes the
    /// parse (said in its own line).
    private func keptApart(held: PodcastShow, fresh: PodcastShow, by entry: String) -> FollowOutcome? {
        let verdict = PodcastIdentity.sameKey(stored: held, fresh: fresh)
        guard verdict != .same else { return nil }
        // Hashes only (`addressLine`), never the address.
        let heldLine = PodcastIdentity.addressLine(held.feedURL)
        let freshLine = PodcastIdentity.addressLine(fresh.feedURL)
        if verdict == .adopted {
            Logger.rss.notice("SUBSCRIBE adopted by=\(entry, privacy: .public) verdict=adopted held=\(heldLine, privacy: .public) fresh=\(freshLine, privacy: .public)")
            return nil
        }
        Logger.rss.notice("SUBSCRIBE kept apart by=\(entry, privacy: .public) verdict=\(String(describing: verdict), privacy: .public) held=\(heldLine, privacy: .public) fresh=\(freshLine, privacy: .public)")
        return .keptApart(title: held.title)
    }

    /// What the person hears when a new link was a show they already follow
    /// and what they heard moved to it.
    static var mergedSentence: String {
        String(localized: "You already have this show. Your listening positions moved to it.")
    }

    /// What the person hears when an address counts as a show they follow.
    static func keptApartSentence(_ title: String) -> String {
        String(localized: "This address counts in Mär as the same feed as “\(title)”, which you already follow. No second subscription was made.")
    }

    /// Folds a fresh parse of a followed show into its stock, the same merge
    /// a refresh does (a union, the store facts survive). For whoever fetched
    /// the feed for one episode: the episode is then in the stock the
    /// resolver reads, and opening it asks the network no second time. The
    /// per-show limit is left to the next refresh, so the episode that was
    /// just looked for is not cut again in the same breath. Returns the
    /// number of episodes the stock gained, nil for a show not followed here.
    @discardableResult
    func absorb(_ fresh: PodcastShow, showId: String) async -> Int? {
        await ensureLoaded()
        guard let idx = shows.firstIndex(where: { $0.id == showId }) else { return nil }
        let stored = shows[idx]
        guard keptApart(held: stored, fresh: fresh, by: "absorb") == nil else { return nil }
        shows[idx] = PodcastIdentity.merge(stored, fresh)
        save()
        // What arrived here would not arrive again at the next refresh.
        UpNextArrivals.take([(stored: stored, merged: shows[idx])], queue: upNext, store: defaults)
        return shows[idx].episodes.count - stored.episodes.count
    }

    /// Load a show's full history via PodcastIndex (if a key is set) and merge
    /// it into the persisted episodes. Same `rss:<feedKey>:<guid>` ids as the
    /// feed → dedup + shared progress key. Returns: number of NEW episodes added.
    /// The number of episodes added, or nil when the history could not be
    /// asked for: a failed lookup is no finding, and "no further episodes"
    /// would say one. The same holds when nobody may be asked (the
    /// directory is off in the sources, or no key) and when the show is not
    /// followed here: each says its reason, and none of them is a zero.
    func loadFullHistory(showId: String) async -> Int? {
        await ensureLoaded()
        guard AppStorageKeys.podcastIndexActive else {
            Logger.library.notice("PODCAST full history not asked reason=directoryOff show=\(showId, privacy: .private(mask: .hash))")
            return nil
        }
        guard let show = shows.first(where: { $0.id == showId }) else {
            Logger.library.notice("PODCAST full history not asked reason=notFollowed show=\(showId, privacy: .private(mask: .hash))")
            return nil
        }
        guard let added = await Self.historyAdditions(of: show, browsed: false, defaults: defaults) else { return nil }
        guard !added.isEmpty else { return 0 }
        // Looked up again: the store may have changed while the directory answered.
        guard let idx = shows.firstIndex(where: { $0.id == showId }) else { return nil }
        let known = Set(shows[idx].episodes.map(\.guid))
        let fresh = added.filter { !known.contains($0.guid) }
        guard !fresh.isEmpty else { return 0 }
        shows[idx].episodes = (shows[idx].episodes + fresh).sorted { $0.pubDate > $1.pubDate }
        save()
        return fresh.count
    }

    /// The full history of a show browsed without a subscription: the show
    /// with the directory's episodes merged in, for the page to hold during
    /// the visit, and how many came. Nothing is stored. Nil under the same
    /// conditions as for a followed show: the directory is off, or it failed.
    static func browsedHistory(of show: PodcastShow,
                               defaults: UserDefaults = AppStorageKeys.store) async -> (show: PodcastShow, added: Int)? {
        guard AppStorageKeys.podcastIndexActive else {
            Logger.library.notice("PODCAST full history not asked reason=directoryOff browsed show=\(show.id, privacy: .private(mask: .hash))")
            return nil
        }
        guard let added = await historyAdditions(of: show, browsed: true, defaults: defaults) else { return nil }
        var grown = show
        grown.episodes = (show.episodes + added).sorted { $0.pubDate > $1.pubDate }
        return (grown, added.count)
    }

    /// The directory's episodes of `show` that the show does not hold yet,
    /// newest first, or nil when the directory failed. Writes nothing: a
    /// followed show merges them into the store, a browsed one into the page
    /// for the visit. Same `rss:<feedKey>:<guid>` ids as the feed, so they
    /// dedup and share the progress key. `ask` is the directory; a witness
    /// answers it without the network, and hands in the own servers it set
    /// (`ownHosts`, the servers set up on the device when nil).
    static func historyAdditions(
        of show: PodcastShow, browsed: Bool, defaults: UserDefaults = AppStorageKeys.store,
        ownHosts: Set<String>? = nil,
        ask: (String) async throws -> [PodcastIndexEpisode] = { feedURL in
            try await PodcastIndexDirectory(key: AppStorageKeys.podcastIndexEffectiveKey,
                                            secret: AppStorageKeys.podcastIndexEffectiveSecret)
                .episodes(feedURL: feedURL)
        }
    ) async -> [PodcastEpisode]? {
        // The directory is a third party: an address that carries access
        // or belongs to a private feed is never sent to it.
        guard !staysHome(show.feedURL, defaults: defaults, ownHosts: ownHosts) else {
            Logger.library.notice("PODCAST full history not asked reason=privateFeed\(browsed ? " browsed" : "", privacy: .public) show=\(show.id, privacy: .private(mask: .hash))")
            return nil
        }
        let indexEpisodes: [PodcastIndexEpisode]
        do {
            indexEpisodes = try await ask(show.feedURL)
        } catch {
            Logger.library.notice("PODCAST full history failed reason=\(FailureReason.of(error), privacy: .public)\(browsed ? " browsed" : "", privacy: .public)")
            return nil
        }
        let key = PodcastIdentity.feedKey(show.feedURL)
        var seen = Set(show.episodes.map { $0.guid })
        var added: [PodcastEpisode] = []
        for pi in indexEpisodes {
            guard let audio = pi.enclosureUrl, !audio.isEmpty else { continue }
            let guid = "rss:\(key):\(pi.guid ?? audio)"   // like RSSFeedParser
            guard seen.insert(guid).inserted else { continue }
            added.append(PodcastEpisode(
                guid: guid,
                title: pi.title ?? String(localized: "Untitled Episode"),
                audioURL: audio,
                pubDate: (pi.datePublished ?? 0) * 1000,
                duration: PodcastDuration.known(pi.duration ?? 0),
                description: pi.description,
                // PodcastIndex answers "" for an episode without a picture.
                imageURL: PodcastCover.present(pi.image)
            ))
        }
        // The same counts as the refresh line, for the other way episodes
        // reach the stock; a browsed show says so, it is not in the store.
        Logger.rss.notice("PODCAST full history\(browsed ? " browsed" : "", privacy: .public) show=\(show.id, privacy: .private(mask: .hash)) stock=\(show.episodes.count) directory=\(indexEpisodes.count) added=\(added.count)")
        return added.sorted { $0.pubDate > $1.pubDate }
    }

    // MARK: - Import (OPML / Apple Podcasts)

    /// Result of an import for UI feedback.
    struct ImportResult {
        var subscribed = 0        // newly/refreshed subscribed
        var failed = 0            // feed not loadable
        var progressApplied = 0   // episodes with applied progress/played
        var paidSkipped = 0       // paid/exclusive subs without a public feed
        /// Free twins of an already-subscribed premium feed. Skipped, their
        /// stored progress redirected onto the premium episodes.
        var freeTwinsSkipped = 0
        /// Their titles: the paid one is found by its name alone, so the
        /// person sees which were meant.
        var freeTwinTitles: [String] = []
        /// Shows the import named that this device already followed.
        var alreadySubscribed = 0
        /// Shows the import named that are subscribed on Audiobookshelf and
        /// not here; none of them was subscribed locally.
        var onServer = 0
        /// Audiobookshelf could not be read, so the import set out: which
        /// show lies there was unknown, and nothing was subscribed. Also set
        /// when that held only for feeds whose shows there did not read.
        var serverUnread = false
        var onServerTitles: [String] = []
        /// Of the states of those shows: sent to the server, of them the
        /// finished ones, and kept because the server knew as much or more.
        var sentToServer = 0
        var sentFinished = 0
        var keptOnServer = 0
        /// States the server did not take (its progress could not be read,
        /// or the write failed), by the source's show. A second run sends
        /// them again; what was sent is then the server's and stays out.
        var notSent: [NotSentGroup] = []
        /// Feeds that parsed into a valid show but brought no episode. They
        /// ARE subscribed. Counted here instead of raising an alert per feed:
        /// a run over hundreds would have shown the last empty one by name
        /// and hidden the rest.
        var emptyFeeds = 0
        /// Titles of the shows that are new through this import.
        var subscribedTitles: [String] = []
        /// Of `progressApplied`, the states that mark an episode finished.
        var finishedApplied = 0
        /// States that met a newer or finished local entry and stayed out.
        var keptLocal = 0
        /// Of `keptLocal`: states this device already knew (finished here,
        /// known from iCloud or an earlier import, or newer here).
        var keptKnown = 0
        /// Of `keptLocal`: states with nothing to take over (under a second
        /// played, not finished). On a fresh device this is the whole count.
        var nothingToAdopt = 0
        /// Titles of the states no episode claimed. Named, not only
        /// counted, so a half success is visible.
        var unmatched: [String] = []
        /// The same states, grouped by the show the SOURCE named, with the
        /// ladder's reasons: the surface reports itself.
        var unmatchedGroups: [UnmatchedGroup] = []
        /// States the ladder placed only because the source was asked for
        /// the episode by itself, grouped by show. Pocket Casts only.
        var lookupGroups: [LookupGroup] = []
        var lookupAsked = 0
        var lookupAnswered = 0
        /// Feeds that did not answer in this run, by the source's title.
        /// Each is marked for "Not followed yet" and can be asked again.
        var unreached: [Unreached] = []
        /// Set when the system ended the background time: shows asked by
        /// then. The run stopped there; a second run continues.
        var stoppedAt: Int?
        /// Feeds never asked because the run stopped first.
        var notAsked = 0
        /// Another account signed in while the import ran: it ended there,
        /// and nothing after that moment was taken over.
        var accountChanged = false
        /// How many shows the source names, followed or not (`ForeignLibrary.showsInSource`).
        var showsInSource: Int?

        /// The import's one summary line: numbers only, no address.
        func summary(read: Int, states: Int) -> String {
            "read=\(read) followed=\(subscribed) already=\(alreadySubscribed) onServer=\(onServer) notReached=\(failed) "
                + "paid=\(paidSkipped) states=\(states) applied=\(progressApplied) serverUnread=\(serverUnread) "
                + "inSource=\(showsInSource.map(String.init) ?? "-")"
        }
    }

    struct Unreached: Identifiable, Equatable {
        var title: String
        var reason: FeedAdoptionPending.Reason
        var status: Int?
        /// Two feeds can carry the same title in one source.
        let id = UUID()
    }

    struct LookupGroup: Identifiable {
        var show: String
        var id: String { show }
        var count = 0
    }

    struct NotSentGroup: Identifiable, Equatable {
        var show: String
        var id: String { show }
        var count = 0
    }

    struct UnmatchedGroup: Identifiable {
        /// The show as the source calls it, else the feed's host.
        var show: String
        var id: String { show }
        var count = 0
        var reasons: [ForeignStateMatcher.UnmatchedReason: Int] = [:]
        /// What the feed carries here: episode count and oldest date (ms).
        var feedEpisodes = 0
        var oldestInFeed: Double?
        var titles: [String] = []
    }

    /// Follows every feed of a bulk run: up to `FeedFetchPatience.bulkWidth`
    /// in flight, one attempt each with a short silence limit. A dead feed
    /// costs seconds instead of a minute, and four of them do not wait for
    /// each other. Each answer comes back as its own value, in source order.
    /// A bulk run is the person acting, but not on THIS feed. A show held
    /// here already is answered without a fetch: a second run after an
    /// abort gets to its states without asking the network again.
    /// `answered` hears each feed as it is done, on the main actor.
    /// `shouldStop` is asked before each new fetch: once it says yes, the
    /// feeds in flight finish and no new one starts. A feed never asked
    /// stays nil, which is not an answer. A show subscribed on
    /// Audiobookshelf and not here (`onServer`, by feed key) is answered
    /// as such without a fetch and is not subscribed locally: the two
    /// sources hold a show exclusively. A feed of `setOut`, named by the
    /// server while its show does not read, is not asked.
    private func followAll(_ feeds: [String],
                           onServer: [String: PodcastShow] = [:],
                           setOut: Set<String> = [], turn: Int,
                           shouldStop: @MainActor () -> Bool = { false },
                           answered: @MainActor (Int, FollowOutcome) -> Void) async -> [FollowOutcome?] {
        var outcomes = [FollowOutcome?](repeating: nil, count: feeds.count)
        var toFetch: [Int] = []
        for (index, feed) in feeds.enumerated() {
            let key = PodcastIdentity.feedKey(feed)
            if let held = shows.first(where: { PodcastIdentity.feedKey($0.feedURL) == key }) {
                // A held key is not fetched and the show stays as it was;
                // another address as written may be another feed.
                if PodcastIdentity.strictAddress(held.feedURL) != PodcastIdentity.strictAddress(feed) {
                    // Hashes only (`addressLine`), never the address.
                    let heldLine = PodcastIdentity.addressLine(held.feedURL)
                    let freshLine = PodcastIdentity.addressLine(feed)
                    Logger.rss.notice("SUBSCRIBE kept apart by=import verdict=notFetched held=\(heldLine, privacy: .public) fresh=\(freshLine, privacy: .public)")
                }
                let outcome = FollowOutcome.followed(title: held.title, wasNew: false, episodes: held.episodes.count,
                                                     showId: held.id)
                outcomes[index] = outcome
                answered(index, outcome)
            } else if let server = onServer[key] {
                let outcome = FollowOutcome.onServer(title: server.title)
                outcomes[index] = outcome
                answered(index, outcome)
            } else if setOut.contains(key) {
                Logger.rss.notice("SUBSCRIBE set out by=import, its show on Audiobookshelf did not read: \(key, privacy: .private(mask: .hash))")
            } else {
                toFetch.append(index)
            }
        }
        await withTaskGroup(of: (Int, FollowOutcome).self) { group in
            var next = 0
            while next < min(FeedFetchPatience.bulkWidth, toFetch.count), !shouldStop() {
                let index = toFetch[next]
                group.addTask { (index, await self.follow(urlString: feeds[index], isSingleUserAct: false, patience: .bulk, turn: turn)) }
                next += 1
            }
            for await (index, outcome) in group {
                outcomes[index] = outcome
                answered(index, outcome)
                guard next < toFetch.count, !shouldStop() else { continue }
                let following = toFetch[next]
                group.addTask { (following, await self.follow(urlString: feeds[following], isSingleUserAct: false, patience: .bulk, turn: turn)) }
                next += 1
            }
        }
        return outcomes
    }

    /// The free twins this run skipped, by feed key, with the paid show
    /// that stands for each. The account and a server's list offer such a
    /// feed in every round, since it is never held here; fetched once, it is
    /// not fetched again while that show is held. The next start asks again.
    private var answeredTwins: [String: String] = [:]

    /// The held paid show that stands for a feed this run skipped. One whose
    /// sign-in cannot be read now is still that show.
    private func paidShow(standingFor feedKey: String) -> PodcastShow? {
        guard let paidId = answeredTwins[feedKey] else { return nil }
        return shows.first { $0.id == paidId && Self.premiumAnswer($0.feedURL, defaults: defaults) != false }
    }

    /// Normalized free enclosure → premium guid, collected while an import
    /// skips free twins. The matcher reads it as its twin rung. Cleared at
    /// the start of each import.
    private var twinEnclosureBridge: [String: String] = [:]

    /// Every episode this device holds a state for, in the seam the export
    /// writes and the import reads back. A finished episode without a
    /// duration carries the sentinel; it goes out as finished with no
    /// position, which is what the reader turns back into the sentinel.
    func exportableStates() -> [ForeignListeningState] {
        var states: [ForeignListeningState] = []
        for show in shows {
            for episode in show.episodes {
                guard let entry = ListeningStore.backup(episode.guid, in: defaults),
                      let state = OPMLExport.exportedState(
                        entry: entry, feedURL: show.feedURL,
                        guid: ForeignStateMatcher.rawGUID(storedGUID: episode.guid),
                        enclosureURL: episode.audioURL, link: episode.link, title: episode.title,
                        duration: episode.duration,
                        archived: ForeignMarks.isArchived(episode.guid, in: defaults)) else { continue }
                states.append(state)
            }
        }
        return states
    }

    /// Where an import stands, for the sheet that started it.
    struct ImportProgress: Equatable, Sendable {
        /// Shows asked so far, of `total`.
        var done: Int
        var total: Int
        /// True once every show is asked and the remaining states are matched.
        var matching = false
    }

    /// What one import run holds while its shows are followed: the states
    /// already decided, by their place in the source, and the counts.
    private final class ForeignRun {
        var decided = Set<Int>()
        var tally = ForeignTally()
        var done = 0
        /// Set when the system ends the background time: no new show starts.
        var stopped = false
    }

    /// The progress store re-reads what this store wrote: after a twin's
    /// redirect, a premium replacement and an import.
    private func reloadProgress() { PodcastProgressStore.shared.reload() }

    /// Where an import asks for time to finish after the app leaves the
    /// screen. The system's in the app; a witness hands in one that can say
    /// "over" when it chooses.
    var backgroundWork: any BackgroundWork = SystemBackgroundWork.app

    /// The shows subscribed on Audiobookshelf as this device holds them
    /// (source switch on, not archived). An import subscribes none of them
    /// locally. A witness hands in its own.
    var serverShows: () -> [PodcastShow] = { PodcastShowSources.absShows() }

    /// Whether `serverShows` answers for this session, and the read that
    /// makes it answer. A witness hands in its own.
    var serverShowsRead: () -> Bool = { PodcastShowSources.absShowsRead() }
    /// Whether that answer named every show: only then is a show it does
    /// not name none of the server's.
    var serverShowsWhole: () -> Bool = { PodcastShowSources.absShowsReadWhole() }
    /// The feeds of server shows that did not read and are only named:
    /// neither held nor absent.
    var serverUnreadFeedKeys: () -> Set<String> = { PodcastShowSources.absUnreadFeedKeys() }
    var readServerShows: () async -> Void = { await PodcastShowSources.readAbsShows() }

    /// The server those shows live on, for their states. A witness hands
    /// in its own.
    var serverSide: () -> any ForeignServerSide = { ABSPodcastProvider.shared }

    /// Whether Audiobookshelf holds the show of `feedKey`, as this device
    /// can answer it now (`ServerHolding`).
    func serverHolding(feedKey: String) -> ServerHolding {
        var titles: [String: String] = [:]
        for show in serverShows() where !show.feedURL.isEmpty {
            let key = PodcastIdentity.feedKey(show.feedURL)
            if titles[key] == nil { titles[key] = show.title }
        }
        return .of(feedKey: feedKey, read: serverNamedEveryShow() && !serverUnreadFeedKeys().contains(feedKey),
                   serverTitles: titles)
    }

    /// Whether a show `serverShows` does not name is not on the server.
    private func serverNamedEveryShow() -> Bool { serverShowsRead() && serverShowsWhole() }

    /// What the door of a local subscription did.
    enum LocalSubscription: Equatable {
        case subscribed
        case notSubscribed
        /// Not subscribed, and the secure connection is why
        /// (`FeedAdoptionPending.sentence`).
        case notReached(sentence: String)
        /// Audiobookshelf holds the show: no local subscription.
        case onServer(title: String)
        /// Audiobookshelf could not be read: nothing subscribed, a later
        /// attempt asks again. Only for a mechanism.
        case setOut
        /// The address counts as a held show that is another feed
        /// (`FollowOutcome.keptApart`), or is the free twin of a held paid
        /// one (`FollowOutcome.freeTwin`): nothing subscribed, the show as it
        /// was. `title` is the held show's.
        case keptApart(title: String)
        /// Audiobookshelf could not be read and the person asked: subscribed
        /// here, noted, and settled against the server on its next read.
        case subscribedUnchecked
        /// Another account signed in while the answer was on its way:
        /// nothing subscribed under either.
        case accountChanged

        /// The answer in a log line, without the show's title.
        var logName: String {
            switch self {
            case .subscribed: "subscribed"
            case .notSubscribed: "notSubscribed"
            case .notReached: "notReached"
            case .onServer: "onServer"
            case .setOut: "setOut"
            case .subscribedUnchecked: "subscribedUnchecked"
            case .keptApart: "keptApart"
            case .accountChanged: "accountChanged"
            }
        }
    }

    /// What the person reads when their own act ended this way.
    static var accountChangedSentence: String { ErrorSentence.of(SignInLeft()) }

    /// THE door of every local subscription: a show held on Audiobookshelf
    /// is not subscribed here (the two sources hold a show exclusively),
    /// and an Audiobookshelf that was not read is read first. Still unread,
    /// a mechanism subscribes nothing rather than reading "not there" into
    /// no answer, while the person's own tap subscribes here with a note
    /// that the next read settles (`settleUnchecked`). A show already held
    /// here is refreshed as before. The parameters are those of `subscribe`,
    /// `turn` and `mirror` as in `follow`.
    func subscribeUnlessOnServer(urlString: String, notesCloud: Bool = true, adopting: Bool = false,
                                 isSingleUserAct: Bool = true,
                                 statementT: Double? = nil, turn: Int? = nil,
                                 mirror: MirrorMembership? = nil) async -> LocalSubscription {
        let turn = turn ?? stockTurn
        let key = PodcastIdentity.feedKey(urlString)
        var noted = false
        if !shows.contains(where: { PodcastIdentity.feedKey($0.feedURL) == key }) {
            var holding = serverHolding(feedKey: key)
            if holding == .unread {
                await readServerShows()
                holding = serverHolding(feedKey: key)
            }
            switch holding {
            case .held(let title):
                Logger.rss.notice("SUBSCRIBE held on Audiobookshelf, not here: \(key, privacy: .private(mask: .hash))")
                return .onServer(title: title)
            case .unread:
                guard ServerHolding.whileUnread(byPerson: isSingleUserAct) == .subscribeNoted else {
                    Logger.rss.notice("SUBSCRIBE set out, Audiobookshelf unread: \(key, privacy: .private(mask: .hash))")
                    return .setOut
                }
                noted = true
            case .notThere:
                break
            }
        }
        let outcome: FollowOutcome
        if !isSingleUserAct, let paid = paidShow(standingFor: key) {
            Logger.rss.notice("SUBSCRIBE not fetched again, a held paid show stands for it: \(key, privacy: .private(mask: .hash))")
            outcome = .freeTwin(title: paid.title, redirected: 0)
        } else {
            outcome = await follow(urlString: urlString, notesCloud: notesCloud, adopting: adopting,
                                   isSingleUserAct: isSingleUserAct, statementT: statementT, turn: turn, mirror: mirror)
        }
        switch outcome {
        case .keptApart(let title), .freeTwin(let title, _): return .keptApart(title: title)
        default: break
        }
        if case .notAsked = outcome, !mayLand(turn) { return .accountChanged }
        if case .notFollowed(let reason, _) = outcome, let sentence = FeedAdoptionPending.sentence(reason, address: urlString) {
            return .notReached(sentence: sentence)
        }
        guard outcome.isHeld else { return .notSubscribed }
        guard noted else { return .subscribed }
        noteUnchecked(key, true)
        Logger.rss.notice("SUBSCRIBE here, Audiobookshelf unread, noted: \(key, privacy: .private(mask: .hash))")
        return .subscribedUnchecked
    }

    /// How far the subscriptions here are read. A pass that takes a missing
    /// show for one that is not there asks this first.
    var stockRead: ServerHolding.StockRead {
        !isLoaded || rowChain.startReadFailed ? .unread : rowChain.startIncomplete ? .incomplete : .whole
    }

    /// The feed keys subscribed here by the person while Audiobookshelf
    /// could not be read.
    func uncheckedFeedKeys() -> Set<String> {
        Set(AppStorageKeys.stringArray(AppStorageKeys.podcastServerUncheckedFeeds, defaults: defaults) ?? [])
    }

    private func noteUnchecked(_ key: String, _ noted: Bool) {
        var keys = uncheckedFeedKeys()
        if noted { keys.insert(key) } else { keys.remove(key) }
        if keys.isEmpty {
            defaults.removeObject(forKey: AppStorageKeys.podcastServerUncheckedFeeds)
        } else {
            defaults.set(keys.sorted(), forKey: AppStorageKeys.podcastServerUncheckedFeeds)
        }
    }

    /// The shows subscribed here while Audiobookshelf could not be read,
    /// settled against it after a read. Held there, their heard states go
    /// to the server's episodes over the one bridge of the import (guid,
    /// then enclosure; the newer state wins) and the local subscription
    /// goes like a mechanism removes one: no tombstone for the cloud, no
    /// gpodder intent, the local states stay. A state without an episode
    /// there keeps the local subscription, so nothing heard is lost.
    ///
    /// Once another account signed in, here or at the server, it ends: the
    /// rest stays with its note, and a later read settles it.
    func settleUnchecked() async {
        // Whose shows these are: each hand-over awaits the server.
        guard settlesHold() else { return }
        let round = AccountRound(.audiobookshelf, stock: self)
        for key in uncheckedFeedKeys().sorted() {
            // Asked per show: the hand-over of a show before awaits the server.
            let stock: ServerHolding.StockRead = stockRead
            let show = shows.first(where: { PodcastIdentity.feedKey($0.feedURL) == key })
            let holding = serverHolding(feedKey: key)
            var bridged = true
            if stock == .whole, let show, case .held = holding,
               let serverShow = serverShows().first(where: { PodcastIdentity.feedKey($0.feedURL) == key }) {
                bridged = await handOverStates(of: show, to: serverShow, round: round)
                // The show and its note are looked up by the feed: under the
                // next account they are its own.
                guard round.holds else {
                    Logger.rss.notice("SETTLE ends, the account changed")
                    return
                }
            }
            switch ServerHolding.settle(holding, everyStateBridged: bridged, stock: stock, showHere: show != nil) {
            case .noteGoes:
                noteUnchecked(key, false)
                if show == nil {
                    Logger.rss.notice("SETTLE no longer subscribed here, note goes: \(key, privacy: .private(mask: .hash))")
                } else {
                    Logger.rss.notice("SETTLE not on Audiobookshelf, stays here: \(key, privacy: .private(mask: .hash))")
                }
            case .waits:
                if stock != .whole {
                    Logger.rss.notice("SETTLE waits: the subscriptions here are not read whole stock=\(String(describing: stock), privacy: .public) key=\(key, privacy: .private(mask: .hash))")
                }
            case .handOver:
                shows.removeAll { PodcastIdentity.feedKey($0.feedURL) == key }
                // Handed over means gone here, also when it was the only one:
                // the removal is the action of this write.
                save(emptying: .allowed)
                noteUnchecked(key, false)
                Logger.rss.notice("SETTLE held on Audiobookshelf, states handed over, local removed: \(key, privacy: .private(mask: .hash))")
            case .keepsLocal:
                Logger.rss.notice("SETTLE held on Audiobookshelf, a state found no episode there, local kept: \(key, privacy: .private(mask: .hash))")
            }
        }
    }

    /// The local states of `show` handed to the server's episodes of
    /// `serverShow` through the import's bridge. True when every state found
    /// its episode and was decided there (written or kept as newer).
    private func handOverStates(of show: PodcastShow, to serverShow: PodcastShow, round: AccountRound) async -> Bool {
        let states: [ForeignListeningState] = show.episodes.compactMap { episode in
            guard let entry = ListeningStore.backup(episode.guid, in: defaults) else { return nil }
            let duration = episode.duration > 0 ? episode.duration : nil
            let write = ForeignServerProgress.write(entry, duration: episode.duration)
            return ForeignListeningState(feedURL: show.feedURL, showTitle: show.title,
                                         episodeGUID: PodcastIdentity.originalGuid(episode.guid),
                                         enclosureURL: episode.audioURL.isEmpty ? nil : episode.audioURL,
                                         episodeLink: nil, episodeTitle: episode.title,
                                         position: write.time, duration: duration, finished: write.finished,
                                         stampedAt: entry.count > 1 ? entry[1] : nil)
        }
        guard !states.isEmpty else { return true }
        var result = ImportResult()
        let plan = await applyToServer(ForeignLibrary(feedURLs: [show.feedURL], states: states),
                                       onServer: [PodcastIdentity.feedKey(show.feedURL): serverShow],
                                       round: round, run: ForeignRun(), into: &result)
        return plan.unmatched.isEmpty && result.notSent.isEmpty
    }

    /// The shows of `serverShows` that are not subscribed here, by feed key.
    func serverOnlyShows() -> [String: PodcastShow] {
        let local = Set(shows.map { PodcastIdentity.feedKey($0.feedURL) })
        var byKey: [String: PodcastShow] = [:]
        for show in serverShows() where !show.feedURL.isEmpty {
            let key = PodcastIdentity.feedKey(show.feedURL)
            if !local.contains(key), byKey[key] == nil { byKey[key] = show }
        }
        return byKey
    }

    /// The one import for every foreign source: subscribe to each feed,
    /// then hand the states to the one adopter. The caller has already
    /// read and previewed the library.
    ///
    /// A show's states are applied the moment the show is followed, over
    /// the rungs on its own handles; the rest (title, twin, a state without
    /// a show, a show followed only as a twin) waits for the plan over
    /// everything at the end. An abort in between keeps what is done, and a
    /// second run does not fetch the shows it already holds.
    func importForeignLibrary(_ library: ForeignLibrary,
                              progress: @escaping @MainActor (ImportProgress) -> Void = { _ in }) async -> ImportResult {
        // The account the person imports for; another one ends the run.
        let turn = stockTurn
        var result = ImportResult()
        result.showsInSource = library.showsInSource
        twinEnclosureBridge = [:]
        let feeds = library.feedURLs
        // One line at every way out: what was read and what was taken.
        defer {
            let summary = result.summary(read: feeds.count, states: library.states.count)
            #if DEBUG
            _testImportSummary?(summary)
            #endif
            Logger.rss.notice("FOREIGN import summary \(summary, privacy: .public)")
        }
        var statesByFeed: [String: [Int]] = [:]
        for (index, state) in library.states.enumerated() {
            if let feed = state.feedURL { statesByFeed[PodcastIdentity.feedKey(feed), default: []].append(index) }
        }
        let run = ForeignRun()
        // Time to finish if the app leaves the screen. When it runs out, the
        // shows in flight finish, no new one starts, and the summary says
        // where it stopped; a second run continues from there.
        let work = backgroundWork.begin("Podcast import") { run.stopped = true }
        defer { backgroundWork.end(work) }
        // Which show lies on Audiobookshelf must be known before any is
        // subscribed here; an unread server is read first, and still
        // unread the import sets out instead of reading "nothing there".
        // Read, but with a show missing that nothing names, it goes on, and
        // what it follows is noted for the next read (`settleUnchecked`):
        // one broken show would otherwise hold every import.
        if !serverNamedEveryShow() { await readServerShows() }
        guard serverShowsRead() else {
            Logger.rss.notice("FOREIGN import set out: Audiobookshelf unread")
            result.serverUnread = true
            return result
        }
        guard stillHolds(turn, "import") else {
            result.accountChanged = true
            return result
        }
        progress(ImportProgress(done: 0, total: feeds.count))
        // Whose shows these are: following the feeds can take minutes.
        let round = AccountRound(.audiobookshelf, stock: self)
        let onServer = serverOnlyShows()
        let setOut = serverUnreadFeedKeys()
        let outcomes = await followAll(feeds, onServer: onServer, setOut: setOut, turn: turn,
                                       shouldStop: { run.stopped || turn != self.stockTurn }) { [self] index, outcome in
            run.done += 1
            progress(ImportProgress(done: run.done, total: feeds.count))
            guard case .followed(_, let wasNew, _, _) = outcome, turn == stockTurn else { return }
            let key = PodcastIdentity.feedKey(feeds[index])
            if wasNew, serverHolding(feedKey: key) == .unread { noteUnchecked(key, true) }
            let own = (statesByFeed[key] ?? []).filter { !run.decided.contains($0) }
            guard !own.isEmpty else { return }
            let plan = applyForeignStates(own.map { library.states[$0] }, titleStates: library.states,
                                          steps: [.guid, .enclosure, .link], onlyFeedKey: key,
                                          tally: &run.tally)
            // Every state of this show the plan placed, or reduced
            // onto a placed one. Only what found nothing waits for the end.
            for index in own where !plan.unmatched.contains(library.states[index]) {
                run.decided.insert(index)
            }
        }
        // Another account's stock stands here now: no mark, and none of the
        // states that are left.
        result.accountChanged = !stillHolds(turn, "import")
        // The summary in source order, each feed by its own answer.
        for (index, feed) in feeds.enumerated() {
            switch outcomes[index] {
            case nil, .notAsked?:
                // Never asked: the system ended the time first, a sign-in
                // the answer depends on cannot be read now, or the show on
                // Audiobookshelf did not read. Not a feed that
                // failed, and not marked; the next run asks it.
                result.notAsked += 1
                if setOut.contains(PodcastIdentity.feedKey(feed)) { result.serverUnread = true }
            case .freeTwin(let title, _)?:
                result.freeTwinsSkipped += 1
                result.freeTwinTitles.append(title)
            case .keptApart?:
                // `followAll` fetches no held key, so no import answers
                // this; were it to, the show is held and stays as it was.
                result.alreadySubscribed += 1
            case .onServer(let title)?:
                result.onServer += 1
                result.onServerTitles.append(title)
            case .followed(let title, let wasNew, let episodes, _)?:
                // A show already followed is refreshed, not imported: the
                // summary must not count it as new. The empty ones are
                // counted here and reported in this summary.
                if episodes == 0 { result.emptyFeeds += 1 }
                if wasNew {
                    result.subscribed += 1
                    result.subscribedTitles.append(title)
                } else {
                    result.alreadySubscribed += 1
                }
            case .notFollowed(let reason, let status)?:
                result.failed += 1
                // Named by the source's title and kept for a retry in "Not
                // followed yet": a feed that did not answer here is not
                // lost, and a later tap asks it again with the full ladder.
                let name = library.feedTitles[feed] ?? URL(string: feed)?.host ?? feed
                result.unreached.append(.init(title: name, reason: reason, status: status))
                let address = normalizedFeedURL(feed)?.absoluteString ?? feed
                if !result.accountChanged { markNotFollowed(feedURL: address, reason: reason, status: status) }
                Logger.rss.notice("FOREIGN feed not reached reason=\(reason.rawValue, privacy: .public) status=\(status.map(String.init) ?? "-", privacy: .public) feed=\(PodcastIdentity.feedKey(feed), privacy: .private(mask: .hash))")
            }
        }
        result.paidSkipped = library.unimportablePaidCount
        if result.accountChanged {
            result.progressApplied = run.tally.applied
            result.finishedApplied = run.tally.finished
            result.keptLocal = run.tally.keptLocal
            return result
        }
        if run.stopped {
            // The plan over everything waits for the run that finishes: it
            // needs every show, and the time is over. What each followed
            // show brought is applied already.
            result.stoppedAt = run.done
            result.progressApplied = run.tally.applied
            result.finishedApplied = run.tally.finished
            result.keptLocal = run.tally.keptLocal
            Logger.rss.notice("FOREIGN import stopped by the system at=\(run.done) of=\(feeds.count) notAsked=\(result.notAsked) applied=\(run.tally.applied)")
        } else {
            guard !library.states.isEmpty else { return result }
            progress(ImportProgress(done: feeds.count, total: feeds.count, matching: true))
            let serverPlan = await applyToServer(library, onServer: onServer, round: round, run: run, into: &result)
            guard stillHolds(turn, "import") else {
                result.accountChanged = true
                return result
            }
            applyTheRest(library, run: run, serverPlan: serverPlan, into: &result)
        }
        // Listen log: the import wrote positions past the played threshold.
        // Re-scan the (now-subscribed) shows with full metadata. A
        // targeted rescan, not the one-time backfill flag.
        PodcastListenLog.shared.rescan(shows: shows)
        // The imported states are local truth now; iCloud learns of them
        // here, not at the next launch. Measured on two devices: without
        // this the second device saw nothing until the first was restarted.
        PodcastCloudSync.shared.reconcile()
        return result
    }

    /// The states of the shows subscribed on Audiobookshelf go to its
    /// progress. Matched on the feed's guid and enclosure alone, where a
    /// handle names exactly one episode of the show (the ladder's rule on
    /// every rung); judged by the one conflict rule against the progress
    /// read now; written where the import wins. Every one of these states
    /// is decided here; the returned plan names what found no episode.
    /// `round` began when `onServer` was read: once an account of it was
    /// left, the rest is not written and counts as not sent.
    private func applyToServer(_ library: ForeignLibrary, onServer: [String: PodcastShow],
                               round: AccountRound, run: ForeignRun, into result: inout ImportResult) async -> ForeignStateMatcher.Plan {
        let indices = library.states.indices.filter { index in
            guard !run.decided.contains(index), let feed = library.states[index].feedURL else { return false }
            return onServer[PodcastIdentity.feedKey(feed)] != nil
        }
        guard !indices.isEmpty else {
            Logger.rss.notice("FOREIGN server: no state of a show on Audiobookshelf, shows=\(onServer.count)")
            return .init()
        }
        for index in indices { run.decided.insert(index) }
        // An empty handle is no handle: it would meet every episode
        // without one.
        let states = indices.map { index -> ForeignListeningState in
            var state = library.states[index]
            if state.episodeGUID?.isEmpty == true { state.episodeGUID = nil }
            if state.enclosureURL?.isEmpty == true { state.enclosureURL = nil }
            return state
        }
        let server = serverSide()
        let targets = ForeignServerProgress.targets(shows: Array(onServer.values), handles: server.episodeHandles,
                                                    feedKeyOf: PodcastIdentity.feedKey)
        let plan = ForeignStateMatcher.plan(states: states, targets: targets, steps: [.guid, .enclosure],
                                            feedKeyOf: PodcastIdentity.feedKey)
        guard !plan.matches.isEmpty else { return plan }
        var notSent: [String: Int] = [:]
        var order: [String] = []
        func missed(_ state: ForeignListeningState) {
            let name = state.showTitle ?? state.feedURL.map(PodcastIdentity.feedHost) ?? "?"
            if notSent[name] == nil { order.append(name) }
            notSent[name, default: 0] += 1
        }
        defer { result.notSent = order.map { NotSentGroup(show: $0, count: notSent[$0] ?? 0) } }
        guard let progress = await server.freshEpisodeProgress() else {
            plan.matches.forEach { missed($0.state) }
            Logger.rss.notice("FOREIGN server progress not read, not sent=\(plan.matches.count)")
            return plan
        }
        var durations: [String: Double] = [:]
        for show in onServer.values { for episode in show.episodes { durations[episode.guid] = episode.duration } }
        for match in plan.matches {
            guard round.holds else {
                missed(match.state)
                continue
            }
            let held = durations[match.targetID] ?? 0
            let duration = held > 0 ? held : (match.state.duration ?? 0)
            let local = progress[match.targetID].map { ForeignServerProgress.entry($0, duration: duration) }
            switch ForeignStateMerge.verdict(local: local, foreign: match.state, duration: duration) {
            case .keep:
                result.keptOnServer += 1
            case .adopt(let entry, _):
                let write = ForeignServerProgress.write(entry, duration: duration)
                do {
                    try await server.writeEpisodeProgress(match.targetID, time: write.time, duration: duration,
                                                          finished: write.finished)
                    result.sentToServer += 1
                    if write.finished { result.sentFinished += 1 }
                } catch {
                    missed(match.state)
                    Logger.rss.error("FOREIGN server write failed: \(FailureReason.of(error), privacy: .public)")
                }
            }
        }
        if !round.holds { Logger.rss.notice("FOREIGN server states held back, the account changed") }
        if result.sentToServer > 0 { _ = await server.freshEpisodeProgress() }
        let (sent, finished, kept) = (result.sentToServer, result.sentFinished, result.keptOnServer)
        Logger.rss.notice("FOREIGN server sent=\(sent) finished=\(finished) kept=\(kept) notSent=\(notSent.values.reduce(0, +)) unmatched=\(plan.unmatched.count)")
        return plan
    }

    /// The plan over everything the per-show steps left, and the summary.
    /// `serverPlan` adds what the server's shows left unplaced.
    private func applyTheRest(_ library: ForeignLibrary, run: ForeignRun, serverPlan: ForeignStateMatcher.Plan,
                              into result: inout ImportResult) {
        let rest = library.states.indices.filter { !run.decided.contains($0) }.map { library.states[$0] }
        var finalPlan = applyForeignStates(rest, titleStates: library.states, tally: &run.tally)
        finalPlan.unmatched += serverPlan.unmatched
        finalPlan.whyUnmatched += serverPlan.whyUnmatched
        let outcome = summarizeForeignStates(final: finalPlan, tally: run.tally)
        result.progressApplied = outcome.applied
        result.finishedApplied = outcome.finished
        result.keptLocal = outcome.keptLocal
        result.nothingToAdopt = outcome.nothingToAdopt
        result.keptKnown = outcome.keptLocal - outcome.nothingToAdopt
        result.unmatched = outcome.unmatched
        result.unmatchedGroups = outcome.unmatchedGroups
        result.lookupGroups = outcome.lookupGroups
        result.lookupAsked = library.lookupAsked
        result.lookupAnswered = library.lookupAnswered
        if library.lookupAsked > 0 {
            let matched = outcome.lookupGroups.reduce(0) { $0 + $1.count }
            Logger.rss.notice("FOREIGN lookup total asked=\(library.lookupAsked) answered=\(library.lookupAnswered) matched=\(matched)")
        }
    }

    /// What an import applied so far, over every call of the adopter.
    struct ForeignTally {
        var applied = 0
        var finished = 0
        var keptLocal = 0
        var steps: [ForeignStateMatcher.Step: Int] = [:]
        var reasons: [ForeignStateMerge.Reason: Int] = [:]
        var keeps: [ForeignStateMerge.Keep: Int] = [:]
        /// The placed states whose handle came from asking the source.
        var lookedUp: [ForeignListeningState] = []
    }

    /// Maps foreign states onto our episodes through the ladder and writes
    /// what the conflict rule admits into `localPosition`, the store the
    /// player uses. The plan carries one state per episode; duplicates in
    /// the source were reduced before the rule, so the file order cannot
    /// change where an episode ends.
    ///
    /// An import calls it in two ways: once per show the moment it
    /// is followed, narrowed to that show and to the rungs on its own
    /// handles, so an abort keeps what was done; and once at the end over
    /// what is left, with every rung. `titleStates` is always the whole
    /// source, so a title the source carries twice never looks unique in a
    /// remainder. The counts run on in `tally`; the caller summarizes.
    private func applyForeignStates(_ states: [ForeignListeningState],
                                    titleStates: [ForeignListeningState],
                                    steps allowed: Set<ForeignStateMatcher.Step> = Set(ForeignStateMatcher.Step.allCases),
                                    onlyFeedKey: String? = nil,
                                    tally: inout ForeignTally) -> ForeignStateMatcher.Plan {
        var targets: [ForeignMatchTarget] = []
        for show in shows {
            let feedKey = PodcastIdentity.feedKey(show.feedURL)
            if let onlyFeedKey, feedKey != onlyFeedKey { continue }
            let twin = defaults.string(forKey: AppStorageKeys.podcastFreeTwin(show.id))
            for episode in show.episodes {
                targets.append(ForeignMatchTarget(
                    id: episode.guid,
                    rawGUID: ForeignStateMatcher.rawGUID(storedGUID: episode.guid),
                    enclosureURL: episode.audioURL,
                    link: episode.link,
                    title: episode.title,
                    feedKey: feedKey,
                    twinFeedKey: twin.map { PodcastIdentity.feedKey($0) },
                    showTitle: show.title))
            }
        }
        let plan = ForeignStateMatcher.plan(states: states, targets: targets,
                                            twinBridge: twinEnclosureBridge,
                                            steps: allowed, titleStates: titleStates,
                                            feedKeyOf: PodcastIdentity.feedKey)
        var updated = shows
        let appliedBefore = tally.applied
        var importedMarks: [String] = []
        var archivedMarks: [String] = []
        // The episodes the import made played that were not: they leave Up
        // Next as with a mark set here (`HeardElsewhere`), in one write.
        var heard: [String] = []
        // Every local entry is read before the first write. Each position
        // is its own defaults key, and a read right after a write on a
        // domain of tens of thousands of keys cost about 11 ms in the
        // simulator, so
        // alternating the two held the main actor for minutes on a large
        // import. The plan carries one match per episode, so no write
        // below changes an entry read here.
        var locals: [String: [Double]] = [:]
        for match in plan.matches {
            if let entry = ListeningStore.backup(match.targetID, in: defaults) { locals[match.targetID] = entry }
        }
        for match in plan.matches {
            guard let idx = episodeIndex[match.targetID] else { continue }
            tally.steps[match.step, default: 0] += 1
            // A feed without a duration takes the source's, otherwise a
            // finished mark could never be read back as finished.
            if updated[idx.show].episodes[idx.episode].duration <= 0,
               let known = UsableDuration.of(match.state.duration) {
                updated[idx.show].episodes[idx.episode].duration = known
            }
            let duration = updated[idx.show].episodes[idx.episode].duration
            let local = locals[match.targetID]
            let adoption: (entry: [Double], reason: ForeignStateMerge.Reason)
            switch ForeignStateMerge.verdict(local: local, foreign: match.state, duration: duration) {
            case .keep(let why):
                tally.keptLocal += 1
                tally.keeps[why, default: 0] += 1
                continue
            case .adopt(let entry, let reason):
                adoption = (entry, reason)
            }
            ListeningStore.store(match.targetID, entry: adoption.entry, epoch: nil, in: defaults)
            let tail = PlayedTail.seconds(forItemId: match.targetID, defaults: defaults)
            if HeardElsewhere.became(wasPlayed: HeardElsewhere.isPlayed(local, duration: duration, tail: tail),
                                     isPlayed: HeardElsewhere.isPlayed(adoption.entry, duration: duration, tail: tail)) {
                heard.append(match.targetID)
            }
            // The marks: imported keeps it out of the listening time until
            // it is heard here; archived travels back out with an export.
            // Written together after the loop, one write per list.
            importedMarks.append(match.targetID)
            if match.state.archived { archivedMarks.append(match.targetID) }
            tally.applied += 1
            if match.state.finished { tally.finished += 1 }
            tally.reasons[adoption.reason, default: 0] += 1
            #if DEBUG
            // One line per adoption, so a run that adopts where it should
            // not shows the two entries it decided between.
            Logger.rss.debug("FOREIGN adopt \(LogId.of(match.targetID), privacy: .public) reason=\(adoption.reason.rawValue, privacy: .public) local=\(String(describing: local), privacy: .public) foreign=\(match.state.position)/\(match.state.finished)/\(String(describing: match.state.stampedAt), privacy: .public)")
            #endif
        }
        ForeignMarks.markImported(importedMarks, in: defaults)
        ForeignMarks.markArchived(archivedMarks, in: defaults)
        if !heard.isEmpty { upNext?.markedPlayed(heard) }
        tally.lookedUp += plan.matches.filter(\.state.handleFromLookup).map(\.state)
        if tally.applied > appliedBefore {
            shows = updated
            save()
            reloadProgress()
        }
        return plan
    }

    /// The summary of a whole import: what the final plan left unplaced,
    /// grouped by show, what asking the source gained, and the one log line
    /// over every call of the adopter.
    private func summarizeForeignStates(final plan: ForeignStateMatcher.Plan, tally: ForeignTally)
        -> (applied: Int, finished: Int, keptLocal: Int, nothingToAdopt: Int,
            unmatched: [String], unmatchedGroups: [UnmatchedGroup], lookupGroups: [LookupGroup]) {
        let steps = tally.steps
        let reasons = tally.reasons
        let keeps = tally.keeps
        // What the asking gained: the placed states whose handle came from
        // asking the source for the episode, by show, in match order.
        var lookupCounts: [String: Int] = [:]
        var lookupOrder: [String] = []
        for state in tally.lookedUp {
            let name = state.showTitle ?? state.feedURL.map(PodcastIdentity.feedHost) ?? "?"
            if lookupCounts[name] == nil { lookupOrder.append(name) }
            lookupCounts[name, default: 0] += 1
        }
        let lookupGroups = lookupOrder.map { LookupGroup(show: $0, count: lookupCounts[$0] ?? 0) }
        let unmatched = plan.unmatched.map { $0.episodeTitle ?? $0.enclosureURL ?? $0.episodeLink ?? "?" }
        // The unmatched, grouped by the show the source named, with the
        // ladder's reasons and what the feed carries here. One log line
        // per show, so a preview screenshot and the log tell the same.
        var groups: [String: UnmatchedGroup] = [:]
        var groupOrder: [String] = []
        for (state, why) in zip(plan.unmatched, plan.whyUnmatched) {
            let name = state.showTitle ?? state.feedURL.map(PodcastIdentity.feedHost) ?? "?"
            if groups[name] == nil {
                var group = UnmatchedGroup(show: name)
                if let feedURL = state.feedURL,
                   let show = shows.first(where: { PodcastIdentity.feedKey($0.feedURL) == PodcastIdentity.feedKey(feedURL) }) {
                    group.feedEpisodes = show.episodes.count
                    group.oldestInFeed = show.episodes.map(\.pubDate).filter { $0 > 0 }.min()
                }
                groups[name] = group
                groupOrder.append(name)
            }
            groups[name]?.count += 1
            groups[name]?.reasons[why, default: 0] += 1
            if let title = state.episodeTitle, (groups[name]?.titles.count ?? 0) < 40 {
                groups[name]?.titles.append(title)
            }
        }
        let unmatchedGroups = groupOrder.compactMap { groups[$0] }
        for group in unmatchedGroups {
            let reasonLine = ForeignStateMatcher.UnmatchedReason.allCases
                .map { "\($0.rawValue)=\(group.reasons[$0] ?? 0)" }.joined(separator: " ")
            let oldest = group.oldestInFeed.map { Date(timeIntervalSince1970: $0 / 1000).formatted(.iso8601.year().month().day()) } ?? "none"
            Logger.rss.notice("FOREIGN unmatched show=\(PodcastIdentity.stableHash(group.show), privacy: .public) states=\(group.count) feedEpisodes=\(group.feedEpisodes) oldestInFeed=\(oldest, privacy: .public) \(reasonLine, privacy: .public) title=\(group.show, privacy: .private)")
        }
        let rungs = ForeignStateMatcher.Step.allCases.map { "\($0.rawValue)=\(steps[$0] ?? 0)" }.joined(separator: " ")
        let why = ForeignStateMerge.Reason.allCases.map { "\($0.rawValue)=\(reasons[$0] ?? 0)" }.joined(separator: " ")
        // The kept states by reason: "knew better" is only three of the
        // four, and on a fresh device those three must read zero.
        let keptWhy = ForeignStateMerge.Keep.allCases.map { "\($0.rawValue)=\(keeps[$0] ?? 0)" }.joined(separator: " ")
        Logger.rss.notice("FOREIGN import: applied=\(tally.applied) finished=\(tally.finished) \(rungs, privacy: .public) \(why, privacy: .public) localKept=\(tally.keptLocal) \(keptWhy, privacy: .public) unmatched=\(unmatched.count)")
        return (tally.applied, tally.finished, tally.keptLocal, keeps[.nothingToAdopt] ?? 0,
                unmatched, unmatchedGroups, lookupGroups)
    }

    /// Make enclosure URLs comparable: drop query & scheme, lowercase, trim /.
    nonisolated static func normalizeEnclosure(_ raw: String) -> String {
        ForeignStateMatcher.normalizeEnclosure(raw)
    }

    /// Adopt the real asset duration measured by the player. Feeds often omit
    /// or round `itunes:duration`, and without a duration the played/remaining
    /// state cannot be derived. Persisted so lists and play-state math work
    /// from then on.
    /// The latest known length of an episode. After playback the one MEASURED
    /// from the asset, otherwise the one the feed claims. The two diverge when
    /// ad slots are announced but left empty, so whoever writes "played" takes
    /// the same number as whoever reads it later.
    func episodeDuration(guid: String) -> Double? {
        guard let idx = episodeIndex[guid] else { return nil }
        let value = shows[idx.show].episodes[idx.episode].duration
        return value > 0 ? value : nil
    }

    func updateEpisodeDuration(guid: String, duration: Double) {
        guard duration > 0, duration.isFinite, let idx = episodeIndex[guid] else { return }
        guard abs(shows[idx.show].episodes[idx.episode].duration - duration) > 1
                || shows[idx.show].episodes[idx.episode].measuredDuration == nil else { return }
        // Into BOTH fields: `duration` stays the best known length for every
        // reader, `measuredDuration` is the store fact the merge carries
        // across the next refresh.
        shows[idx.show].episodes[idx.episode].duration = duration
        shows[idx.show].episodes[idx.episode].measuredDuration = duration
        save()
    }

    /// The stock after a refresh of all feeds: each show that still stands
    /// takes what its feed answered (`PodcastIdentity.merge`), by id, onto
    /// the show as it stands now. A show subscribed while the feeds were
    /// asked stays, one dropped stays gone, and a change made to a show
    /// meanwhile is kept. Pairs for the shows that got an answer.
    nonisolated static func mergedRefresh(current: [PodcastShow], fetched: [String: PodcastShow])
        -> (shows: [PodcastShow], pairs: [(stored: PodcastShow, merged: PodcastShow)]) {
        var shows = current
        var pairs: [(stored: PodcastShow, merged: PodcastShow)] = []
        for index in shows.indices {
            guard let fresh = fetched[shows[index].id] else { continue }
            let stored = shows[index]
            shows[index] = PodcastIdentity.merge(stored, fresh)
            pairs.append((stored, shows[index]))
        }
        return (shows, pairs)
    }

    /// Reload all feeds (pull-to-refresh). Failed ones keep their cached state.
    func refreshAll() async {
        // NEVER mutate before the disk load. The BGAppRefresh
        // cold start hit exactly this window and wiped the store.
        await ensureLoaded()
        // RSS source off (podcast tab ∧ RSS toggle) → no feed
        // fetches from any caller (background refresh, tab load, pull-to-refresh).
        // THE one gate for the bulk RSS refresh; deliberate user actions
        // (subscribe/preview) stay ungated.
        guard AppStorageKeys.rssActive else { return }
        // The feeds asked are this account's: the next one's are not judged
        // by their answers.
        guard settlesHold() else { return }
        let turn = stockTurn
        // What each feed answered, by show id; merged into the stock as it
        // stands after the last answer, not into this copy.
        var fetched: [String: PodcastShow] = [:]
        // What each feed said, for the line written after the union.
        var said: [(show: PodcastShow, feed: String, status: Int)] = []
        for show in shows {
            var feedCount: Int?
            var status: Int?
            let url = PodcastFeedAddress.requestURL(show.feedURL)
            let outcome: FeedFetchOutcome? = if let url { await fetchForRefresh(url) } else { nil }
            guard stillHolds(turn, "refresh") else { return }
            if let outcome { noteRefusal(show, outcome) }
            if case .status(let code)? = outcome { status = code }
            if case .show(let fresh)? = outcome {
                feedCount = fresh.episodes.count
                // Never shrink on a single weak fetch: a parse that returns a
                // valid title but far fewer episodes (server hiccup, empty but
                // valid <channel>) would otherwise wipe the cached episode list.
                // Union keeps everything; more episodes still add normally.
                #if DEBUG
                if fresh.episodes.count * 2 < show.episodes.count {
                    Logger.rss.debug("RSS refresh shrank \(OutwardShowTitle.withoutAddress(show.title), privacy: .public): cached=\(show.episodes.count) fresh=\(fresh.episodes.count) → union keeps the cache")
                }
                #endif
                fetched[show.id] = fresh
            }
            // Counted per show, so two devices holding a different number of
            // episodes of one show can be read side by side: what the stock
            // held, what the feed carried, what the union made. No count
            // takes an episode out of a show. Numbers and the show's hash,
            // never an address.
            let unasked = if case .accessUnknown? = outcome { true } else { false }
            said.append((show, feedCount.map(String.init) ?? (unasked ? "unasked" : "failed"), status ?? 0))
        }
        let refreshed = Self.mergedRefresh(current: shows, fetched: fetched)
        // One line per show, with what the one union made of it.
        let union = Dictionary(refreshed.shows.map { ($0.id, $0.episodes.count) }, uniquingKeysWith: { first, _ in first })
        for (show, feed, status) in said {
            let merged = union[show.id] ?? show.episodes.count
            Logger.rss.notice("PODCAST refresh show=\(show.id, privacy: .private(mask: .hash)) stock=\(show.episodes.count) feed=\(feed, privacy: .public) status=\(status) merged=\(merged)")
        }
        shows = refreshed.shows
        let pairs = refreshed.pairs
        save()
        UpNextArrivals.take(pairs, queue: upNext, store: defaults)
        healStoredProgress()
        // A paid show whose refusal is now lasting looks for its free twin,
        // once; the notice asks the person only when one is known.
        for show in shows where isAccessRefused(show) {
            await lookForFreeTwin(show)
            guard stillHolds(turn, "refresh") else { return }
        }
        // The co-listened feeds ride in the same refresh, after the
        // subscriptions, under the same gate; never persisted like one.
        // Only for the app's store: they are the app's, and a store built
        // for a test must not reach the network.
        if isTheApp { await CoListenedShows.refresh() }
    }

    /// The refresh's fetch. A test replaces the network with
    /// `_testFeedFetcher`, the same seam `subscribe` uses, so a refresh can be
    /// driven and its publishes counted without a server.
    private func fetchForRefresh(_ url: URL) async -> FeedFetchOutcome {
        #if DEBUG
        if let fetcher = _testFeedFetcher { return await fetcher(url) }
        #endif
        return await Self.fetchOutcome(feedURL: url)
    }

    /// One refresh answer into the feed's refusal record. The status
    /// is read through the one table of meanings; the show learns of a
    /// lasting refusal only through `refusedFeedKeys`.
    private func noteRefusal(_ show: PodcastShow, _ outcome: FeedFetchOutcome) {
        let answer: FeedRefusal.Answer
        switch outcome {
        case .show: answer = .success
        case .status(let code): answer = FeedRefusal.answer(status: code)
        case .failed, .accessUnknown, .awaitsConsent, .leadsToHTTP: answer = .other
        }
        let key = PodcastIdentity.feedKey(show.feedURL)
        // The wait for the consent is its own state of the show, not a refusal.
        let waiting = consentAwaitingFeedKeys.contains(key)
        if case .awaitsConsent = outcome { if !waiting { consentAwaitingFeedKeys.insert(key) } } else if waiting {
            consentAwaitingFeedKeys.remove(key)
        }
        let leadsToHTTP = if case .leadsToHTTP = outcome { true } else { false }
        if leadsToHTTP != httpFeedKeys.contains(key) {
            if leadsToHTTP { httpFeedKeys.insert(key) } else { httpFeedKeys.remove(key) }
        }
        let wasRecorded = FeedRefusal.all(defaults: defaults)[key] != nil
        let record = FeedRefusal.note(feedKey: key, answer, now: clock(), defaults: defaults)
        // The feed answers again: the search and the No belonged to that
        // refusal, a later one starts clean.
        if wasRecorded, record == nil { forgetFreeTwinSearch(show.id) }
        if case .refused = answer {
            Logger.rss.notice("PODCAST refused show=\(show.id, privacy: .private(mask: .hash)) status=\(record?.status ?? 0) inRow=\(record?.count ?? 0) lasting=\(FeedRefusal.isLasting(record))")
        }
        let lasting = FeedRefusal.lasting(defaults: defaults)
        if lasting != refusedFeedKeys { refusedFeedKeys = lasting }
    }

    private func forgetFreeTwinSearch(_ showId: String) {
        var searched = defaults.dictionary(forKey: AppStorageKeys.podcastFreeTwinSearched) as? [String: [String]] ?? [:]
        var declined = AppStorageKeys.stringArray(AppStorageKeys.podcastFreeTwinDeclined, defaults: defaults) ?? []
        guard searched[showId] != nil || declined.contains(showId) else { return }
        searched[showId] = nil
        declined.removeAll { $0 == showId }
        CorruptStore.setAsideUnlessTable(of: [String].self, defaultsKey: AppStorageKeys.podcastFreeTwinSearched,
                                         defaults: defaults, label: "PODCAST free twin searched")
        defaults.set(searched, forKey: AppStorageKeys.podcastFreeTwinSearched)
        defaults.set(declined, forKey: AppStorageKeys.podcastFreeTwinDeclined)
        freeTwinRevision += 1
    }

    /// One fresh fetch of ONE show, after the person gave it a new sign-in:
    /// a success clears the refusal at once instead of at the next refresh.
    func recheckAccess(showId: String) async {
        await ensureLoaded()
        guard let show = shows.first(where: { $0.id == showId }),
              let url = PodcastFeedAddress.requestURL(show.feedURL) else { return }
        let turn = stockTurn
        let outcome = await fetchForRefresh(url)
        guard stillHolds(turn, "recheck") else { return }
        noteRefusal(show, outcome)
        if case .show(let fresh) = outcome, let index = shows.firstIndex(where: { $0.id == showId }) {
            let stored = shows[index]
            shows[index] = PodcastIdentity.merge(stored, fresh)
            save()
            UpNextArrivals.take([(stored: stored, merged: shows[index])], queue: upNext, store: defaults)
        }
    }

    /// Give the EXISTING stock the reference point it was written without.
    ///
    /// The repair rode inside the gpodder pull. And that pull is incremental:
    /// it only sees episodes with a fresh server action. A stock that was
    /// imported once and never touched again carries a timestamp far older
    /// than any `since`, so the repair never reached a single one of those
    /// entries. Measured on a real device: about eighty finished episodes, not
    /// one of them with a reference point. They read correctly today only
    /// because no duration has grown yet. The day one does, they all fall
    /// back to "started" at once, and then nobody can heal them any more.
    ///
    /// So the pass runs over the LOCAL stock, where the feed durations already
    /// are, and it runs after every refresh: it is a few reads per episode, it
    /// is a no-op on entries that already carry their duration, and a marker
    /// would miss the episodes whose duration only appears in the feed later.
    private func healStoredProgress() {
        let writes = PodcastProgressHealing.writes(
            for: allEpisodes().map {
                PodcastProgressHealing.Episode(guid: $0.episode.guid, duration: $0.episode.duration)
            },
            stored: { ListeningStore.backup($0, in: self.defaults) })
        for (guid, entry) in writes {
            ListeningStore.store(guid, entry: entry, epoch: nil, in: defaults)
        }
        if !writes.isEmpty {
            Logger.rss.notice("PODCAST healed \(writes.count) stored entries with the duration they were written against")
        }
    }

    // MARK: - Queries for the provider

    /// All episodes of all shows, newest first (cached. Otherwise re-sorted
    /// several times per render).
    func allEpisodes() -> [(show: PodcastShow, episode: PodcastEpisode)] {
        if let cached = cachedAllEpisodes { return cached }
        let all = shows.flatMap { show in show.episodes.map { (show: show, episode: $0) } }
            .sorted { $0.episode.pubDate > $1.episode.pubDate }
        cachedAllEpisodes = all
        return all
    }

    /// The same episode in another feed followed here (`PodcastIdentity.twinEpisodeId`).
    /// `showTitle` is the name this device knows for the show of `id`, which
    /// may be followed on another device alone.
    func twinEpisode(of id: String, showTitle: String?) -> String? {
        guard let feed = PodcastIdentity.feedKey(ofEpisode: id) else { return nil }
        let feeds = PodcastPremiumMatch.feedsOfOneShow(
            with: feed, title: showTitle, shows: shows.map { ($0.id, $0.title, $0.feedURL) },
            freeAddress: { defaults.string(forKey: AppStorageKeys.podcastFreeTwin($0)) })
        return PodcastIdentity.twinEpisodeId(for: id, among: allEpisodes().map(\.episode.guid), ofOneShow: feeds)
    }

    /// O(1) lookup via the guid index.
    func episode(guid: String) -> (show: PodcastShow, episode: PodcastEpisode)? {
        guard let (s, e) = episodeIndex[guid],
              s < shows.count, e < shows[s].episodes.count else { return nil }
        return (shows[s], shows[s].episodes[e])
    }

    // MARK: - Persistence

    /// Persist the current store (serialized, off-main. See `persist`). The
    /// old implementation encoded and wrote the whole JSON synchronously on the
    /// main actor: a visible hitch on subscribe/refresh/import.
    /// `emptying` is `.refused` for every path but the person's own
    /// unsubscribe and a show handed over to Audiobookshelf.
    private func save(emptying: RowEmptying = .refused, also: [SQLiteConnection.Statement] = []) {
        // The central funnel. Persisting before the bootstrap
        // finished would write the still-empty RAM state over the good file
        // (the cold-start BGAppRefresh race). The mutation stays in RAM; the
        // callers below additionally await ensureLoaded() so this stays a
        // last-resort trap, not the working path.
        guard isLoaded else {
            Logger.rss.error("SUBSTORE save SKIPPED before bootstrap (cold-start race trapped)")
            return
        }
        persist(emptying: emptying, also: also) { [weak self] in self?.shows }
    }

    private func normalizedFeedURL(_ raw: String) -> URL? {
        PodcastFeedAddress.requestURL(raw)
    }

    // MARK: - Loading + Parsing

    // `@concurrent`: force this off the caller's executor. Under the project's
    // default MainActor isolation + NonisolatedNonsendingByDefault a plain
    // `nonisolated async` would run the network wait AND the XML parse on the
    // MainActor of its callers. The parse is CPU
    // work that must not block the UI.
    /// Fetch + parse a feed WITHOUT persisting anything. The temporary
    /// show preview uses this; `subscribe` persists the result.
    @concurrent nonisolated static func fetchAndParse(feedURL rawURL: URL) async -> PodcastShow? {
        guard case .show(let show) = await fetchOutcome(feedURL: rawURL) else { return nil }
        return show
    }

    /// The request of a feed. Private/premium feeds send the Basic auth
    /// header if stored; a stored sign-in that cannot be read now is not
    /// asked without it (nil): the feed would refuse, and the refusal would
    /// count against an access that is there (`PodcastFeedAuth.requestAccess`).
    /// `sendsAccess` false: a read for an address someone else handed over
    /// (a shared link); it carries nothing of this device.
    nonisolated static func feedRequest(_ feedURL: URL, sendsAccess: Bool, loginMayGo: Bool = true) -> URLRequest? {
        var request = URLRequest(url: feedURL)
        let access = sendsAccess ? PodcastFeedAuth.access(feedKey: PodcastIdentity.feedKey(feedURL.absoluteString)) : .absent
        switch PodcastFeedAuth.requestAccess(access, sendsAccess: sendsAccess) {
        case .wait:
            return nil
        case .header(let value):
            // A login goes to a public http address only with the consent of its origin.
            if loginMayGo { request.setValue(value, forHTTPHeaderField: "Authorization") }
        case .none:
            break
        }
        // The host's cookies are this device's too.
        if !sendsAccess { request.httpShouldHandleCookies = false }
        return request
    }

    /// The same fetch, with the reason for a miss: the adoption path
    /// tells a sign-in demand from an outage. A channel block it finds is
    /// noted in the app's domain: this runs off the main actor without a
    /// store (`UserDefaults` cannot be sent here), and a store built for a
    /// test fetches through `_testFeedFetcher`, never through this.
    /// `sendsAccess` false: a read for an address someone else handed over
    /// (a shared link); it carries nothing of this device.
    @concurrent nonisolated static func fetchOutcome(feedURL rawURL: URL,
                                                     patience: FeedFetchPatience = .patient,
                                                     sendsAccess: Bool = true,
                                                     asking: FeedAsk = RequestRetryPolicy.askFeed) async -> FeedFetchOutcome {
        // THE funnel for every feed request. The rule sits here so a call
        // site that builds its own URL cannot get cleartext past it.
        let feedURL = PodcastFeedAddress.upgraded(rawURL)
        // A feed whose login would go to a public http address without the
        // consent of its origin is not asked: it waits for the question.
        let access = sendsAccess ? PodcastFeedAuth.access(feedKey: PodcastIdentity.feedKey(feedURL.absoluteString)) : .absent
        let loginMayGo = PodcastFeedAuth.loginMayGo(access, to: feedURL)
        if !loginMayGo { return .awaitsConsent }
        guard var request = feedRequest(feedURL, sendsAccess: sendsAccess, loginMayGo: loginMayGo) else { return .accessUnknown }
        // The block mark is a choice and travels: asked under one account,
        // it is not said for the next.
        let epoch = ListeningStore.ownerEpoch(in: AppStorageKeys.store)
        // A bulk run waits a short silence, once. The value on the request
        // beats the session's 20 s.
        if let silence = patience.silenceLimit { request.timeoutInterval = silence }
        // Feed pulls ride the same retry policy as the ABS/Subsonic
        // clients (transient backoff, 401 probe for private feeds); a non-2xx
        // that survives the policy stays a miss like before, with its status.
        let data: Data
        let http: HTTPURLResponse?
        let redirects = RedirectGuard.feed(feedURL, hasAccess: access != .absent || PodcastFeedAddress.carriesAccess(feedURL.absoluteString),
                                           carriesServerHeaders: sendsAccess)
        do {
            (data, http) = try await asking(request, redirects, patience.asksOnce, sendsAccess)
        } catch {
            Logger.rss.notice("FEED not read: \(FailureReason.of(error), privacy: .public)")
            return .failed(.from(failure: error, asked: feedURL))
        }
        if redirects.refused {
            Logger.rss.notice("FEED not followed, its server sends it on without encryption: \(PodcastIdentity.feedKey(feedURL.absoluteString), privacy: .private(mask: .hash))")
            return .leadsToHTTP
        }
        if let status = http?.statusCode, !(200...299).contains(status) { return .status(status) }
        // The channel-level block tag travels with the feed, recorded while
        // we hold the bytes (no second request), by the one rule: only a
        // fetch with access speaks, a whole read without the tag clears the
        // mark, an unreadable body says nothing (`FeedBlockMark`).
        let head = String(decoding: data.prefix(FeedArtworkLookup.headByteCount), as: UTF8.self)
        let parser = RSSFeedParser(feedURL: feedURL.absoluteString)
        let show = parser.parse(data)
        await MainActor.run {
            guard epoch == ListeningStore.ownerEpoch(in: AppStorageKeys.store) else { return }
            noteFeedBlocked(feedURL.absoluteString, FeedBlockMark.after(blocked: PodcastFeedBlock.isBlocked(feedHead: head),
                                                                        withAccess: sendsAccess, read: show != nil))
        }
        guard let show else { return .failed(.unreadable) }
        return .show(show)
    }
}

/// One question for a feed: the request, its redirects, whether it is asked
/// once, and whether it carries the headers of the server.
typealias FeedAsk = @Sendable (URLRequest, RedirectGuard, _ once: Bool, _ carriesServerHeaders: Bool) async throws -> (Data, HTTPURLResponse?)

/// What a feed fetch came back with. The reason of a miss matters to the
/// adoption path only; every other caller reads it as "no show".
nonisolated enum FeedFetchOutcome {
    case show(PodcastShow)
    /// A non-2xx answer that survived the retry policy.
    case status(Int)
    /// Transport failure (timeout, unreachable) or an unparseable body.
    case failed(FeedAdoptionPending.Reason)
    /// Not asked: the feed's stored sign-in cannot be read now
    /// (`PodcastFeedAuth.Access.unknown`). Says nothing about the feed.
    case accessUnknown
    /// Not asked: the feed's login would go to a public http address
    /// without the consent of its origin (`CleartextConsent.feedLoginMayGo`).
    case awaitsConsent
    /// Not followed: the server sends a feed with access on from https to
    /// http, where everyone on the way could read the access.
    case leadsToHTTP
}

/// How long a feed fetch may wait. A person asking for ONE feed waits the
/// whole ladder. A run over many feeds asks once, briefly, and names the
/// feeds that stay silent: dead feeds held a hundred-show import for
/// minutes, about a minute each, one after the other.
nonisolated enum FeedFetchPatience: Equatable, Sendable {
    case patient
    case bulk

    /// Silence between two packets that ends a bulk fetch. Chosen, not
    /// measured. It measures silence, not the whole transfer, so a large
    /// live feed that keeps sending still arrives.
    static let bulkSilence: TimeInterval = 8
    /// How many feeds a bulk run fetches at the same time.
    static let bulkWidth = 4

    var silenceLimit: TimeInterval? { self == .bulk ? Self.bulkSilence : nil }
    var asksOnce: Bool { self == .bulk }
}

/// Minimal RSS/Atom parser based on `XMLParser`. Covers the iTunes podcast
/// fields; unknown tags are ignored, broken items skipped. Internal (not
/// private). Covered by unit tests. `nonisolated`: pure CPU parsing, driven
/// off the main actor from `fetchAndParse` (@concurrent) and from tests.
nonisolated final class RSSFeedParser: NSObject, XMLParserDelegate {
    private let feedURL: String
    /// Stable, deterministic feed key (NOT `String.hashValue`, which is
    /// re-seeded per app start). Basis for show id and guids.
    private let feedKey: String
    init(feedURL: String) {
        self.feedURL = feedURL
        self.feedKey = PodcastIdentity.feedKey(feedURL)
    }

    private var showTitle = ""
    private var showAuthor: String?
    private var showImage: String?
    private var showDescription: String?
    // Show metadata (Podcasting 2.0 / iTunes)
    private var showCategories: [String] = []
    private var showLink: String?
    private var showLanguage: String?
    private var showExplicit: Bool?
    private var showFunding: [PodcastFunding] = []
    private var showOwner: String?
    private var showType: String?
    /// The podroll of the channel (`podcast:podroll` with its remote items).
    private var showPodroll: [PodcastRemoteItem] = []
    private var inPodroll = false
    private var pendingFundingURL: String?

    private var episodes: [PodcastEpisode] = []
    /// Guids already emitted. Duplicate-guid items are dropped in-parse.
    private var seenGuids: Set<String> = []
    private var inItem = false
    /// Whether the parser is inside the RSS channel image right now (`<image><url>…</url></image>`).
    private var inChannelImage = false
    private var text = ""
    /// The elements whose text may be written with elements inside (Atom's
    /// `type="xhtml"`, HTML nobody escaped): all of it is their text.
    private static let mixedElements: Set<String> = ["title", "description", "itunes:summary", "content:encoded"]
    /// Whether one of them is being read, whether elements stood inside it,
    /// and how many of those are open right now.
    private var readsMixed = false, sawInner = false, openInner = 0
    /// The FIRST element of the document. A server can answer
    /// HTTP 200 with well-formed XML that is not a feed at all. Measured:
    /// podcastle.org/feed/podcast/ returned `<error><title>Database Error`,
    /// out of which this parser happily built a subscribable "show". Well-
    /// formedness is not feed-ness, so the root decides.
    private var rootElement: String?

    // The current item
    private var iTitle = "", iGuid = "", iAudio = "", iDuration = "", iDesc = "", iImage = "", iPubDate = "", iChapters = ""
    /// `dc:date`/`updated` of the current item. Only used when the item has no `pubDate`.
    private var iDateFallback = ""
    private var iSeason: Int?, iEpisodeNum: Int?, iEpisodeType = "", iExplicit: Bool?, iLink = "", iTranscript = ""
    /// Whether `iTranscript` names a form the app reads.
    private var iTranscriptReads = false
    private var iPersons: [PodcastPerson] = []
    private var pendingPersonAttrs: [String: String]?

    /// Roots a feed may legitimately have: RSS 2.0, Atom, RDF-flavoured RSS 1.0.
    private static let feedRoots: Set<String> = ["rss", "feed", "rdf:RDF", "RDF"]

    func parse(_ data: Data) -> PodcastShow? {
        let signpost = PerfSignpost.feedParse()
        defer { signpost.end() }
        let parser = XMLParser(data: data)
        parser.delegate = self
        guard parser.parse() else { return nil }
        // Not a feed root ⇒ not a feed. No show is constructed from an
        // error page, however well-formed it is.
        guard let root = rootElement, Self.feedRoots.contains(root) else { return nil }
        // A "show" without a single episode AND without
        // artwork is not a show. Other 200-with-garbage shapes exist that a
        // root check alone would pass.
        guard !episodes.isEmpty || showImage != nil else { return nil }
        guard !showTitle.isEmpty || !episodes.isEmpty else { return nil }
        return PodcastShow(
            id: "feed:\(feedKey)",
            title: showTitle.isEmpty ? feedURL : showTitle,
            author: showAuthor,
            artworkURL: showImage,
            description: showDescription,
            feedURL: feedURL,
            episodes: episodes,
            categories: showCategories.isEmpty ? nil : showCategories,
            link: showLink,
            language: showLanguage,
            explicit: showExplicit,
            funding: showFunding.isEmpty ? nil : showFunding,
            owner: showOwner,
            showType: showType,
            podroll: showPodroll.isEmpty ? nil : showPodroll
        )
    }

    func parser(_ parser: XMLParser, didStartElement el: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attrs: [String: String]) {
        if rootElement == nil { rootElement = qName ?? el }
        if readsMixed {
            openInner += 1
            sawInner = true
            return
        }
        text = ""
        (readsMixed, sawInner) = (Self.mixedElements.contains(el), false)
        if el == "item" || el == "entry" {
            inItem = true
            iTitle = ""; iGuid = ""; iAudio = ""; iDuration = ""; iDesc = ""; iImage = ""; iPubDate = ""; iChapters = ""; iDateFallback = ""
            iSeason = nil; iEpisodeNum = nil; iEpisodeType = ""; iExplicit = nil; iLink = ""; iTranscript = ""; iTranscriptReads = false
            iPersons = []
        }
        // Podcasting 2.0 chapters: JSON URL in the item (use JSON type only).
        if el == "podcast:chapters", let url = attrs["url"],
           (attrs["type"]?.contains("json") ?? true) {
            iChapters = Self.resolved(url, against: feedURL)
        }
        // Transcript: the first one in a form the app reads, else the first.
        if el == "podcast:transcript", inItem, let url = attrs["url"] {
            let readable = PodcastTranscript.namesReadableForm(type: attrs["type"], url: url)
            if iTranscript.isEmpty || (readable && !iTranscriptReads) {
                iTranscript = Self.resolved(url, against: feedURL)
                iTranscriptReads = readable
            }
        }
        // Person (name follows as text content). Remember the attributes now.
        if el == "podcast:person" { pendingPersonAttrs = attrs }
        // Funding (label follows as text). Remember the URL.
        if el == "podcast:funding" { pendingFundingURL = attrs["url"] }
        // Podroll: the shows the channel names as related.
        if el == "podcast:podroll", !inItem { inPodroll = true }
        if el == "podcast:remoteItem", inPodroll, !inItem {
            showPodroll.append(PodcastRemoteItem(feedGuid: attrs["feedGuid"], feedUrl: attrs["feedUrl"], title: attrs["title"]))
        }
        // Categories (also nested: parent + child both fire).
        if el == "itunes:category", !inItem, let cat = attrs["text"], !showCategories.contains(cat) {
            showCategories.append(cat)
        }
        // Enclosure (RSS). Acceptance incl. video/octet-stream, see
        // `acceptsEnclosure`. Without it Podsync feeds parse empty.
        if el == "enclosure", let url = attrs["url"],
           Self.acceptsEnclosure(type: attrs["type"], url: url) {
            iAudio = Self.resolved(url, against: feedURL)
        }
        // Atom writes its enclosure as a link.
        if el == "link", inItem, attrs["rel"]?.lowercased() == "enclosure", iAudio.isEmpty, let href = attrs["href"],
           Self.acceptsEnclosure(type: attrs["type"], url: href) {
            iAudio = Self.resolved(href, against: feedURL)
        }
        // itunes:image / channel image via href attribute, resolved against
        // the feed base. Relative artwork URLs occur in the wild.
        if el == "itunes:image", let href = attrs["href"] {
            let resolved = Self.resolved(href, against: feedURL)
            if inItem { iImage = resolved } else if showImage == nil { showImage = resolved }
        }
        // A feed can name its image TWICE and this reader found neither. It
        // did not read the RSS form `<image><url>…</url></image>` at all, and
        // the itunes form WITHOUT `href` (the URL as element text) fell
        // through because the attribute is empty. `FeedArtworkLookup` already
        // understood the RSS form: two readers, one spelling, one of them
        // knows more.
        //
        // INVARIANT: a spelling the app understands in ONE place, it
        // understands everywhere.
        if el == "image", !inItem { inChannelImage = true }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let s = String(data: CDATABlock, encoding: .utf8) { text += s }
    }

    func parser(_ parser: XMLParser, didEndElement el: String, namespaceURI: String?, qualifiedName qName: String?) {
        if openInner > 0 {
            openInner -= 1
            // The words of two blocks stay apart.
            if ["p", "div", "br", "li"].contains(el.split(separator: ":").last?.lowercased()) { text += "\n" }
            return
        }
        readsMixed = false
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // A title is one line, however its elements were laid out.
        if el == "title", sawInner { value = value.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        // The two spellings this reader did not know.
        if el == "image", !inItem { inChannelImage = false }
        if el == "url", inChannelImage, !inItem, showImage == nil, !value.isEmpty {
            showImage = Self.resolved(value, against: feedURL)
        }
        if el == "itunes:image", !value.isEmpty {
            let resolved = Self.resolved(value, against: feedURL)
            if inItem { if iImage.isEmpty { iImage = resolved } }
            else if showImage == nil { showImage = resolved }
        }
        // Closing a person (name = text content). Possible in item and channel.
        if el == "podcast:person", let a = pendingPersonAttrs, !value.isEmpty {
            let person = PodcastPerson(name: value, role: a["role"], img: a["img"], href: a["href"])
            if inItem { iPersons.append(person) }
            pendingPersonAttrs = nil
        }
        if el == "podcast:podroll" { inPodroll = false }
        if el == "podcast:funding", !inItem, let url = pendingFundingURL {
            showFunding.append(PodcastFunding(url: url, label: value.isEmpty ? nil : value))
            pendingFundingURL = nil
        }
        if inItem {
            switch el {
            case "title": iTitle = value
            case "guid", "id": if iGuid.isEmpty { iGuid = value }
            case "itunes:duration": iDuration = value
            case "description", "itunes:summary", "content:encoded": if iDesc.isEmpty { iDesc = value }
            // `dc:date` (Dublin Core) and Atom's `updated` carry the date in
            // feeds that never write `pubDate`. Without them every episode of
            // such a feed got date 0. `pubDate`/`published` still WIN: the
            // first non-empty one stays, so a feed carrying both keeps its
            // publication date instead of its last edit.
            case "pubDate", "published": iPubDate = value
            // `dc:date` (Dublin Core) and Atom's `updated` carry the date in
            // feeds that never write `pubDate`. Kept APART instead of into the
            // same slot: the order of elements inside an item is not
            // guaranteed, so „first one wins" would let the edit date beat the
            // publication date in a feed that carries both. The choice is made
            // where the episode is built, not where the text arrives.
            case "dc:date", "updated": iDateFallback = value
            case "itunes:season": iSeason = Int(value)
            case "itunes:episode": iEpisodeNum = Int(value)
            case "itunes:episodeType": iEpisodeType = value.lowercased()
            case "itunes:explicit": iExplicit = Self.parseExplicit(value)
            case "link": if iLink.isEmpty { iLink = value }
            case "item", "entry":
                inItem = false
                // Duplicate guids collapse HERE (first item wins. Feeds
                // list newest first); duplicates used to survive the first
                // subscribe and collide as SwiftUI ids.
                // Items WITHOUT an audio
                // enclosure are KEPT. Dimmed, no play affordance, tap opens
                // the show notes (Apple-Podcasts behaviour). Text-only feeds
                // no longer look empty/broken. Identity falls back to the
                // link, then the title (an item with none of guid/audio/link/
                // title has no stable identity and is skipped).
                let fallbackId = iGuid.isEmpty ? (iAudio.isEmpty ? (iLink.isEmpty ? iTitle : iLink) : iAudio) : iGuid
                let guid = "rss:\(feedKey):\(fallbackId)"
                if !fallbackId.isEmpty, seenGuids.insert(guid).inserted {
                    episodes.append(PodcastEpisode(
                        guid: guid,
                        title: iTitle.isEmpty ? String(localized: "Untitled Episode") : iTitle,
                        audioURL: iAudio,
                        pubDate: Self.parseDate(iPubDate.isEmpty ? iDateFallback : iPubDate),
                        duration: Self.parseDuration(iDuration),
                        description: iDesc.isEmpty ? nil : iDesc,
                        imageURL: iImage.isEmpty ? nil : iImage,
                        chaptersURL: iChapters.isEmpty ? nil : iChapters,
                        season: iSeason,
                        episodeNumber: iEpisodeNum,
                        episodeType: iEpisodeType.isEmpty ? nil : iEpisodeType,
                        explicit: iExplicit,
                        link: iLink.isEmpty ? nil : iLink,
                        transcriptURL: iTranscript.isEmpty ? nil : iTranscript,
                        persons: iPersons.isEmpty ? nil : iPersons
                    ))
                }
            default: break
            }
        } else {
            switch el {
            case "title": if showTitle.isEmpty { showTitle = value }
            case "itunes:author": showAuthor = value
            case "description", "itunes:summary": if showDescription == nil { showDescription = value }
            case "link": if showLink == nil, !value.isEmpty { showLink = value }
            case "language": if showLanguage == nil { showLanguage = value }
            case "itunes:explicit": if showExplicit == nil { showExplicit = Self.parseExplicit(value) }
            case "itunes:type": showType = value.lowercased()
            case "itunes:name": if showOwner == nil, !value.isEmpty { showOwner = value }
            default: break
            }
        }
        text = ""
    }

    // MARK: - Pure helpers (unit-tested)

    /// Which enclosures carry playable media. `audio/*` and `video/*`
    /// play directly (AVPlayer takes the audio track of a video enclosure.
    /// Podsync's YouTube→RSS feeds ship `video/mp4`); the very common
    /// `application/octet-stream` lie is accepted when the file extension
    /// looks like media. Missing type keeps counting as audio (prior
    /// behaviour). Everything else (text/html, image/…) is rejected.
    static let mediaExtensions: Set<String> = [
        "mp3", "m4a", "m4b", "aac", "ogg", "oga", "opus", "wav", "flac",
        "mp4", "m4v", "mov", "webm",
    ]
    nonisolated static func acceptsEnclosure(type: String?, url: String) -> Bool {
        guard let type, !type.isEmpty else { return true }
        let lower = type.lowercased()
        if lower.hasPrefix("audio") || lower.hasPrefix("video") { return true }
        if lower == "application/octet-stream" {
            let ext = (URL(string: url)?.pathExtension ?? (url as NSString).pathExtension).lowercased()
            return mediaExtensions.contains(ext)
        }
        return false
    }

    /// Resolve a possibly-relative media/artwork URL against the feed
    /// URL. Absolute URLs pass through untouched; unresolvable input is
    /// returned as-is (never worse than before).
    nonisolated static func resolved(_ raw: String, against base: String) -> String {
        guard URL(string: raw)?.scheme == nil else { return raw }
        guard let baseURL = URL(string: base),
              let resolved = URL(string: raw, relativeTo: baseURL) else { return raw }
        return resolved.absoluteString
    }

    // RFC 822 date → ms epoch (0 when nothing reads it). Feeds also ship
    // the weekday-less form and zone NAMES (EST/GMT). One formatter chain,
    // built once (DateFormatter creation is expensive); the ISO 8601
    // fallback builds its formatter per call.
    //
    // The seconds are OPTIONAL in RFC 822, and feeds ship both. A date the
    // chain cannot read falls back to 0, and a zero date is not a cosmetic
    // loss: the podcast tab admits a show only when its newest episode has a
    // date, so a feed whose dates are unreadable becomes a subscription that
    // stands in the settings list and is invisible in the tab, WITH its
    // episode count. That is why this chain is wider than it looks.
    private static let dateFormatters: [DateFormatter] = [
        "EEE, dd MMM yyyy HH:mm:ss Z",
        "dd MMM yyyy HH:mm:ss Z",
        "EEE, dd MMM yyyy HH:mm:ss zzz",
        "dd MMM yyyy HH:mm:ss zzz",
        "EEE, dd MMM yyyy HH:mm Z",
        "dd MMM yyyy HH:mm Z",
        "EEE, dd MMM yyyy HH:mm zzz",
        "dd MMM yyyy HH:mm zzz",
    ].map { format in
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        return f
    }

    private static func parseDate(_ s: String) -> Double {
        for f in dateFormatters {
            if let d = f.date(from: s) { return d.timeIntervalSince1970 * 1000 }
        }
        // To whole seconds: the formatter reads no fraction, and feeds write
        // it with three digits or more.
        let whole = s.replacingOccurrences(of: "\\.[0-9]+", with: "", options: .regularExpression)
        if let d = ISO8601DateFormatter().date(from: whole) { return d.timeIntervalSince1970 * 1000 }
        return 0
    }

    /// `itunes:explicit`: true/yes/explicit → true, false/no/clean → false, else nil.
    private static func parseExplicit(_ s: String) -> Bool? {
        switch s.lowercased() {
        case "true", "yes", "explicit": return true
        case "false", "no", "clean": return false
        default: return nil
        }
    }

    // "HH:MM:SS", "MM:SS" or plain seconds → seconds. A feed may write
    // "inf", "nan" or a number beyond any length; such a value is unknown.
    private static func parseDuration(_ s: String) -> Double {
        if s.contains(":") {
            let parts = s.split(separator: ":").compactMap { Double($0) }
            return PodcastDuration.known(parts.reduce(0) { $0 * 60 + $1 })
        }
        return PodcastDuration.known(Double(s) ?? 0)
    }
}
