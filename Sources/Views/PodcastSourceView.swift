// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI
import OSLog
import UniformTypeIdentifiers

/// Subscribe to podcasts (Settings → Areas → Podcasts → Podcast sources): search by name
/// (Apple/PodcastIndex) and subscribe with one tap, or via feed URL; manage
/// subscribed shows. Source-specific management, analogous to `LocalFilesView`.
/// The podcast tab only consumes.
struct PodcastSourceView: View {
    @AppStorage(AppStorageKeys.pinchflatEnabled) private var pinchflatEnabled = true
    @ObservedObject private var subs = PodcastSubscriptions.shared
    @ObservedObject private var absPodcast = ABSPodcastProvider.shared

    @State private var subscribeError: String?
    /// Whether that error says the address counts as a followed show.
    @State private var subscribeErrorAlreadyHeld = false
    /// Use ABS as a podcast source (default OFF. ABS is primarily an audiobook server).
    @AppStorage(AppStorageKeys.absPodcastsEnabled) private var absPodcastsEnabled = false

    private enum Source: Hashable { case apple, podcastIndex }
    @State private var source: Source = .apple

    @State private var searchText = ""
    /// The answer of the last search; nil while nothing was asked. A failed
    /// search is not "no results".
    @State private var searchAnswer: FetchAnswer<[PodcastSearchResult]>?
    @State private var running = RunningQuestion()
    /// What the page asks now, its directory and its term; nil under two
    /// characters, where it asks nothing.
    private var question: String? {
        let term = SourcePageWrite.typed(searchText)
        return term.count >= 2 ? "\(source)|\(term)" : nil
    }
    private var isSearching: Bool { running.shows(now: question) }
    private var results: [PodcastSearchResult] { searchAnswer?.value ?? [] }
    @State private var subscribingFeeds: Set<String> = []

    @State private var showAddByURL = false
    @State private var feedURL = ""
    @State private var feedUser = ""
    @State private var feedPassword = ""
    @State private var urlError: String?
    /// Why the last add did not reach its feed (`SubscribeTap.notReached`).
    @State private var notReachedSentence: String?
    /// "Add Feed" waits for its feed.
    @State private var adding = false
    /// The feed whose login waits for the question before it is stored.
    @State private var feedLoginQuestion: String?

    /// What a form says when the person said no to the question.
    static var loginNotSavedSentence: String {
        String(localized: "The login was not saved: this feed is reached without encryption.")
    }

    /// The source whose file picker is open; the buttons set it.
    @State private var importPickerSource: ForeignSource?
    @State private var opmlShareURL: URL?
    @State private var importMessage: String?
    @State private var isImporting = false
    /// A read foreign library waiting in its preview for Apply.
    @State private var pendingImport: PendingForeignImport?

    /// Said when the switch of Audiobookshelf turned gpodder off.
    @State private var podcastServerNote: String?
    @State private var isSyncing = false
    @State private var syncMessage: String?
    /// The switch of the server the mirror writes to (`AppStorageKeys.absPrivateFeeds`).
    @State private var privateFeedsOn = false

