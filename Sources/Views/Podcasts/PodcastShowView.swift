// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI
import Combine
import OSLog

/// Where the fetch of a browsed feed stands until its show is there.
nonisolated enum BrowsedFeedLoad: Equatable {
    case loading, failed

    /// After a fetch that brought no show; one that was cancelled because
    /// the page was left is no failure.
    static func withoutShow(cancelled: Bool) -> BrowsedFeedLoad {
        cancelled ? .loading : .failed
    }
}

/// THE show page. One surface for both states, because the difference between
/// a subscribed and a merely browsed show is the STATE, not the surface.
///
/// A browsed show got its own smaller page once, and the two drifted: the
/// small one cut the episode list at 25 and did not know every spelling of the
/// show image, while this one could do both. What one surface learns, the
/// other one did not.
///
/// The subscribed state is unchanged by construction: it takes the same show
/// value, reads the same store, keeps the same controls. The browsed state
/// sits beside it and takes its episodes from the freshly parsed feed. What
/// the two really differ in lives in `PodcastShowCapabilities`, resolved ONCE
/// here and handed down, so a control cannot forget to ask.
struct PodcastShowView: View {
    /// The show as it was passed in. Present for a subscribed show and for the
    /// server's own shows; nil while a browsed feed is still loading.
    private let seedShow: PodcastShow?
    /// The address the page stands for. It survives subscribing, so the page
    /// switches state under the same navigation entry.
    private let feedURL: String

    @ObservedObject var playerCoordinator: PlayerCoordinator
    @ObservedObject private var subs = PodcastSubscriptions.shared
    @ObservedObject private var absPodcast = ABSPodcastProvider.shared
    /// Cell-cost sweep: the episode ROWS carry no observers anymore. The PAGE
    /// observes coarsely instead (ONE subscription set per page, not five per
    /// row): the recompute scope covers progress/download changes (played
    /// flips, finished downloads). The offline dim needs no subscription here
    /// any more, because the rows read the online answer as a value and the
    /// value invalidates exactly them.
    @ObservedObject private var recomputeScope = PodcastsRecomputeScope.shared
    @Environment(\.dismiss) private var dismiss

    @State private var descriptionExpanded = false
    @State private var episodesExpanded = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var showDeleteConfirm = false
    @State private var showUnsubscribeConfirm = false
    /// "Mark All as Unplayed" takes every position of the show, on every
    /// device: it asks first.
    @State private var showUnplayedConfirm = false
    // "Load older episodes" (ABS shows only): feed episodes not yet on the server.
    @State private var available: [FeedEpisode] = []
    @State private var availableLoaded = false
    /// The last load of them failed: said with a retry, never as "none".
    @State private var availableFailed = false
    @State private var loadingAvailable = false
    @State private var downloading: Set<String> = []
    @State private var downloadError: String?
    /// The sentence of a delete the server did not take; the page stays.
    @State private var deleteError: String?
    @State private var loadingHistory = false
    @State private var historyResult: String?
    @State private var showSettings = false
    @State private var addingToFolder = false
    /// The link on maer.fm for this show; nil when it is not shared.
    @State private var shareOffer: SharedLinkOffer?
    /// The freshly parsed feed of a show nobody subscribed to. It lives for
    /// the visit; leaving the page discards it.
    @State private var fetchedShow: PodcastShow?
    @State private var feedLoad = BrowsedFeedLoad.loading
    /// Sort and filter. Loaded through the ONE rule that decides whether they
    /// were ever written down, so a browsed show starts from the default.
    @State private var preferences = PodcastShowPreferences.default
    /// The new-link prompt and the sign-in sheet of a refused feed.
    @State private var newLinkText = ""
    @State private var askingNewLink = false
    @State private var newLinkFailed = false
    /// The sentence for a new link that counts as a followed show.
    @State private var newLinkKeptApart: String?
    /// The sentence of a new link that merged into a show already followed;
    /// the page closes once it is read.
    @State private var newLinkMerged: String?
    @State private var freeTwinFailed = false
    /// Counts the page's reads; see `readPreferences`.
    @State private var readCount = 0
    @State private var signInShow: PodcastShow?
    /// The feed whose login waits for the question, while it is shown.
    @State private var consentAddress: String?
    /// The sign-in's moment when the sheet opened; see `asksAgainAfterSignIn`.
    @State private var signInMomentBefore: Double?

    init(show: PodcastShow, playerCoordinator: PlayerCoordinator) {
        self.seedShow = show
        self.feedURL = show.feedURL
        _playerCoordinator = ObservedObject(wrappedValue: playerCoordinator)
    }

    /// A show reached without a subscription. The feed is parsed on appear;
    /// until then the catalog entry that the tile was built from carries the
    /// header, so the page is never blank.
    init(feedURL: String, playerCoordinator: PlayerCoordinator) {
        self.seedShow = nil
        self.feedURL = feedURL
        _playerCoordinator = ObservedObject(wrappedValue: playerCoordinator)
    }

    // MARK: - State of this page

    private var normalizedFeed: String { PodcastIdentity.normalizeFeedURL(feedURL) }

    /// The show as the SUBSCRIPTION stores know it. Looked up per render, so
    /// subscribing on this page switches the state without a new push.
    private var storedShow: PodcastShow? {
        PodcastShowSources.stored(seed: seedShow, normalizedFeed: normalizedFeed,
                                  subscribed: subs.shows, absShows: absPodcast.shows)
    }

    private var mode: PodcastShowMode { storedShow != nil ? .subscribed : .browsed }
    private var caps: PodcastShowCapabilities { .of(mode) }

    /// The show the page draws. The stored one wins, because it is the one
    /// truth for what we own; otherwise the parsed feed, otherwise the seed.
    private var liveShow: PodcastShow? { storedShow ?? fetchedShow ?? seedShow }

    /// Catalog entry the tile was built from, for the header while the feed
    /// loads. Best effort: the pool may have rotated since.
    private var catalogSeed: PodcastSearchResult? {
        PodcastRecommendationsStore.shared.results.first {
            PodcastIdentity.normalizeFeedURL($0.feedURL) == normalizedFeed
        }
    }

    private var isServerShow: Bool { liveShow.map { ItemNamespace.isABSPodcast($0.id) } == true }
    /// The show a routine's rule may name and a folder may hold: a followed
    /// feed. A server's show is not among the shows a routine finds
    /// (`RoutinePlayback.show`); the context menu of a show asks the same rule.
    private var routineShow: PodcastShow? { PodcastFolder.fileable(storedShow) }
    private var title: String { liveShow?.title ?? catalogSeed?.title ?? "" }

    // MARK: - Episodes

    /// Episodes of this show as LibraryItems, sorted by the toggle. Lazy in the
    /// body (only when the page is actually shown). The mapping is the pure
    /// one every podcast surface uses; the show carries its episodes, so no
    /// source has to be asked.
    private var sortedItems: [LibraryItem] {
        guard let show = liveShow else { return [] }
        return Self.ordered(show, newestFirst: preferences.newestFirst)
    }

    /// A show's episodes in the page's order; the car asks the same.
    static func ordered(_ show: PodcastShow, newestFirst: Bool) -> [LibraryItem] {
        PodcastEpisodeOrder.ordered(show, newestFirst: newestFirst)
    }

    /// The episodes a collapsed list shows: more on a wide page.
    private var episodeLimit: Int {
        sizeClass == .regular ? EpisodeCollapse.regularLimit : EpisodeCollapse.compactLimit
    }

    /// What the list shows. The filter's edge is "counts as played"
    /// (`ProgressMark`, the one decision), never "has progress": a half-heard
    /// episode stays. The RUNNING episode stays too, even once it counts as
    /// played. A list that pulls the playing row away from under the finger
    /// answers a question nobody asked.
    private var visibleItems: [LibraryItem] {
        guard preferences.unplayedOnly else { return sortedItems }
        return sortedItems.filter { item in
            if item.id == playerCoordinator.activeItem?.id { return true }
            return !Self.isPlayed(item)
        }
    }