    var body: some View {
        List {
            Section {
                AppSwitch(isOn: $absPodcastsEnabled.travelling(as: AppStorageKeys.absPodcastsEnabled)) {
                    Label("Use Audiobookshelf for podcasts", systemImage: "books.vertical")
                }
            } footer: {
                Text("Off = your Audiobookshelf server is used only for audiobooks. Turn on to also manage podcasts on it (subscribe, download, sync).")
            }
            searchSection
            if isSearching || searchAnswer != nil {
                resultsSection
            }
            addByURLSection
            pinchflatSection
            tileCountSection
            importSection
            if absPodcastsEnabled && absPodcast.hasPodcasts { serverSyncSection }
            NavigationLink {
                GPodderSettingsView()
            } label: {
                Label("gpodder Sync", systemImage: "arrow.triangle.2.circlepath")
            }
            NavigationLink {
                PodcastIndexKeyView()
            } label: {
                Label("PodcastIndex Access", systemImage: "key")
            }
            // Subscription list deliberately at the very bottom (after search/add/manage).
            subscriptionsSection
            premiumManagementSection
            archivedSection
        }
        .navigationTitle("Podcasts")
        .navigationBarTitleDisplayMode(.inline)
        .bottomBarClearance()
        // Toggling takes effect immediately: ABS probes or clears its state.
        .onChange(of: absPodcastsEnabled) { _, on in
            // One podcast server at a time, by the one setter; the person hears it.
            if AppStorageKeys.setABSPodcastsEnabled(on) {
                podcastServerNote = String(localized: "gpodder is now off. Mär works with one podcast server at a time.")
            }
            Task { await absPodcast.refresh() }
        }
        .alert("Podcast source changed", isPresented: Binding(
            get: { podcastServerNote != nil }, set: { if !$0 { podcastServerNote = nil } }
        )) { Button("OK", role: .cancel) {} } message: { Text(podcastServerNote ?? "") }
        // What leaves the device, before it leaves: shows, episodes with
        // a state, and the private feeds held back (premium, access in the
        // address, the own server: `staysHome`). Their exclusion is
        // the safe default, "include anyway" the deliberate second step
        // for the own-backup case.
        .confirmationDialog(
            Text("\(opmlShowCount) shows, \(opmlStateCount) episodes with a state"),
            isPresented: $opmlPremiumHintShown, titleVisibility: .visible
        ) {
            if opmlExcludedCount > 0 {
                Button("Export without private feeds") { performExport(includePremium: false) }
                    .accessibilityIdentifier("opml-export-confirm")
                Button("Include anyway", role: .destructive) { performExport(includePremium: true) }
            } else {
                Button("Export OPML") { performExport(includePremium: false) }
                    .accessibilityIdentifier("opml-export-confirm")
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if opmlExcludedCount > 0 {
                Text("\(opmlExcludedCount) private feeds not exported, because they contain personal access links or come from your own server. Their listening states stay out with them.")
            } else {
                Text("Listening states travel with their shows; a plain OPML reader ignores them.")
            }
        }
        // An export whose file could not be written says so, with its code;
        // before, the tap did nothing.
        .alert(Text("Export OPML"), isPresented: Binding(get: { opmlExportError != nil },
                                                         set: { if !$0 { opmlExportError = nil } })) {
            Button("OK", role: .cancel) { opmlExportError = nil }
        } message: {
            Text(verbatim: opmlExportError ?? "")
        }
        .sheet(isPresented: Binding(get: { opmlShareURL != nil },
                                    set: { shown in
                                        // The share closed: the file goes, it may carry the access of a private feed.
                                        guard !shown else { return }
                                        if let opmlShareURL { LocalAddress.discardExport(opmlShareURL) }
                                        opmlShareURL = nil
                                    })) {
            if let opmlShareURL {
                // Minimal share host. ShareLink needs a stable view context.
                NavigationStack {
                    VStack(spacing: 16) {
                        Text("Your subscriptions as OPML")
                            .font(.headline)
                        if let file = LocalAddress.exportedFile(opmlShareURL) {
                            ShareLink(item: file) {
                                Label("Share OPML", systemImage: "square.and.arrow.up")
                                    .font(.body.weight(.semibold))
                            }
                            .accessibilityIdentifier("opml-share-link")
                        }
                    }
                    .padding()
                    .presentationDetents([.height(180)])
                }
                .softTopScrollEdge()
                .followsAppearanceChoice()
            }
        }
        .modifier(ForeignImportEntries(
            pickerSource: $importPickerSource,
            pending: $pendingImport,
            message: $importMessage,
            onPick: handleImport))
        .alert(Text(verbatim: SubscribeTap.failureTitle(alreadyHeld: subscribeErrorAlreadyHeld)), isPresented: Binding(
            get: { subscribeError != nil },
            set: { if !$0 { subscribeError = nil; subscribeErrorAlreadyHeld = false } }
        )) {
            Button("OK", role: .cancel) { subscribeError = nil; subscribeErrorAlreadyHeld = false }
        } message: {
            if let subscribeError { Text(subscribeError) }
        }
        // A new premium feed matched an existing free subscription. Ask,
        // never replace silently. Decline keeps both (today's behavior).
        .alert("Premium feed detected", isPresented: Binding(
            get: { subs.pendingPremiumReplacement != nil },
            set: { if !$0 { subs.pendingPremiumReplacement = nil } }
        ), presenting: subs.pendingPremiumReplacement) { offer in
            Button("Replace") { subs.replaceFreeWithPremium(offer) }
            Button("Keep Both", role: .cancel) { subs.pendingPremiumReplacement = nil }
        } message: { offer in
            Text("“\(offer.showTitle)” looks like the premium version of an existing subscription. Replace the free feed and carry over listening progress and downloads?")
        }
        // Debounce: wait briefly after typing, then search.
        .task(id: searchText) {
            let term = SourcePageWrite.typed(searchText)
            guard term.count >= 2 else { searchAnswer = nil; return }
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            await runSearch(term)
        }
    }

    // MARK: - Search

    @ViewBuilder
    private var searchSection: some View {
        Section {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search Podcasts", text: $searchText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !searchText.isEmpty {
                    Button { searchText = ""; searchAnswer = nil } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Clear search"))
                }
            }
            if AppStorageKeys.podcastIndexConfigured {
                Picker("Search source", selection: $source) {
                    Text("Apple").tag(Source.apple)
                    Text("PodcastIndex").tag(Source.podcastIndex)
                }
                .pickerStyle(.segmented)
                .onChange(of: source) { _, _ in
                    let term = SourcePageWrite.typed(searchText)
                    if term.count >= 2 { Task { await runSearch(term) } }
                }
            }
        }
    }

    @ViewBuilder
    private var resultsSection: some View {
        Section {
            if isSearching {
                WorkingLine("Searching…")
            } else if searchAnswer?.failed == true {
                LoadFailedView(form: .row) {
                    let term = SourcePageWrite.typed(searchText)
                    if term.count >= 2 { Task { await runSearch(term) } }
                }
            } else if results.isEmpty {
                Text("No results.").foregroundStyle(.secondary)
            } else {
                ForEach(results) { result in
                    resultRow(result)
                }
            }
        }
    }

    private func resultRow(_ result: PodcastSearchResult) -> some View {
        HStack(spacing: 12) {
            artwork(url: result.artworkURL.flatMap { URL(string: $0) })
            VStack(alignment: .leading, spacing: 2) {
                Text(result.title).lineLimit(1)
                if let author = result.author {
                    Text(author).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            subscribeButton(for: result)
        }
    }

    @ViewBuilder
    private func subscribeButton(for result: PodcastSearchResult) -> some View {
        if isSubscribed(result.feedURL) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        } else if subscribingFeeds.contains(result.feedURL) {
            ProgressView()
        } else {
            Button("Subscribe") {
                subscribingFeeds.insert(result.feedURL)
                Task {
                    let ok = await performSubscribe(feedURL: result.feedURL)
                    // A row has no field to say it beside.
                    if !ok, subscribeError == nil { subscribeError = String(localized: "This podcast could not be loaded. Try again later.") }
                    subscribingFeeds.remove(result.feedURL)
                }
            }
            .buttonStyle(.borderless)
        }
    }

    /// Already subscribed (locally OR on the server). Normalized feed URL.
    /// `subs` and `absPodcast` stay observed above, so this page still
    /// redraws when a subscription appears.
    private func isSubscribed(_ feedURL: String) -> Bool {
        PodcastShowSources.isSubscribed(feedURL: feedURL)
    }

    /// A credentialed subscription on the SAME host as the typed
    /// URL. The "provider account" is derived from existing feeds, no new
    /// persistence. Only offered while the login fields are empty.
    private var providerLoginSource: PodcastShow? {
        let url = SourcePageWrite.typed(feedURL)
        guard !url.isEmpty,
              SourcePageWrite.typed(feedUser).isEmpty, feedPassword.isEmpty else { return nil }
        let host = PodcastIdentity.feedHost(url)
        guard !host.isEmpty else { return nil }
        return subs.shows.first {
            // Only a sign-in read now is offered for reuse.
            PodcastIdentity.feedHost($0.feedURL) == host
                && PodcastFeedAuth.signInHeld(feedKey: PodcastIdentity.feedKey($0.feedURL)) == true
        }
    }

    /// Whether "Add Feed" takes a tap: an address, and no add under way. A
    /// second add would read the login the first one just wrote as the one
    /// that stood before, and put it back when both fail.
    nonisolated static func takesAdd(typed: String, adding: Bool) -> Bool {
        !typed.isEmpty && !adding
    }

    /// Adds the typed feed, its login stored first (private and premium
    /// feeds). Asked again after the question gave the consent.
    private func addFeed() {
        let url = SourcePageWrite.typed(feedURL)
        guard Self.takesAdd(typed: url, adding: adding) else { return }
        urlError = nil
        // Store credentials BEFORE fetching (private/premium feeds).
        // Empty fields + a known provider host → adopt that login;
        // empty fields and none → store nothing (`FeedLoginOnAdd`).
        let provider = providerLoginSource
            .flatMap { PodcastFeedAuth.credentials(feedKey: PodcastIdentity.feedKey($0.feedURL)) }
        let feedKey = PodcastIdentity.feedKey(url)
        let before = PodcastFeedAuth.access(feedKey: feedKey)
        let momentBefore = PodcastFeedAuth.moment(feedKey: feedKey)
        let removedBefore = PodcastFeedAuth.removals()[feedKey]
        var wrote = false
        if let login = FeedLoginOnAdd.toStore(user: SourcePageWrite.typed(feedUser),
                                              password: feedPassword, providerLogin: provider,
                                              typed: { (user: $0, password: $1) }) {
            // A login for a public http address goes there only with the
            // consent of its origin: the question first, the add again on a yes.
            // Asked by the address the feed is reached at: a foreign host is
            // raised to https, so nothing goes there in the open.
            let asked = PodcastFeedAddress.requestURL(url)?.absoluteString ?? url
            if CleartextConsent.feedAsksBeforeLogin(asked, user: login.user, password: login.password) {
                feedLoginQuestion = asked
                return
            }
            // A login the keychain did not take is said, and the
            // feed is not added without it, as in the editor.
            guard PodcastFeedAuth.set(feedKey: feedKey,
                                      user: login.user,
                                      password: login.password) else {
                urlError = PodcastFeedAuth.notStoredSentence(feedKey: feedKey)
                return
            }
            wrote = true
        }
        let undo: FeedLoginOnAdd.Undo<(user: String, password: String)>
        if case .present(let user, let password) = before {
            undo = FeedLoginOnAdd.undo(before: (user, password), beforeRead: true, wrote: wrote)
        } else {
            undo = FeedLoginOnAdd.undo(before: nil, beforeRead: before != .unknown, wrote: wrote)
        }
        adding = true
        Task {
            defer { adding = false }
            let ok = await performSubscribe(feedURL: url)
            if !ok {
                // A failed add takes its login back: the one that
                // stood before returns with its own moment, a new
                // one goes.
                switch undo {
                case .nothing: break
                case .putBack(let login):
                    PodcastFeedAuth.putBack(feedKey: feedKey, user: login.user, password: login.password,
                                            momentMs: momentBefore, defaults: .standard)
                case .remove:
                    PodcastFeedAuth.takeBack(feedKey: feedKey, removedAtMs: removedBefore)
                }
            }
            if ok {
                feedURL = ""; feedUser = ""; feedPassword = ""; showAddByURL = false
            } else if subscribeError == nil {
                // The alert already says why when the subscription was set out.
                urlError = notReachedSentence ?? String(localized: "Could not load this feed. Check the URL or login.")
            }
        }
    }

    /// Create a subscription through the one way of a tap
    /// (`SubscribeTap.subscribe`) and say here what it could not do.
    private func performSubscribe(feedURL: String) async -> Bool {
        notReachedSentence = nil
        let (tap, onServer) = await SubscribeTap.subscribe(feedURL)
        switch tap {
        case .subscribed, .heldOnServer:
            // Held on Audiobookshelf counts as subscribed: the show is there.
            // Subscribed while the server was unread: the next read settles it.
            PodcastSubscribeBadge.settle(tap, feedURL: feedURL)
            Task { await PodcastSubscribeBadge.tellGpodder(onServer: onServer) }
            return true
        case .failed(let sentence):
            // The server's own sentence; a feed that did not load here is
            // said beside the field.
            if onServer { subscribeError = sentence }
            return false
        case .notReached(let sentence):
            notReachedSentence = sentence
            return false
        case .alreadyHeld(let sentence):
            subscribeErrorAlreadyHeld = true
            subscribeError = sentence
            return false
        case .setOut:
            subscribeError = String(localized: "Audiobookshelf could not be read, so shows that may be subscribed there were not added here. Try again when the server is reachable.")
            return false
        }
    }

    // MARK: - Subscriptions / URL

    /// Archived server shows (subscription ended, history kept on the server).
    @ViewBuilder
    private var archivedSection: some View {
        let archived = absPodcast.archivedShows
        if !archived.isEmpty {
            Section("Archived") {
                ForEach(archived) { show in
                    HStack {
                        Text(show.title).lineLimit(1)
                        Spacer()
                        Button("Reactivate") { absPodcast.setArchived(show.id, false) }
                            .buttonStyle(.borderless)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var subscriptionsSection: some View {
        if !subs.shows.isEmpty {
            Section("Subscriptions") {
                ForEach(subs.shows) { show in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(show.title).lineLimit(1)
                        Text("\(show.episodes.count) episodes")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                // ONE unsubscribe, not a second one that does less. Calling
                // `subs.unsubscribe` alone removes the RSS side, keeps the ABS
                // twin of the same feed ACTIVE and runs no gpodder reconcile:
                // the show then stands in the tab (as the server copy) while
                // the settings list says it is gone.
                .onDelete { offsets in
                    let picked = offsets.map { subs.shows[$0] }
                    for show in picked { podcastUnsubscribe(show) }
                }
            }
        }
    }

    // MARK: - Premium management

    /// THE management surface for premium feeds. Which feeds have a
    /// login, which are the token-URL class, change/delete credentials (until
    /// now only possible at subscribe time). URLs render MASKED.
    /// The shared always-visible management (provider groups,
    /// manual marking, twin repair). Same view as on the Podcasts pill
    /// (second access point, one truth).
    private var premiumManagementSection: some View {
        PremiumFeedsSection()
    }

    // MARK: - Pinchflat server

    @State private var pinchflatURL: String = PinchflatClient.serverURL?.absoluteString ?? ""
    @State private var pinchflatToken = ""
    @State private var pinchflatUser = ""
    @State private var pinchflatPassword = ""
    @State private var pinchflatStatus: String?
    /// The origin of mirrored feeds whose login waits for the question, and
    /// the mirror waiting for its answer.
    @State private var originQuestion: String?
    @State private var originAnswer: CheckedContinuation<Bool, Never>?
    @State private var pinchflatBusy = false
    @State private var showPinchflat = false
    /// The question before a sign-in at a public http address, and the
    /// action it holds until "Sign In Anyway".
    @State private var askingCleartext = false
    @State private var cleartextSignIn: (() -> Void)?
    @State private var headers = CustomHeadersDraft()

    private func signInAsking(_ action: @escaping () -> Void) {
        guard CleartextAddress.asksBeforeSignIn(pinchflatURL) else { return action() }
        cleartextSignIn = action
        askingCleartext = true
    }

    /// Connect = done. The server's channel list
    /// MIRRORS into its own group; new channels arrive on refresh, hiding is
    /// the opt-out. Visible errors belong to THIS manual gesture;
    /// the app-start pass stays silent.
    /// Hidden channels for the re-admit list (revision-driven.
    /// UserDefaults writes don't invalidate SwiftUI on their own).
    @State private var hiddenRevision = 0
    private var hiddenChannels: [(feedURL: String, title: String)] {
        _ = hiddenRevision
        return PinchflatSync.hiddenEntries()
    }

    @ViewBuilder
    private var pinchflatSection: some View {
        Section {
            // This was the ONLY one of the fourteen sources without an
            // on/off switch. Shutting it down meant DELETING it, and
            // afterwards address and token had to be entered again. Now it
            // behaves like all its neighbours: switching off leaves the
            // credentials in place.
            AppSwitch(isOn: $pinchflatEnabled.travelling(as: AppStorageKeys.pinchflatEnabled)) {
                Label("Use Pinchflat", systemImage: "play.rectangle.on.rectangle")
            }
            .accessibilityIdentifier("pinchflat-toggle")
            .onAppear {
                // A write that failed before says so again when the form opens.
                if pinchflatStatus == nil, let url = PinchflatClient.serverURL {
                    pinchflatStatus = KeychainStore.notStoredSentence(forKeys: PinchflatClient.signInKeys(for: url))
                }
            }
            DisclosureGroup(isExpanded: $showPinchflat) {
                CredentialField.serverURL("Server URL", text: $pinchflatURL,
                                          id: "pinchflat-url",
                                          service: .pinchflat,
                                          asksBeforeCleartext: true)
                CleartextHint(address: pinchflatURL)
                // Token FIELD + help line. No HTML scraping.
                CredentialField.secret("Route token", text: $pinchflatToken,
                                       id: "pinchflat-token", kind: .key)
                Text("Find the route token in Pinchflat under Settings.")
                    .font(.caption).foregroundStyle(.secondary)
                CredentialField.username("Username (optional)", text: $pinchflatUser,
                                         id: "pinchflat-username")
                CredentialField.secret("Password (optional)", text: $pinchflatPassword,
                                       id: "pinchflat-password")
                if let status = pinchflatStatus {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
                LocalNetworkSettingsButton(message: pinchflatStatus)
                // The SAVED state is visible. Never a matter of faith.
                if let host = PinchflatClient.serverURL?.host {
                    Label {
                        Text("Connected to \(host)")
                    } icon: {
                        Image(systemName: "checkmark.circle")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Button {
                    signInAsking { headers.trying(at: pinchflatURL) { Task { await connectPinchflat() } } }
                } label: {
                    if pinchflatBusy { ProgressView() } else { Text("Connect") }
                }
                .disabled(pinchflatBusy || SourcePageWrite.typed(pinchflatURL).isEmpty)
                if PinchflatClient.isConfigured {
                    Button("Refresh channel list") {
                        signInAsking { Task { await connectPinchflat(reconnect: true) } }
                    }
                    .disabled(pinchflatBusy)
                    Button("Disconnect server", role: .destructive) {
                        PinchflatClient.disconnect()
                        pinchflatStatus = nil
                        pinchflatURL = ""
                        headers.signedOut(typed: pinchflatURL)
                    }
                }
                // Re-admit hidden channels HERE (the hide gesture
                // lives on the tiles; this is its visible way back). Unhide
                // kicks one mirror pass. Server = source of truth.
                ForEach(hiddenChannels, id: \.feedURL) { entry in
                    Button {
                        guard PinchflatSync.unhide(feedURL: entry.feedURL, in: subs) else { return }
                        hiddenRevision += 1
                        Task { await readmit(entry) }
                    } label: {
                        Label {
                            Text("Show \"\(entry.title)\" again")
                        } icon: {
                            Image(systemName: "eye")
                        }
                    }
                    // One mirror pass at a time, like the connect button:
                    // two taps must not start two passes.
                    .disabled(pinchflatBusy)
                }
            } label: {
                Label("Pinchflat Server", systemImage: "play.rectangle.on.rectangle")
            }
        } footer: {
            Text("Mirrors every channel of your Pinchflat server as its own group. Manage channels in Pinchflat, Mär serves them. Content plays from your server; provenance is shown as YouTube.")
        }
        .cleartextSignInQuestion(isPresented: $askingCleartext, address: pinchflatURL) {
            cleartextSignIn?()
            cleartextSignIn = nil
        }
        // Once per origin of the mirrored feeds without the consent.
        .cleartextFeedLoginQuestion(address: $originQuestion) { allowed in
            originAnswer?.resume(returning: allowed)
            originAnswer = nil
        }
        if showPinchflat {
            CustomHeadersSection(address: pinchflatURL, saved: { PinchflatClient.serverURL?.absoluteString ?? "" }, idPrefix: "pinchflat", draft: $headers)
        }
    }

    /// A re-admit is only real once the mirror ran AND this channel is a
    /// member of the group again: with the source off, the server away or
    /// the channel deleted in Pinchflat it would leave this list and never
    /// reach the group. Then the line stays, and the page says why. The
    /// question is the membership of this one channel, never the size of
    /// the group (that said "joined" as long as any other channel stood).
    /// A channel the person follows by hand is here as well, outside the
    /// group, and needs no line in the hidden list; neither does one that
    /// stands under "Not followed yet".
    private func readmit(_ entry: (feedURL: String, title: String)) async {
        pinchflatBusy = true
        defer { pinchflatBusy = false }
        do {
            var passEnded = false
            do {
                _ = try await PinchflatSync.mirror(asking: askOrigin)
            } catch is CancellationError {
                // bearable, because the answer below names what ended it
                passEnded = true
            }
            switch PinchflatMirror.readmitOutcome(sourceOn: AppStorageKeys.pinchflatEnabledValue,
                                                  active: AppStorageKeys.pinchflatActive,
                                                  serverKnown: PinchflatClient.isConfigured,
                                                  member: PodcastSubscriptions.shared.isMirrored(feedURL: entry.feedURL)
                                                      || subs.isFollowedByHand(feedURL: entry.feedURL)
                                                      || subs.standsAsNotFollowed(feedURL: entry.feedURL),
                                                  passEnded: passEnded) {
            case .joined:
                return
            case .switchedOff:
                pinchflatStatus = String(localized: "The channel stays hidden: the source is switched off.")
            case .areaOff:
                pinchflatStatus = String(localized: "The channel stays hidden: this source is on, but the Podcasts tab is off.")
            case .noServer:
                pinchflatStatus = String(localized: "The channel stays hidden: no server is set up. Connect one above.")
            case .notAsked:
                break
            case .notListed:
                pinchflatStatus = String(localized: "The channel stays hidden: the server no longer lists it.")
            }
        } catch {
            pinchflatStatus = (error as? any SaysForeignRedirect)?.foreignRedirect?.sentence
                ?? String(localized: "The channel stays hidden: the server is not reachable right now.")
        }
        // The line first: under a held hand-over the act itself ends.
        PinchflatSync.staysHidden(feedURL: entry.feedURL, title: entry.title)
        PinchflatSync.hide(feedURL: entry.feedURL, title: entry.title)
        hiddenRevision += 1
    }

    /// The question for one origin of the mirror, answered by the alert.
    private func askOrigin(_ origin: String) async -> Bool {
        await withCheckedContinuation { answer in
            originAnswer = answer
            originQuestion = origin
        }
    }

    private func connectPinchflat(reconnect: Bool = false) async {
        pinchflatBusy = true
        defer {
            pinchflatBusy = false
            // Refused, nothing of its headers stays.
            ServerHeaders.finishAttempt(signedIn: false)
        }
        pinchflatStatus = nil
        var signInAt: URL?
        if !reconnect {
            // Normalize (scheme-less input is the common case) and show
            // a visible form error on unusable input. The existing
            // configuration stays untouched either way.
            guard let url = PinchflatClient.normalizedServerURL(from: pinchflatURL) else {
                pinchflatStatus = SourceReadiness.unreadableAddress.sentence
                return
            }
            pinchflatURL = url.absoluteString
            signInAt = url
        }
        let outcome = await PinchflatConnect.run({
            .init(address: pinchflatURL, token: pinchflatToken, user: pinchflatUser, password: pinchflatPassword)
        }, signingInAt: signInAt, stored: { asked in
            ServerHeaders.finishAttempt(signedIn: true)
            if pinchflatToken == asked.token { pinchflatToken = "" }
            if pinchflatPassword == asked.password { pinchflatPassword = "" }
        }, asking: askOrigin)
        switch outcome {
        case .ended:
            return
        case .connected(let count):
            pinchflatStatus = [String(localized: "Connected: \(count) channels in the group."),
                               PinchflatMirror.withoutLoginSentence(PinchflatSync.lastWithoutLogin)]
                .compactMap { $0 }.joined(separator: " ")
        case .notStored(let url):
            pinchflatStatus = KeychainStore.notStoredSentence(forKeys: PinchflatClient.signInKeys(for: url))
                ?? ErrorSentence.notStored(status: nil)
        case .failed(let error, let address):
            pinchflatStatus = await PinchflatConnect.sentence(for: error, address: address)
        }
    }

    @ViewBuilder
    private var addByURLSection: some View {
        Section {
            DisclosureGroup(isExpanded: $showAddByURL) {
                CredentialField.serverURL("Feed URL", text: $feedURL,
                                          id: "feed-url")
                CredentialField.username("Username (optional)", text: $feedUser,
                                         id: "feed-username")
                CredentialField.secret("Password (optional)", text: $feedPassword,
                                       id: "feed-password")
                // Provider premium: another show of a
                // provider you already have a login for. Reuse it, visibly.
                if let source = providerLoginSource {
                    Label("Will use your \(PodcastIdentity.feedHost(source.feedURL)) login (from “\(source.title)”)",
                          systemImage: "person.badge.key")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button("Add Feed") { addFeed() }
                .cleartextFeedLoginQuestion(address: $feedLoginQuestion) { allowed in
                    if allowed { addFeed() } else { urlError = Self.loginNotSavedSentence }
                }
                .disabled(!Self.takesAdd(typed: SourcePageWrite.typed(feedURL), adding: adding))
                .accessibilityIdentifier("podcast-add-feed")
                if adding { WorkingLine("Loading…") }
                if let urlError {
                    Text(urlError).font(.caption).foregroundStyle(.red)
                }
            } label: {
                Label("Add by URL", systemImage: "link")
                    .accessibilityIdentifier("podcast-add-by-url")
            }
        } footer: {
            Text("For private or premium feeds that need a login, add the username and password.")
        }
    }

    /// Write the OPML to a temp file and hand it to the share
    /// sheet (a file shares/saves cleanly everywhere; string items don't).
    /// Premium/token feeds stay OUT of the export by
    /// default (a shared OPML would give the access away). Entry point: with
    /// premium feeds present the visible hint dialog takes over. Exporting
    /// continues from there (safe default, or "include anyway" as a
    /// deliberate second step for the own-backup case).
    private func exportOPML() {
        let shows = PodcastSubscriptions.shared.shows.map { (title: $0.title, feedURL: $0.feedURL) }
        let split = OPMLExport.partition(
            shows: shows, staysHome: { PodcastSubscriptions.staysHome($0) })
        opmlExcludedCount = split.excluded.count
        opmlShowCount = split.safe.count
        opmlStateCount = OPMLExport.states(PodcastSubscriptions.shared.exportableStates(), for: split.safe).count
        opmlPremiumHintShown = true
    }

    private func performExport(includePremium: Bool) {
        let shows = PodcastSubscriptions.shared.shows.map { (title: $0.title, feedURL: $0.feedURL) }
        let split = OPMLExport.partition(shows: shows,
                                         staysHome: { PodcastSubscriptions.staysHome($0) })
        let written = includePremium ? shows : split.safe
        let doc = OPMLExport.document(shows: written,
                                      states: OPMLExport.states(PodcastSubscriptions.shared.exportableStates(),
                                                                for: written),
                                      generatedAt: Date())
        let export = LocalAddress.export(doc)
        if let file = export.file { opmlShareURL = file }
        if let sentence = export.sentence { opmlExportError = sentence }
    }

    // MARK: - Display

    @AppStorage(AppStorageKeys.podcastTileCountMode) private var tileCountMode = PodcastTileCount.standard.rawValue

    /// The one app-wide choice for the number on show tiles.
    private var tileCountSection: some View {
        Section {
            Picker(selection: $tileCountMode) {
                Text("All unplayed").tag(PodcastTileCount.allUnplayed.rawValue)
                Text("New since last played").tag(PodcastTileCount.newSinceLastPlayed.rawValue)
                Text("Off").tag(PodcastTileCount.off.rawValue)
            } label: {
                Label("Count on show tiles", systemImage: "number.circle")
            }
            .accessibilityIdentifier("podcast-tile-count")
            // A choice that travels, like the sort of the podcast view.
            .onChange(of: tileCountMode) { _, new in
                AppStorageKeys.noteChoice(new, key: AppStorageKeys.podcastTileCountMode)
            }
        } footer: {
            Text("All unplayed counts every episode you have not played, as Apple Podcasts and Pocket Casts do. New since last played counts only episodes newer than the last one you played.")
        }
    }

    // MARK: - Import

    /// Premium-exclusion dialog state.
    @State private var opmlExcludedCount = 0
    @State private var opmlShowCount = 0
    @State private var opmlStateCount = 0
    @State private var opmlPremiumHintShown = false
    /// The sentence of an export whose file could not be written.
    @State private var opmlExportError: String?

    @ViewBuilder
    private var importSection: some View {
        Section {
            Button {
                importPickerSource = .opml
            } label: {
                Label("Import OPML", systemImage: "square.and.arrow.down")
            }
            .disabled(isImporting)
            .accessibilityIdentifier("import-opml")
            // The export counterpart. Subscriptions as OPML via
            // the share sheet (pure builder, no network).
            Button {
                exportOPML()
            } label: {
                Label("Export OPML", systemImage: "square.and.arrow.up")
            }
            .disabled(PodcastSubscriptions.shared.shows.isEmpty)
            .accessibilityIdentifier("opml-export")
            Button {
                importPickerSource = .applePodcasts
            } label: {
                Label("Import from Apple Podcasts", systemImage: "square.and.arrow.down.on.square")
            }
            .disabled(isImporting)
            .accessibilityIdentifier("import-apple")
            Button {
                importPickerSource = .antennaPod
            } label: {
                Label("Import from AntennaPod", systemImage: "square.and.arrow.down.on.square")
            }
            .disabled(isImporting)
            .accessibilityIdentifier("import-antennapod")
            Button {
                pendingImport = PendingForeignImport(source: .pocketCasts, library: nil)
            } label: {
                Label("Import from Pocket Casts", systemImage: "person.crop.circle.badge.checkmark")
            }
            .disabled(isImporting)
            .accessibilityIdentifier("import-pocketcasts")
            if isImporting {
                WorkingLine("Importing…")
            }
            // The guides are the ONE place that says how each app exports
            // and what comes along.
            NavigationLink {
                Form { ImportGuidesSection() }
                    .navigationTitle(Text("Bring your listening history"))
                    .navigationBarTitleDisplayMode(.inline)
                    .bottomBarClearance()
            } label: {
                Label("How to export from other apps", systemImage: "questionmark.circle")
            }
            .accessibilityIdentifier("import-guides")
        } header: {
            Text("Import")
        } footer: {
            Text("Each guide says what its source carries and how to get its file.")
        }
    }

    /// Mirror local RSS subscriptions to the server (ABS canonical). For a
    /// reconciled, cross-device state. Idempotent.
    private var serverSyncSection: some View {
        Section {
            Button {
                isSyncing = true
                Task {
                    let r = await PodcastSubscriptionSync.reconcile(refreshExistingCovers: true)
                    syncMessage = r.summary
                    isSyncing = false
                }
            } label: {
                Label("Sync subscriptions to server", systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(isSyncing)
            AppSwitch(isOn: privateFeedsBinding) { Text("Also transfer private feeds") }
            .onAppear { privateFeedsOn = AppStorageKeys.absPrivateFeeds(server: Self.absServer) }
            if isSyncing {
                WorkingLine("Syncing…")
            }
            if let syncMessage {
                Text(syncMessage).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("Server Sync")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Mirrors your local subscriptions to Audiobookshelf so they sync across devices. Nothing is deleted; archived shows are reactivated.")
                Text("Private and premium feeds carry your personal key in their address. Transferring them puts the key on the server, where every user of this library can see it. Feeds with a login stay on this device.")
            }
        }
    }

    /// The server the mirror writes to; its switch is its own.
    private static var absServer: String { AppStorageKeys.string(AppStorageKeys.absSignedInServer) ?? "" }

    /// The switch of this server, off until turned on here.
    private var privateFeedsBinding: Binding<Bool> {
        Binding(get: { privateFeedsOn }, set: { on in
            privateFeedsOn = on
            AppStorageKeys.setAbsPrivateFeeds(on, server: Self.absServer)
        })
    }

    /// Read the selected file into the common library and open its
    /// preview. Nothing is applied here; the sheet does that on Apply.
    private func handleImport(_ result: Result<[URL], Error>, source: ForeignSource) {
        isImporting = true
        Task {
            defer { isImporting = false }
            let read = await ForeignImportReading.read(result, source: source)
            pendingImport = read.pending
            importMessage = read.message
        }
    }

    // MARK: - Logik

    private func runSearch(_ term: String) async {
        // The question this search answers: its directory and its term.
        let asked = "\(source)|\(term)"
        running.begins(asked)
        let directory: PodcastDirectory
        if source == .podcastIndex, AppStorageKeys.podcastIndexConfigured {
            directory = PodcastIndexDirectory(
                key: AppStorageKeys.podcastIndexEffectiveKey,
                secret: AppStorageKeys.podcastIndexEffectiveSecret
            )
        } else if AppStorageKeys.appleCatalogEnabledValue {
            directory = ITunesDirectory()
        } else if AppStorageKeys.podcastIndexConfigured {
            // Apple off: the search runs via PodcastIndex.
            directory = PodcastIndexDirectory(
                key: AppStorageKeys.podcastIndexEffectiveKey,
                secret: AppStorageKeys.podcastIndexEffectiveSecret
            )
        } else {
            // No directory may be asked. An honest empty result, no request.
            searchAnswer = .value([])
            running.ends(asked)
            return
        }
        let answer = await FetchAnswer.of("podcast directory search", logger: .rss) {
            try await directory.search(term)
        }
        running.ends(asked)
        // An answer for an earlier term or directory is not this page's
        // answer any more: the newer search writes its own.
        guard AskedStill.current(asked: asked, now: "\(source)|\(SourcePageWrite.typed(searchText))") else {
            Logger.rss.notice("PODCAST search answer dropped: the question moved on")
            return
        }
        // A cancelled search (a newer keystroke) leaves the last answer.
        if case .cancelled = answer {} else { searchAnswer = answer }
    }

    @ViewBuilder
    private func artwork(url: URL?) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Group {
            if let url {
                CachedAsyncImage(url: url, useThumbnail: true) { image, pixels in
                    CoverFitting(image: image, pixelSize: pixels, backdrop: .neutral)
                } placeholder: {
                    shape.fill(Color.secondary.opacity(0.15))
                }
            } else {
                shape.fill(Color.secondary.opacity(0.15))
                    .overlay(Image(systemName: "mic").foregroundStyle(.secondary))
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(shape)
    }
}

/// PodcastIndex access (optional). Key (public, UserDefaults) + secret
/// (credential, in the keychain).
private struct PodcastIndexKeyView: View {
    @AppStorage(AppStorageKeys.podcastIndexKey) private var key = ""
    @State private var secret = Self.storedSecret()
    /// The sentence of a secret the keychain did not take, after a save and
    /// when the page opens (a refused move of an old value says it too).
    @State private var notStored: String?

    /// The stored secret into the field the person edits: a secure field
    /// edits a string. The one place the view takes the secret out.
    private static func storedSecret() -> String {
        AppStorageKeys.podcastIndexStoredSecret?.reveal() ?? ""
    }

    private static func notStoredSentence() -> String? {
        KeychainStore.notStoredSentence(forKeys: [KeychainKey.podcastIndexSecret])
    }

    var body: some View {
        Form {
            Section {
                TextField("PodcastIndex API Key", text: $key)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("API Secret", text: $secret)
                    .onChange(of: secret) { _, newValue in
                        notStored = nil
                        if !AppStorageKeys.setPodcastIndexSecret(newValue) { notStored = Self.notStoredSentence() }
                    }
                if let notStored {
                    Text(notStored)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            } footer: {
                Text("Optional. A free key from podcastindex.org enables searching the open PodcastIndex catalog in addition to Apple.")
            }
        }
        .onAppear { notStored = Self.notStoredSentence() }
        .navigationTitle("PodcastIndex Access")
        .navigationBarTitleDisplayMode(.inline)
        .bottomBarClearance()
    }
}


/// Change/delete the login of ONE premium feed. The management sheet
/// behind the Premium Feeds section (until now credentials could only be set
/// while subscribing). Token feeds show their class; a login can coexist.
struct PremiumFeedEditor: View {
    let show: PodcastShow
    @Environment(\.dismiss) private var dismiss

    @State private var user = ""
    @State private var password = ""
    /// The sentence of a sign-in the keychain did not take.
    @State private var saveError: String?
    /// The feed whose login waits for the question before it is stored.
    @State private var loginQuestion: String?

    private var feedKey: String { PodcastIdentity.feedKey(show.feedURL) }

    /// Whether another feed of the same origin still sends a login there, so
    /// the consent of the origin stays when this feed's login goes. `held`
    /// answers per feed key; nil, not read now, counts as held.
    nonisolated static func originStaysInUse(_ feedURL: String, feeds: [String], held: (String) -> Bool?) -> Bool {
        guard let origin = CleartextConsent.origin(of: feedURL) else { return false }
        let own = PodcastIdentity.feedKey(feedURL)
        return feeds.contains {
            CleartextConsent.origin(of: $0) == origin && PodcastIdentity.feedKey($0) != own
                && held(PodcastIdentity.feedKey($0)) != false
        }
    }

    /// Stores the login. A sign-in the keychain did not take is said here,
    /// and the sheet stays open for another try: closed, the feed stayed
    /// without it and nobody knew until no episodes came.
    private func save() {
        if let refusal = PodcastFeedAuth.refusal(storing: feedKey, user: SourcePageWrite.typed(user), password: password) {
            saveError = refusal
            return
        }
        saveError = nil
        // A feed the account brought that waited for this login
        // gets its one fresh attempt (no-op for every other feed).
        PodcastSubscriptions.shared.retryAdoption(feedKey: feedKey)
        dismiss()
    }

    var body: some View {
        Form {
            Section {
                Text(show.title).font(.headline)
                // Never show the URL unmasked.
                ShownAddressText(show.feedURL)
                    .font(.caption).foregroundStyle(.secondary)
                    .textSelection(.disabled)
            }
            if PodcastFeedAddress.isTokenFeedURL(show.feedURL),
               GPodderVisibleSubscriptions.saysNeverSynced(premiumOptIn: AppStorageKeys.gpodderSyncsPremiumFeedsEnabled) {
                Section {
                    Label("Access is embedded in the address of the feed. This feed is never synced to a gpodder server.", systemImage: "key.horizontal")
                        .font(.caption)
                }
            }
            Section("Login") {
                TextField("Username", text: $user)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Password", text: $password)
                Button("Save") {
                    // A login for a public http address goes there only with
                    // the consent of its origin: the question first.
                    if CleartextConsent.feedAsksBeforeLogin(show.feedURL, user: SourcePageWrite.typed(user), password: password) {
                        loginQuestion = show.feedURL
                        return
                    }
                    save()
                }
                .cleartextFeedLoginQuestion(address: $loginQuestion) { allowed in
                    if allowed { save() } else { saveError = PodcastSourceView.loginNotSavedSentence }
                }
                .accessibilityIdentifier("premium-feed-save")
                .disabled(SourcePageWrite.typed(user).isEmpty && password.isEmpty)
                if let saveError {
                    Text(saveError)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("premium-feed-save-error")
                }
                // A sign-in that cannot be read now can still be removed.
                if PodcastFeedAuth.signInHeld(feedKey: feedKey) != false {
                    Button("Remove Login", role: .destructive) {
                        PodcastFeedAuth.set(feedKey: feedKey, user: "", password: "")
                        // The consent the question gave this feed's origin
                        // goes with the last login that needs it.
                        if !PodcastSubscriptions.holdsLogin(atOriginOf: show.feedURL) {
                            CleartextConsent.forgetOrigin(show.feedURL)
                        }
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle("Premium Feed")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { dismiss() }
            }
        }
        .onAppear {
            if let c = PodcastFeedAuth.credentials(feedKey: feedKey) {
                user = c.user
                password = c.password
            }
        }
    }
}