    private static func isPlayed(_ item: LibraryItem) -> Bool {
        PodcastProgressStore.shared.state(for: item) == .played
    }

    /// Bulk mark every episode of this show as played/unplayed.
    private func markAllEpisodes(played: Bool) {
        podcastSetAllPlayed(sortedItems, played)
    }

    var body: some View {
        // `List` (instead of ScrollView) → swipe actions on the episode rows.
        // In a wide window the header stands beside the list, divided at
        // the fold (`DetailListColumns`).
        DetailListColumns {
            header
                // The header row holds a cover, links and the subscription
                // button. Without a borderless style a List row hands a tap
                // anywhere in the row to EVERY control in it: a tap on the
                // cover opened the website and unsubscribed at once.
                .buttonStyle(.borderless)
                // Force-touch the show header to bulk-update the played state.
                .contextMenu {
                    if caps.marksAllEpisodes {
                        Button {
                            markAllEpisodes(played: true)
                        } label: {
                            Label("Mark All as Played", systemImage: "checkmark.circle")
                        }
                        Button {
                            showUnplayedConfirm = true
                        } label: {
                            Label("Mark All as Unplayed", systemImage: "circle")
                        }
                    }
                }
                .confirmationDialog("Mark all episodes as unplayed?", isPresented: $showUnplayedConfirm,
                                    titleVisibility: .visible) {
                    Button("Mark All as Unplayed", role: .destructive) { markAllEpisodes(played: false) }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Their listening positions go, on this device and on your other devices.")
                }
        } rows: {
            // The server keeps refusing this feed. Below the header,
            // above the episodes, which stay.
            if mode == .subscribed, let show = storedShow, subs.isAccessRefused(show) {
                let _ = readCount
                ShowAccessRefusedBanner(
                    refusals: subs.refusalCount(show),
                    isPremium: subs.isPremium(feedURL: show.feedURL),
                    // The keychain's three answers: a kept sign-in that does
                    // not read yet waits for the unlock (`waitsForUnlock(`).
                    remedy: ShowAccessRemedy.of(
                        tokenAddress: PodcastFeedAddress.isTokenFeedURL(show.feedURL),
                        credentials: .of(PodcastFeedAuth.access(feedKey: PodcastIdentity.feedKey(show.feedURL)))),
                    onNewLink: { newLinkText = ""; askingNewLink = true },
                    onSignIn: {
                        signInMomentBefore = PodcastFeedAuth.moment(feedKey: PodcastIdentity.feedKey(show.feedURL))
                        signInShow = show
                    },
                    freeTwin: subs.freeTwinOffer(show),
                    onSwitch: {
                        Task {
                            // The page stands for the paid address; the show
                            // lives on under the free one in the list.
                            if await subs.switchToFreeTwin(showId: show.id) { dismiss() } else { freeTwinFailed = true }
                        }
                    },
                    onDecline: { subs.declineFreeTwin(show) })
                    .buttonStyle(.borderless)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            // The login would go without encryption: the feed waits for
            // the one question, which the notice offers.
            if mode == .subscribed, let show = storedShow, subs.awaitsConsent(show) {
                ShowAwaitsConsentNotice(onAllow: { consentAddress = show.feedURL })
                    .buttonStyle(.borderless)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            if mode == .subscribed, let show = storedShow, subs.leadsToHTTP(show) {
                ShowLeadsToHTTPNotice()
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            // An empty cut says WHY it is empty. The filter is on
            // and everything is heard; one tap shows all again.
            if preferences.unplayedOnly && visibleItems.isEmpty && !sortedItems.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("All \(sortedItems.count) episodes are played.")
                        .font(.subheadline)
                    Button("Show all episodes") { setUnplayedOnly(false) }
                        .font(.subheadline)
                }
                .listRowSeparator(.hidden)
            }
            ForEach(EpisodeCollapse.shown(visibleItems, expanded: episodesExpanded, limit: episodeLimit,
                                          playingId: playerCoordinator.activeItem?.id)) { item in
                // The row eyebrow repeating the show title is
                // noise. The show page hands its title in, the pure rule
                // decides (parity: other surfaces list MANY shows and keep it).
                PodcastEpisodeRow(item: item, playerCoordinator: playerCoordinator,
                                  showTitle: title, showsDownload: caps.downloads,
                                  facts: .of(item.id, in: subs))
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.visible)
            }
            // A long feed starts collapsed, so the similar shows below
            // the episodes are reached without scrolling past all of them.
            ShowMoreRow(expanded: $episodesExpanded,
                        hasMore: EpisodeCollapse.collapses(count: visibleItems.count, limit: episodeLimit),
                        accessibilityId: "show-episodes-more",
                        moreLabel: String(localized: "Show All (\(visibleItems.count))"))
                .listRowSeparator(.hidden)
            loadingOrFailureRow
                .listRowSeparator(.hidden)
            if caps.fetchesMoreEpisodes {
                Group { if isServerShow { availableSection } else { historySection } }
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
            }
            // Similar shows under the episodes (`SimilarShows`).
            if let shown = liveShow, !isServerShow {
                SimilarShowsSection(show: shown,
                                    subscribed: Set(subs.shows.map(\.feedURL)))
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
            }
        }
        .untitledDetailPage()
        .coverGround(.cover((liveShow?.artworkURL ?? catalogSeed?.artworkURL).flatMap { URL(string: $0) }))
        // The show's settings stand in the page's one menu; a pushed page
        // carries its own actions and no app settings cog.
        .pageActions("show-actions", shown: caps.showsSettingsSheet || shareOffer != nil) {
            if caps.showsSettingsSheet { PodcastShowSettingsButton { showSettings = true } }
            if let shareOffer { SharedLinkButton(offer: shareOffer, title: liveShow?.title) }
            if let show = routineShow {
                Menu {
                    ForEach(RoutineRule.offered(feedKey: PodcastIdentity.feedKey(show.feedURL)), id: \.self) { rule in
                        AddToPlaylistButton(itemId: rule.id, knownTitles: [rule.id: show.title],
                                            label: RoutineWords.rule(rule.kind))
                    }
                } label: {
                    Label("Add to Routine", systemImage: "text.badge.plus")
                }
                .accessibilityIdentifier("add-to-routine")
                Button { addingToFolder = true } label: {
                    Label("Add to Folder", systemImage: "folder.badge.plus")
                }
                .accessibilityIdentifier("add-to-folder")
            }
        }
        .sheet(isPresented: $addingToFolder) {
            AddShowToFolderSheet(show: routineShow).followsAppearanceChoice()
        }
        .sharedLink(liveShow.flatMap { SharedLink.content(show: $0) },
                    cover: (liveShow?.artworkURL ?? catalogSeed?.artworkURL).flatMap { URL(string: $0) },
                    to: $shareOffer)
        .sheet(isPresented: $showSettings) {
            Group {
                if let show = liveShow {
                    PodcastShowSettingsSheet(show: show,
                                             newestFirst: preferenceBinding(\.newestFirst),
                                             unplayedOnly: preferenceBinding(\.unplayedOnly))
                }
            }
            .followsAppearanceChoice()
        }
        // The same prompt as in the list of feeds not followed yet: one
        // action, one wording.
        .alert("Enter new link", isPresented: $askingNewLink) {
            TextField("Feed link", text: $newLinkText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Follow") {
                guard let show = storedShow else { return }
                let link = SourcePageWrite.typed(newLinkText)
                Task {
                    switch await subs.replaceShowLink(showId: show.id, newURL: link) {
                    case .followed:
                        // The page stands for the old address; the show
                        // lives on under the new one in the list.
                        if subs.shows.first(where: { $0.id == show.id }) == nil { dismiss() }
                    case .keptApart(let title):
                        newLinkKeptApart = PodcastSubscriptions.keptApartSentence(title)
                    case .merged:
                        // The old show left; the page says where its
                        // stands went, and closes once that is read.
                        newLinkMerged = PodcastSubscriptions.mergedSentence
                    case .failed:
                        newLinkFailed = true
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Paste the new link from your subscription. Your episodes and listening positions go with it.")
        }
        .alert("The new link does not work", isPresented: $newLinkFailed) {
            Button("OK", role: .cancel) {}
        }
        .alert(Text(verbatim: SubscribeTap.failureTitle(alreadyHeld: true)),
               isPresented: Binding(get: { newLinkKeptApart != nil }, set: { if !$0 { newLinkKeptApart = nil } })) {
            Button("OK", role: .cancel) { newLinkKeptApart = nil }
        } message: {
            Text(verbatim: newLinkKeptApart ?? "")
        }
        .sentenceAlert($newLinkMerged)
        .onChange(of: newLinkMerged) { said, now in
            // The page stood for the show that left.
            if said != nil, now == nil { dismiss() }
        }
        .alert("The free feed could not be followed", isPresented: $freeTwinFailed) {
            Button("OK", role: .cancel) {}
        }
        .cleartextFeedLoginQuestion(address: $consentAddress) { allowed in
            guard allowed, let show = storedShow else { return }
            Task { await subs.recheckAccess(showId: show.id) }
        }
        .sheet(item: $signInShow, onDismiss: {
            guard let show = storedShow,
                  FeedRefusal.asksAgainAfterSignIn(
                    momentBefore: signInMomentBefore,
                    momentAfter: PodcastFeedAuth.moment(feedKey: PodcastIdentity.feedKey(show.feedURL)))
            else { return }
            Task { await subs.recheckAccess(showId: show.id) }
        }) { show in
            NavigationStack { PremiumFeedEditor(show: show) }
                .softTopScrollEdge()
                // A settings page outside the settings sheet keeps the rows'
                // title edge at an accessibility size, as there.
                .labelStyle(RowLabelStyle())
                .followsAppearanceChoice()
        }
        .alert("Download failed", isPresented: Binding(
            get: { downloadError != nil },
            set: { if !$0 { downloadError = nil } }
        )) {
            Button("OK", role: .cancel) { downloadError = nil }
        } message: {
            if let downloadError { Text(downloadError) }
        }
        .sentenceAlert($deleteError)
        .task { await loadIfBrowsed() }
        .task(id: preferencesSlot) { readPreferences() }
        // Another device changed this show's sort or filter: read it again.
        // Only a read; the page writes on a gesture alone.
        .onReceive(NotificationCenter.default.publisher(for: .userChoicesAdopted)) { note in
            guard PodcastShowPreferences.adoptionTouches(PodcastShowPreferences.adoptedKeys(note.userInfo),
                                                         showId: preferencesId) else { return }
            readPreferences()
        }
    }

    /// The one read of sort and filter, on opening, on a change of id or
    /// state, and when another device changed them. The count makes the
    /// notice read the free twin again too, which lives in the store.
    private func readPreferences() {
        preferences = PodcastShowPreferences.load(showId: preferencesId, mode: mode)
        readCount += 1
    }

    // MARK: - Preferences

    /// The ONE id the sort and the filter of this show are read AND written
    /// under: with the seed's id on one side and the live show's on the other,
    /// a page opened by its feed address would read a key nobody wrote.
    private var preferencesId: String { liveShow?.id ?? feedURL }

    /// When the id or the state changes, the choice is read again: a page
    /// that appears during a cold start reads as browsed until the stores
    /// have loaded, and a choice read once at that moment stayed the default.
    private var preferencesSlot: String { "\(preferencesId)|\(mode)" }

    /// Every change runs through the ONE store rule. In the browsed state it
    /// writes nothing, so looking at a show leaves no key behind under an id
    /// no subscription owns.
    private func preferenceBinding(_ path: WritableKeyPath<PodcastShowPreferences, Bool>) -> Binding<Bool> {
        PodcastShowPreferences.binding(path, of: $preferences, showId: preferencesId, mode: mode)
    }

    private func setUnplayedOnly(_ value: Bool) {
        preferences.unplayedOnly = value
        preferences.store(\.unplayedOnly, showId: preferencesId, mode: mode)
    }

    // MARK: - Loading a browsed feed

    /// The full history, the same answer for both kinds of show. A followed
    /// show merges it into the store. A browsed one holds it on the page for
    /// the visit and remembers the episodes so they play, like its feed.
    private func loadHistory(_ show: PodcastShow) async -> Int? {
        guard mode == .browsed else { return await subs.loadFullHistory(showId: show.id) }
        guard let history = await PodcastSubscriptions.browsedHistory(of: show) else { return nil }
        fetchedShow = history.show
        BrowsedEpisodes.shared.remember(show: history.show)
        return history.added
    }

    /// Parses the feed of a show nobody subscribed to and remembers its
    /// episodes for the visit, so they resolve when one of them is played.
    /// A subscribed show never runs this: its store already answers.
    private func loadIfBrowsed() async {
        guard mode == .browsed, fetchedShow == nil else { return }
        feedLoad = .loading
        guard let url = PodcastFeedAddress.requestURL(feedURL) else { feedLoad = .failed; return }
        guard let parsed = await PodcastSubscriptions.fetchAndParse(feedURL: url) else {
            feedLoad = .withoutShow(cancelled: Task.isCancelled)
            return
        }
        fetchedShow = parsed
        BrowsedEpisodes.shared.remember(show: parsed)
    }

    @ViewBuilder
    private var loadingOrFailureRow: some View {
        if mode == .browsed, fetchedShow == nil {
            if feedLoad == .failed {
                EmptyStateView("The feed could not be loaded.", systemImage: "wifi.exclamationmark") {
                    RetryPill { Task { await loadIfBrowsed() } }
                }
                .padding(.top, 24)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.top, 40)
            }
        }
    }

    /// Rich show metadata: the episode count, language and explicit mark
    /// under the title; the categories with the facts; website and funding
    /// with the controls.
    @ViewBuilder
    private var showCountLine: some View {
        if let s = liveShow {
            HStack(spacing: 12) {
                Text("\(s.episodes.count) episodes").font(.caption).foregroundStyle(.groundGrey)
                if let lang = s.language, !lang.isEmpty {
                    Text(lang.uppercased()).font(.caption).foregroundStyle(.groundGrey)
                }
                if PodcastExplicit.marks(show: s.explicit) {
                    ExplicitMark()
                }
            }
        }
    }

    @ViewBuilder
    private var showCategories: some View {
        if let cats = liveShow?.categories, !cats.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(cats, id: \.self) { c in
                        Text(c)
                            .font(.caption)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(.quaternary, in: Capsule())
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var showLinks: some View {
        // A link the rule refuses (`OpenableLink`) is no button.
        if let s = liveShow,
           s.link.flatMap(OpenableLink.url) != nil || s.funding?.first.flatMap({ OpenableLink.url($0.url) }) != nil {
            DetailLinkRow {
                if let l = s.link, let url = OpenableLink.url(l) {
                    Link(destination: url) { Label("Website", systemImage: "safari") }
                        .accessibilityIdentifier("show-website")
                }
                if let f = s.funding?.first, let url = OpenableLink.url(f.url) {
                    Link(destination: url) {
                        Label(f.label ?? String(localized: "Support"), systemImage: "heart")
                    }
                }
            }
        }
    }

    private var header: some View {
        DetailHeader(title: title) { side in
            podcastArtwork(
                url: (liveShow?.artworkURL ?? catalogSeed?.artworkURL).flatMap { URL(string: $0) },
                size: side ?? 150, corner: DetailCoverCard.cornerRadius)
                .coverCard()
                .accessibilityIdentifier("show-cover")
        } lines: {
            if let author = liveShow?.author ?? catalogSeed?.author, !author.isEmpty {
                Text(author).font(.subheadline).foregroundStyle(.groundGrey)
            }
            // Provenance on the show page (origin-carried).
            if liveShow?.origin != nil { OriginCapsule() }
            showCountLine
        } facts: {
            VStack(alignment: .leading, spacing: 8) {
                if let description = liveShow?.description, !description.isEmpty {
                    Text(htmlPlainText(description))
                        .font(.footnote)
                        .foregroundStyle(.groundGrey)
                        .lineLimit(descriptionExpanded ? nil : 3)
                        .multilineTextAlignment(.leading)
                        .onTapGesture { withAnimation { descriptionExpanded.toggle() } }
                }
                showCategories
            }
        } actions: {
            VStack(spacing: 12) {
                newestEpisodeButton
                showLinks
                subscriptionControl
                    .font(.subheadline)
            }
        }
        .padding(.horizontal)
        .confirmationDialog("Delete on server?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("Delete on server", role: .destructive) {
                Task {
                    // A show gone from the page before the confirm was not
                    // deleted: the page stays.
                    guard let id = liveShow?.id else {
                        Logger.rss.notice("SHOW delete skipped: the show left the page before the confirm")
                        return
                    }
                    if let error = await absPodcast.deleteShowOnServer(showId: id) {
                        deleteError = ErrorSentence.of(error)
                        return
                    }
                    dismiss()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the podcast and its listening history from the server for everyone.")
        }
    }

    /// Plays the newest episode, where it was left when it is begun. It is
    /// gone once that episode is heard.
    @ViewBuilder
    private var newestEpisodeButton: some View {
        if let show = liveShow,
           let newest = PodcastEpisodeOrder.newestToHear(show, isPlayed: Self.isPlayed) {
            DetailMainButton(title: String(localized: "Newest episode"), systemImage: "play.fill") {
                Task { await playerCoordinator.open(item: newest) }
            }
            .accessibilityIdentifier("show-newest-episode")
        }
    }

    /// Managing an existing subscription, or the way into one. The state
    /// decides which of the two exists; there is no disabled third form.
    @ViewBuilder
    private var subscriptionControl: some View {
        if caps.managesSubscription, let show = storedShow {
            manageButton(show)
        } else {
            PodcastSubscribeButton(feedURL: feedURL)
        }
    }

    /// ABS show: archive (server stays) or delete permanently; RSS show:
    /// unsubscribe locally.
    @ViewBuilder
    private func manageButton(_ show: PodcastShow) -> some View {
        if isServerShow {
            Menu {
                Button {
                    podcastUnsubscribe(show)   // archive ABS + remove possible RSS duplicate
                    dismiss()
                } label: {
                    Label("End subscription (archive)", systemImage: "archivebox")
                }
                Button(role: .destructive) {
                    showDeleteConfirm = true
                } label: {
                    Label("Delete on server", systemImage: "trash")
                }
            } label: {
                Label("Manage subscription", systemImage: "ellipsis.circle")
            }
        } else {
            // Destructive, so it asks first, like "Delete on server" does.
            Button(role: .destructive) {
                showUnsubscribeConfirm = true
            } label: {
                Label("Unsubscribe", systemImage: "minus.circle")
            }
            .accessibilityIdentifier("show-unsubscribe")
            .confirmationDialog("Unsubscribe?", isPresented: $showUnsubscribeConfirm, titleVisibility: .visible) {
                Button("Unsubscribe", role: .destructive) {
                    podcastUnsubscribe(show)   // from both sources (RSS + possibly ABS)
                    dismiss()
                }
                .accessibilityIdentifier("show-unsubscribe-confirm")
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The show leaves your subscriptions. Listening states stay on this device.")
            }
        }
    }

    private func loadAvailable(_ show: PodcastShow) {
        availableFailed = false
        loadingAvailable = true
        Task {
            switch await absPodcast.availableEpisodes(for: show) {
            case .value(let list): (available, availableLoaded) = (list, true)
            case .failed: availableFailed = true
            case .cancelled: break
            }
            loadingAvailable = false
        }
    }

    /// Feed episodes not yet on the server. Downloadable server-side (for
    /// "listen from the start"). Loaded only on button press.
    @ViewBuilder
    private var availableSection: some View {
        if let show = liveShow {
            VStack(alignment: .leading, spacing: 8) {
                Divider().padding(.horizontal)
                if !availableLoaded {
                    Button {
                        loadAvailable(show)
                    } label: {
                        Label(loadingAvailable ? String(localized: "Loading…") : String(localized: "Load older episodes"),
                              systemImage: "tray.and.arrow.down")
                    }
                    .disabled(loadingAvailable)
                    .padding(.horizontal)
                    if availableFailed {
                        LoadFailedView(form: .line) { loadAvailable(show) }
                            .padding(.horizontal)
                    }
                } else if available.isEmpty {
                    Text("All feed episodes are on the server.")
                        .font(.footnote).foregroundStyle(.groundGrey).padding(.horizontal)
                } else {
                    RowHeading.plain("Available episodes")
                    LazyVStack(spacing: 0) {
                        ForEach(available) { ep in
                            // Tap = stream immediately from the original host (rss:
                            // item, progress local+iCloud); arrow = save on the server.
                            let item = podcastLibraryItem(show: show, episode: .fromServerFeed(
                                feedURL: show.feedURL, id: ep.id, title: ep.title, enclosureURL: ep.enclosureUrl,
                                publishedAt: ep.publishedAt, duration: ep.duration))
                            HStack(spacing: 12) {
                                Button {
                                    // Register for "download-on-play", then stream.
                                    PodcastServerSave.shared.register(rssItemId: item.id, showId: show.id, feed: ep)
                                    Task { await playerCoordinator.open(item: item) }
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "play.circle").font(.title2).foregroundStyle(.secondary)
                                            .accessibilityHidden(true)
                                        Text(ep.title).font(.subheadline).lineLimit(2).multilineTextAlignment(.leading)
                                        Spacer(minLength: 8)
                                    }
                                    .padding(.vertical, 10)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                if downloading.contains(ep.id) {
                                    ProgressView()
                                } else {
                                    Button {
                                        downloadAvailable(ep, showId: show.id)
                                    } label: {
                                        Image(systemName: "arrow.down.circle").font(.title3).foregroundStyle(.secondary)
                                            // 44pt hit area.
                                            .frame(width: 44, height: 44)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(Text("Download to Server"))
                                }
                            }
                            .padding(.horizontal)
                            Divider().padding(.leading)
                        }
                    }
                }
            }
        }
    }

    /// Tell the server to load the episode; then re-read (the download runs
    /// server-side asynchronously, so wait briefly).
    private func downloadAvailable(_ ep: FeedEpisode, showId: String) {
        downloading.insert(ep.id)
        Task {
            if let error = await absPodcast.downloadEpisode(showId: showId, episode: ep) {
                downloadError = error
                downloading.remove(ep.id)
                return
            }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            await absPodcast.refresh()
            available.removeAll { $0.id == ep.id }
            downloading.remove(ep.id)
        }
    }

    /// RSS shows: load the full episode history via PodcastIndex. Also
    /// fetches old episodes that fell out of the live feed. The button stands
    /// under the same condition the load asks: with the directory off in the
    /// sources a tap answered "no additional episodes" without asking anyone,
    /// and the address of a private feed is never sent to the directory.
    @ViewBuilder
    private var historySection: some View {
        if let show = liveShow, PodcastSubscriptions.mayAskDirectory(for: show.feedURL) {
            VStack(alignment: .leading, spacing: 8) {
                Divider().padding(.horizontal)
                Button {
                    Task {
                        loadingHistory = true
                        switch await loadHistory(show) {
                        case .some(let n) where n > 0:
                            historyResult = String(localized: "\(n) episodes added")
                        case .some:
                            historyResult = String(localized: "No additional episodes found.")
                        case .none:
                            historyResult = String(localized: "The full history could not be loaded.")
                        }
                        loadingHistory = false
                    }
                } label: {
                    Label(loadingHistory ? String(localized: "Loading…") : String(localized: "Load full history"),
                          systemImage: "clock.arrow.circlepath")
                }
                .disabled(loadingHistory)
                .padding(.horizontal)
                if let historyResult {
                    Text(historyResult).font(.footnote).foregroundStyle(.groundGrey).padding(.horizontal)
                }
            }
        }
    }
}
