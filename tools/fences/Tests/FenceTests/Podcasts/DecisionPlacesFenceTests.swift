// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Where a decision of the podcasts falls and who asks for it. The rules
    /// themselves run in `MaerTests`; here stands that every surface asks its
    /// rule, and that no other place decides past it. A rule with a file of
    /// its own holds its calls whole (`decisions`); what stands in the file
    /// that needs it is a passage with its count (`places`): one more or
    /// less is red.
    @Suite struct DecisionPlacesFenceTests {
        struct Place: Sendable {
            let name: String
            /// The call or the words, as they stand in the code without
            /// comment lines, every run of whitespace as one space.
            let form: String
            /// Only files below this path are asked.
            let below: String
            let stock: [String: Int]

            init(_ name: String, _ form: String, below: String = "Sources/", _ stock: [String: Int] = [:]) {
                self.name = name
                self.form = form
                self.below = below
                self.stock = stock
            }

            /// What breaks the stock in one file.
            func finding(in file: TreeFile) -> String? {
                guard file.path.hasPrefix(below) else { return nil }
                return StockDrift.total(file.squeezed.components(separatedBy: form).count - 1, stock: stock[file.path] ?? 0)
                    .map { "\(name): \($0)" }
            }
        }

        /// The rules that stand in a file of their own, each with its calls,
        /// whole.
        static let decisions: [OneDecision] = [
            // every picker of the show's sheet writes through the field
            OneDecision("field.choose(", in: "Sources/ViewModels/PodcastGeneralSettings.swift", askedIn: [
                "Sources/Views/Podcasts/PodcastShowSettingsSheet.swift": ["field.choose(raw, showId: showId)"],
            ]),
            // both surfaces warn of a whole archive by one rule
            OneDecision("PodcastGeneralSettings.warnsOfArchive(", in: "Sources/ViewModels/PodcastGeneralSettings.swift", askedIn: [
                "Sources/Views/Podcasts/PodcastGeneralSection.swift": ["PodcastGeneralSettings.warnsOfArchive(generals)"],
                "Sources/Views/Podcasts/PodcastShowSettingsSheet.swift": ["PodcastGeneralSettings.warnsOfArchive(own)"],
            ]),
            // the sheet says the state of the automatic download
            OneDecision("PodcastAutoDownload.stateLine(", in: "Sources/Views/Podcasts/PodcastHelpers.swift", askedIn: [
                "Sources/Views/Podcasts/PodcastShowSettingsSheet.swift": ["PodcastAutoDownload.stateLine(showId, format: format)"],
            ]),
            // the date of a line comes from the one rule
            OneDecision("EpisodeDateLine.text(", in: "Sources/Models/EpisodeDateLine.swift", askedIn: [
                "Sources/Views/Podcasts/PodcastComponents.swift": ["EpisodeDateLine.text(ms: info.lastUpdated)"],
                "Sources/Views/Podcasts/PodcastHelpers.swift": ["EpisodeDateLine.text(ms: item.addedAt)"],
            ]),
            // every date of an item goes through the one text
            OneDecision("relativeDateText(", in: "Sources/Views/Podcasts/PodcastHelpers.swift", askedIn: [
                "Sources/Views/CardStatusLine.swift": ["relativeDateText(item)"],
                "Sources/Views/Podcasts/PodcastComponents.swift": ["relativeDateText(item)"],
                "Sources/Views/Podcasts/PodcastEpisodeDetailView.swift": ["relativeDateText(item)"],
            ]),
            // the show page takes its rows from the rule
            OneDecision("EpisodeCollapse.shown(", in: "Sources/Models/EpisodeCollapse.swift", askedIn: [
                "Sources/Views/Podcasts/PodcastShowView.swift": ["EpisodeCollapse.shown(visibleItems, expanded: episodesExpanded, limit: episodeLimit, playingId: playerCoordinator.activeItem?.id)"],
            ]),
            // a long list has its button
            OneDecision("EpisodeCollapse.collapses(", in: "Sources/Models/EpisodeCollapse.swift", askedIn: [
                "Sources/Views/Podcasts/PodcastShowView.swift": ["EpisodeCollapse.collapses(count: visibleItems.count, limit: episodeLimit)"],
            ]),
            // the start computes only behind its gate
            OneDecision("HomeRecomputeGate.shouldCompute(", in: "Sources/Models/HomeRecomputeToken.swift", askedIn: [
                "Sources/Views/HomeView.swift": ["HomeRecomputeGate.shouldCompute(isActive: isActive, content: content, lastComputed: lastComputed, now: Date())"],
            ]),
            // the page takes the history of a show not followed by the rule
            OneDecision("PodcastSubscriptions.browsedHistory(", in: "Sources/Providers/PodcastSubscriptions.swift", askedIn: [
                "Sources/Views/Podcasts/PodcastShowView.swift": ["PodcastSubscriptions.browsedHistory(of: show)"],
            ]),
            // the whole history is loaded through one door
            OneDecision("loadFullHistory(", in: "Sources/Providers/PodcastSubscriptions.swift", askedIn: [
                "Sources/ViewModels/PlayerCoordinator.swift": ["loadFullHistory(showId: showId)"],
                "Sources/Views/Podcasts/PodcastShowView.swift": ["loadFullHistory(showId: show.id)"],
            ]),
            // a show met on the way is remembered at these places
            OneDecision("BrowsedEpisodes.shared.remember(", in: "Sources/Models/BrowsedEpisodes.swift", askedIn: [
                "Sources/Providers/CoListenedShows.swift": ["BrowsedEpisodes.shared.remember(show: fresh)"],
                "Sources/ViewModels/SharedLinkOpener.swift": ["BrowsedEpisodes.shared.remember(show: show)"],
                "Sources/Views/Podcasts/PodcastShowView.swift": [
                    "BrowsedEpisodes.shared.remember(show: history.show)",
                    "BrowsedEpisodes.shared.remember(show: parsed)",
                ],
            ]),
            // a new link goes through the store
            OneDecision("subs.replaceShowLink(", in: "Sources/Providers/PodcastSubscriptions.swift", askedIn: [
                "Sources/Views/Podcasts/PodcastShowView.swift": ["subs.replaceShowLink(showId: show.id, newURL: link)"],
            ]),
            // the show asks its feed again after a sign-in and after a consent
            OneDecision("subs.recheckAccess(", in: "Sources/Providers/PodcastSubscriptions.swift", askedIn: [
                "Sources/Views/Podcasts/PodcastShowView.swift": [
                    "subs.recheckAccess(showId: show.id)",
                    "subs.recheckAccess(showId: show.id)",
                ],
            ]),
            // the sheet of the sign-in asks the rule
            OneDecision("FeedRefusal.asksAgainAfterSignIn(", in: "Sources/Models/FeedRefusal.swift", askedIn: [
                "Sources/Views/Podcasts/PodcastShowView.swift": ["FeedRefusal.asksAgainAfterSignIn( momentBefore: signInMomentBefore, momentAfter: PodcastFeedAuth.moment(feedKey: PodcastIdentity.feedKey(show.feedURL)))"],
            ]),
            // every tile takes its lock from the index of the store
            OneDecision(".lock(feedURL:", in: "Sources/Providers/PodcastSubscriptions.swift", askedIn: [
                "Sources/Providers/ProviderSearch.swift": [".lock(feedURL: $0)"],
                "Sources/ViewModels/SearchDoor.swift": [".lock(feedURL: $0.feedURL)"],
                "Sources/Views/HomeView.swift": [
                    ".lock(feedURL: feedURL)",
                    #".lock(feedURL: PodcastShowSources.show(forEpisodeId: item.id)?.feedURL ?? "")"#,
                ],
                "Sources/Views/MixedMediaPage.swift": [#".lock(feedURL: PodcastShowSources.show(forEpisodeId: id)?.feedURL ?? "")"#],
                "Sources/Views/Podcasts/LatestEpisodesGrid.swift": [".lock(feedURL: $0)"],
                "Sources/Views/Podcasts/PodcastComponents.swift": [
                    ".lock(feedURL: feed)",
                    ".lock(feedURL: result.feedURL)",
                ],
                "Sources/Views/Podcasts/PodcastFolderViews.swift": [".lock(feedURL: info.show.feedURL)"],
                "Sources/Views/PodcastsView.swift": [
                    ".lock(feedURL: info.show.feedURL)",
                    ".lock(feedURL: info.show.feedURL)",
                    ".lock(feedURL: show.feedURL)",
                    ".lock(feedURL: show.feedURL)",
                    #".lock(feedURL: PodcastShowSources.show(forEpisodeId: item.id)?.feedURL ?? "")"#,
                    ".lock(feedURL: info.show.feedURL)",
                    ".lock(feedURL: info.show.feedURL)",
                ],
            ]),
            // a yes switches through the store
            OneDecision("subs.switchToFreeTwin(", in: "Sources/Providers/PodcastSubscriptions.swift", askedIn: [
                "Sources/Views/Podcasts/PodcastShowView.swift": ["subs.switchToFreeTwin(showId: show.id)"],
            ]),
            // what adding a feed stores is asked with the typed login
            OneDecision("FeedLoginOnAdd.toStore(", in: "Sources/Models/FeedLoginOnAdd.swift", askedIn: [
                "Sources/Views/PodcastSourceView.swift": ["FeedLoginOnAdd.toStore(user: SourcePageWrite.typed(feedUser), password: feedPassword, providerLogin: provider, typed: { (user: $0, password: $1) })"],
            ]),
            // both ways out of a failed add ask with what stood before
            OneDecision("FeedLoginOnAdd.undo(", in: "Sources/Models/FeedLoginOnAdd.swift", askedIn: [
                "Sources/Views/PodcastSourceView.swift": [
                    "FeedLoginOnAdd.undo(before: (user, password), beforeRead: true, wrote: wrote)",
                    "FeedLoginOnAdd.undo(before: nil, beforeRead: before != .unknown, wrote: wrote)",
                ],
            ]),
            // a login for an open address asks first
            OneDecision("CleartextConsent.feedAsksBeforeLogin(", in: "Sources/Models/CleartextConsent.swift", askedIn: [
                "Sources/Views/PodcastSourceView.swift": [
                    "CleartextConsent.feedAsksBeforeLogin(url, user: login.user, password: login.password)",
                    "CleartextConsent.feedAsksBeforeLogin(show.feedURL, user: SourcePageWrite.typed(user), password: password)",
                ],
                // a station's sign-in follows the rule of a feed's
                "Sources/Networking/StationAccess.swift": [
                    "CleartextConsent.feedAsksBeforeLogin(address, user: user, password: password)",
                ],
            ]),
            // a removed login takes its consent along
            OneDecision("CleartextConsent.forgetOrigin(", in: "Sources/Models/CleartextConsent.swift", askedIn: [
                "Sources/Views/PodcastSourceView.swift": ["CleartextConsent.forgetOrigin(show.feedURL)"],
            ]),
            // the question for an origin stands at these places
            OneDecision(".cleartextFeedLoginQuestion(", in: "Sources/Views/CleartextHint.swift", askedIn: [
                "Sources/Views/PodcastSourceView.swift": [
                    ".cleartextFeedLoginQuestion(address: $originQuestion)",
                    ".cleartextFeedLoginQuestion(address: $feedLoginQuestion)",
                    ".cleartextFeedLoginQuestion(address: $loginQuestion)",
                ],
                "Sources/Views/RadioSourceView.swift": [
                    ".cleartextFeedLoginQuestion(address: $loginQuestion, message: CleartextSendAnyway.stationSentence)",
                ],
                "Sources/Views/Podcasts/PodcastShowView.swift": [".cleartextFeedLoginQuestion(address: $consentAddress)"],
                "Sources/Views/PodcastsView.swift": [".cleartextFeedLoginQuestion(address: $consentAddress)"],
            ]),
            // the app writes the first start of the build
            OneDecision("CleartextConsent.noteBuildStart(", in: "Sources/Models/CleartextConsent.swift", askedIn: [
                "Sources/MaerApp.swift": ["CleartextConsent.noteBuildStart()"],
            ]),
            // the import says which feeds came without their login
            OneDecision("PinchflatMirror.withoutLoginSentence(", in: "Sources/Models/PinchflatMirror.swift", askedIn: [
                "Sources/Views/PodcastSourceView.swift": ["PinchflatMirror.withoutLoginSentence(PinchflatSync.lastWithoutLogin)"],
            ]),
            // the import hands its login only to the feeds of the rule
            OneDecision("PinchflatMirror.feedsTakingLogin(", in: "Sources/Models/PinchflatMirror.swift", askedIn: [
                "Sources/Networking/PinchflatClient.swift": ["PinchflatMirror.feedsTakingLogin(serverFeeds: serverFeeds, diff: diff)"],
            ]),
            // the page of the whole history stands under the directory's rule
            OneDecision("PodcastSubscriptions.mayAskDirectory(", in: "Sources/Providers/PodcastSubscriptions.swift", askedIn: [
                "Sources/Views/Podcasts/PodcastShowView.swift": ["PodcastSubscriptions.mayAskDirectory(for: show.feedURL)"],
            ]),
            // the page asks how the sealed logins stand
            OneDecision("FeedAuthStanding.standing(", in: "Sources/Models/FeedAuthStanding.swift", askedIn: [
                "Sources/Views/MaerSyncSettingsView.swift": ["FeedAuthStanding.standing(syncAcrossDevices: syncAcrossDevices, hasService: signedIn, block: feedAuth.block, sealedFeedsNeedPassword: feedAuth.sealedFeedsNeedPassword)"],
            ]),
            // the page asks what to say about them
            OneDecision("FeedAuthStanding.notice(", in: "Sources/Models/FeedAuthStanding.swift", askedIn: [
                "Sources/Views/MaerSyncSettingsView.swift": ["FeedAuthStanding.notice(addressIsSecure: FeedAuthStanding.addressIsSecure(serverURL), standing: standing)"],
            ]),
            // a sign-in is stored through its one door
            OneDecision("MaerSyncSignIn.store(", in: "Sources/Networking/MaerSyncSignIn.swift", askedIn: [
                "Sources/Views/MaerSyncSettingsView.swift": ["MaerSyncSignIn.store(access, owner: account, feed: feed)"],
            ]),
            // all unheard is the rule's answer
            OneDecision("PodcastFolderPlay.allUnheard(", in: "Sources/Models/PodcastFolderSettings.swift", askedIn: [
                "Sources/Providers/RoutinePlayback.swift": ["PodcastFolderPlay.allUnheard(perShow, online: online)"],
            ]),
            // the folder's line follows its setting
            OneDecision("PodcastFolderPlay.line(", in: "Sources/Models/PodcastFolderSettings.swift", askedIn: [
                "Sources/Views/Podcasts/PodcastFolderViews.swift": ["PodcastFolderPlay.line(for: settings.start)"],
            ]),
            // the shows of a folder are ordered by the rule
            OneDecision("PodcastFolderOrder.sorted(", in: "Sources/Models/PodcastFolderSettings.swift", askedIn: [
                "Sources/Views/Podcasts/PodcastFolderViews.swift": ["PodcastFolderOrder.sorted(RecentShowInfo.inFolder(sections.recentShows, entries: entries), by: settings.order, key: { PodcastIdentity.feedKey($0.show.feedURL) }, title: { $0.show.title }, newest: { $0.lastUpdated })"],
            ]),
            // the folders are sorted by the rule
            OneDecision("PodcastFolderSort.sorted(", in: "Sources/Models/PodcastFolderSettings.swift", askedIn: [
                "Sources/Views/Podcasts/PodcastFolderViews.swift": [#"PodcastFolderSort.sorted(folders, by: option, name: \.name, newest: { $0.itemIds.compactMap(PodcastFolder.feedKey(of:)).compactMap { newest[$0] }.max() ?? 0 }, unplayed: { $0.itemIds.compactMap(PodcastFolder.feedKey(of:)).reduce(0) { $0 + (unplayed[$1] ?? 0) } })"#],
            ]),
            // the sheet of a folder writes its settings
            OneDecision("PodcastFolderSettings.write(", in: "Sources/Models/PodcastFolderSettings.swift", askedIn: [
                "Sources/Views/Podcasts/AddShowToFolderSheet.swift": ["PodcastFolderSettings.write(settings, folderId: folder.id)"],
            ]),
        ]

        static let places: [Place] = [
            // The settings of a show and the automatic download.
            Place("the speed is compared with the stored speed",
                  ".onChange(of: rate) { _, new in Self.writeChange(new, stored: AppStorageKeys.float(AppStorageKeys.podcastShowRate(showId)))",
                  ["Sources/Views/Podcasts/PodcastShowSettingsSheet.swift": 1]),
            Place("the notifications are compared with the stored choice",
                  ".onChange(of: notify) { _, on in Self.writeChange(on, stored: AppStorageKeys.podcastNotifyEnabled(showId))",
                  ["Sources/Views/Podcasts/PodcastShowSettingsSheet.swift": 1]),
            Place("the fields with an own value are not written when the sheet is filled",
                  ".onChange(of: own", below: "Sources/Views/Podcasts/PodcastShowSettingsSheet.swift"),
            Place("the automatic run judges by the shared judgement",
                  "playState ?? { podcastPlayState(for: $0, defaults: defaults) }",
                  ["Sources/Views/Podcasts/PodcastHelpers.swift": 1]),
            Place("both surfaces say the one warning",
                  "PodcastGeneralSettings.archiveWarning",
                  ["Sources/Views/Podcasts/PodcastGeneralSection.swift": 1,
                   "Sources/Views/Podcasts/PodcastShowSettingsSheet.swift": 1]),
            // The date and the rows of an episode.
            Place("a long list has its button",
                  "ShowMoreRow(expanded: $episodesExpanded",
                  ["Sources/Views/Podcasts/PodcastShowView.swift": 1]),
            Place("the button names the count",
                  #"String(localized: "Show All (\(visibleItems.count))")"#,
                  ["Sources/Views/Podcasts/PodcastShowView.swift": 1]),
            Place("a list of heard episodes says so",
                  #"Text("All \(sortedItems.count) episodes are played.")"#,
                  ["Sources/Views/Podcasts/PodcastShowView.swift": 1]),
            Place("a list of heard episodes has its way back",
                  #"Button("Show all episodes") { setUnplayedOnly(false) }"#,
                  ["Sources/Views/Podcasts/PodcastShowView.swift": 1]),
            Place("the similar shows stand on the page of a feed",
                  #"if let shown = liveShow, !isServerShow { SimilarShowsSection(show: shown, subscribed: Set(subs.shows.map(\.feedURL)))"#,
                  ["Sources/Views/Podcasts/PodcastShowView.swift": 1]),
            Place("a server's show lists what it can load, a feed its history, wherever the page can fetch more",
                  "if caps.fetchesMoreEpisodes { Group { if isServerShow { availableSection } else { historySection } }",
                  ["Sources/Views/Podcasts/PodcastShowView.swift": 1]),
            Place("a history that arrived answers its count",
                  "return history.added",
                  ["Sources/Views/Podcasts/PodcastShowView.swift": 1]),
            Place("the history section goes by the answer of the load",
                  "switch await loadHistory(show) {",
                  ["Sources/Views/Podcasts/PodcastShowView.swift": 1]),
            // What a row and the start read.
            Place("the start waits by the gate's key",
                  "HomeRecomputeGate.taskKey(isActive: isActive, content: recomputeToken)",
                  ["Sources/Views/HomeView.swift": 1]),
            Place("the followed feeds are read once per run",
                  "ownedFeedKeys()",
                  ["Sources/Providers/CoListenedShows.swift": 1,
                   "Sources/ViewModels/SharedRows.swift": 1]),
            Place("the feeds of the episodes are read once per run",
                  "episodeFeeds()",
                  ["Sources/Providers/PodcastSubscriptions.swift": 1,
                   "Sources/ViewModels/SharedRows.swift": 1]),
            // A feed that refuses.
            Place("the show has one notice for a refusal",
                  #"ShowAccessRefusedBanner( refusals: subs.refusalCount(show), isPremium: subs.isPremium(feedURL: show.feedURL), remedy: ShowAccessRemedy.of( tokenAddress: PodcastFeedAddress.isTokenFeedURL(show.feedURL), credentials: .of(PodcastFeedAuth.access(feedKey: PodcastIdentity.feedKey(show.feedURL)))), onNewLink: { newLinkText = ""; askingNewLink = true }, onSignIn: { signInMomentBefore = PodcastFeedAuth.moment(feedKey: PodcastIdentity.feedKey(show.feedURL)) signInShow = show }, freeTwin: subs.freeTwinOffer(show), onSwitch: { Task { if await subs.switchToFreeTwin(showId: show.id) { dismiss() } else { freeTwinFailed = true } } }, onDecline: { subs.declineFreeTwin(show) })"#,
                  ["Sources/Views/Podcasts/PodcastShowView.swift": 1]),
            Place("the show asks whether its feed refuses",
                  "subs.isAccessRefused(show)",
                  ["Sources/Views/Podcasts/PodcastShowView.swift": 1]),
            Place("a refresh counts its answer",
                  "if let outcome { noteRefusal(show, outcome) }",
                  ["Sources/Providers/PodcastSubscriptions.swift": 1]),
            Place("the merge is computed once for the refresh and its line",
                  "Self.mergedRefresh(current: shows, fetched: fetched)",
                  ["Sources/Providers/PodcastSubscriptions.swift": 1]),
            Place("the line of a refresh names status and merge",
                  #"status=\(status) merged=\(merged)"#,
                  ["Sources/Providers/PodcastSubscriptions.swift": 1]),
            Place("the page says a merge in its sentence",
                  "case .merged: newLinkMerged = PodcastSubscriptions.mergedSentence",
                  ["Sources/Views/Podcasts/PodcastShowView.swift": 1]),
            Place("the merge is said in the one alert",
                  ".sentenceAlert($newLinkMerged)",
                  ["Sources/Views/Podcasts/PodcastShowView.swift": 1]),
            Place("every place that asks for a link uses the same words",
                  #""Enter new link""#,
                  ["Sources/Views/Podcasts/NotFollowedRow.swift": 1,
                   "Sources/Views/Podcasts/PodcastShowView.swift": 1,
                   "Sources/Views/Podcasts/ShowAccessRefusedBanner.swift": 1,
                   "Sources/Views/PodcastsView.swift": 1]),
            Place("the shows not followed have one row",
                  #"NotFollowedRow( feedKey: entry.key, entry: entry.value, onNewLink: { newLinkText = "" newLinkTarget = entry.key }, onSignIn: { signInTarget = PodcastSubscriptions.placeholderShow(feedKey: entry.key, feedURL: entry.value.feedURL) }, onRetry: { subs.retryAdoption(feedKey: entry.key) }, onDismiss: { subs.removeNotFollowed(feedKey: entry.key) }, onAllow: { consentKey = entry.key; consentAddress = entry.value.feedURL })"#,
                  ["Sources/Views/PodcastsView.swift": 1]),
            Place("the buttons stand below the text at large type",
                  "if dynamicTypeSize.isAccessibilitySize {", below: "Sources/Views/Podcasts/",
                  ["Sources/Views/Podcasts/NotFollowedRow.swift": 1,
                   "Sources/Views/Podcasts/ShowAccessRefusedBanner.swift": 1]),
            Place("both tiles carry their lock on the cover",
                  "StandardCoverMarks(lock: lock,",
                  ["Sources/Views/Podcasts/PodcastComponents.swift": 2]),
            Place("the lists tell when an access arrived",
                  "forName: FeedAdoptionPending.accessArrived",
                  ["Sources/Providers/PodcastSubscriptions.swift": 1]),
            // The free twin of a paid show.
            Place("the notice offers the twin",
                  "freeTwin: subs.freeTwinOffer(show)",
                  ["Sources/Views/Podcasts/PodcastShowView.swift": 1]),
            Place("a no is kept through the store",
                  "subs.declineFreeTwin(show)",
                  ["Sources/Views/Podcasts/PodcastShowView.swift": 1]),
            Place("the notice has its yes",
                  "show-access-free-twin-switch",
                  ["Sources/Views/Podcasts/ShowAccessRefusedBanner.swift": 1]),
            Place("the notice has its no",
                  "show-access-free-twin-no",
                  ["Sources/Views/Podcasts/ShowAccessRefusedBanner.swift": 1]),
            Place("one follow is allowed past the twin, the switch",
                  "allowingFreeTwinOf",
                  ["Sources/Providers/PodcastSubscriptions.swift": 2]),
            Place("a free address is remembered where it is seen",
                  "rememberFreeTwin(",
                  ["Sources/Providers/PodcastSubscriptions.swift": 3]),
            Place("a paid feed remembers the free address it takes over",
                  "rememberFreeTwin(show.feedURL, forPremium: premium.id)",
                  ["Sources/Providers/PodcastSubscriptions.swift": 1]),
            Place("a free twin found is remembered for its paid feed",
                  "rememberFreeTwin(free.feedURL, forPremium: premium.id)",
                  ["Sources/Providers/PodcastSubscriptions.swift": 1]),
            Place("the history of a show, followed or not, is loaded only while the directory is on",
                  "guard AppStorageKeys.podcastIndexActive else {",
                  ["Sources/Providers/PodcastSubscriptions.swift": 2]),
            Place("the feed of an episode is read from the table",
                  "EpisodeFeedLookup(subscribed: feedIndex,",
                  ["Sources/Providers/PodcastSubscriptions.swift": 1]),
            Place("the table of the feeds is built in one place",
                  "EpisodeFeedLookup.index(",
                  ["Sources/Providers/PodcastSubscriptions.swift": 1]),
            Place("an adoption names its outcome",
                  #"ok=\(ok) outcome=\(outcome, privacy: .public)"#,
                  ["Sources/Providers/PodcastSubscriptions.swift": 1]),
            Place("a skipped adoption names its reason",
                  #"not followed reason=\(reason, privacy: .public)"#,
                  ["Sources/Providers/PodcastSubscriptions.swift": 1]),
            // The login of a feed.
            Place("adding a feed stores what the rule gives",
                  "if let login = FeedLoginOnAdd.toStore(",
                  ["Sources/Views/PodcastSourceView.swift": 1]),
            Place("the login the rule gives is the one stored",
                  "PodcastFeedAuth.set(feedKey: feedKey, user: login.user, password: login.password)",
                  ["Sources/Views/PodcastSourceView.swift": 1]),
            Place("both readers of a login's making join its twins",
                  "CleartextConsent.Made.merged(",
                  ["Sources/Networking/PodcastFeedAuth.swift": 2]),
            Place("a failed add takes its login back by the rule",
                  "undo = FeedLoginOnAdd.undo(",
                  ["Sources/Views/PodcastSourceView.swift": 2]),
            Place("a no says that the login was not saved",
                  "The login was not saved: this feed is reached without encryption.",
                  ["Sources/Views/PodcastSourceView.swift": 1]),
            Place("a show that waits for the consent says so",
                  "ShowAwaitsConsentNotice(onAllow: { consentAddress = show.feedURL })",
                  ["Sources/Views/Podcasts/PodcastShowView.swift": 1]),
            Place("the show asks whether it waits for the consent",
                  "subs.awaitsConsent(show)",
                  ["Sources/Views/Podcasts/PodcastShowView.swift": 1]),
            Place("a show whose server sends its feed on without encryption says so",
                  "if mode == .subscribed, let show = storedShow, subs.leadsToHTTP(show) { ShowLeadsToHTTPNotice()",
                  ["Sources/Views/Podcasts/PodcastShowView.swift": 1]),
            Place("a feed not followed for the consent has its way to the question",
                  "case .consent",
                  ["Sources/Models/FeedAdoptionPending.swift": 1,
                   "Sources/Views/Podcasts/NotFollowedRow.swift": 1]),
            Place("the step runs at the load, the unlock and through its one body",
                  "seedFeedConsents()",
                  ["Sources/Providers/PodcastSubscriptions.swift": 3]),
            Place("the import plans the login by the consent of each origin",
                  "PinchflatMirror.loginPlan(feeds: taking) { CleartextConsent.feedLoginMayGo($0) }",
                  ["Sources/Networking/PinchflatClient.swift": 1]),
            Place("the import asks once per origin",
                  "for origin in plan.asks where await asking(origin)",
                  ["Sources/Networking/PinchflatClient.swift": 1]),
            Place("a mirror the person starts puts the question",
                  "PinchflatSync.mirror(asking: askOrigin)",
                  ["Sources/Views/PodcastSourceView.swift": 1]),
            Place("the mirror after a press on the form puts the question it was handed",
                  "PinchflatSync.mirror(asking: asking)",
                  ["Sources/ViewModels/PinchflatConnect.swift": 1]),
            Place("the login of the import stays with its host",
                  "SignInReach.mayCarry(own: PinchflatClient.serverURL, target: $0)",
                  ["Sources/Networking/PinchflatClient.swift": 1]),
            Place("a stream asks with the address of its feed",
                  "feed: feedAddress(ofItemId: itemId), to: url)",
                  ["Sources/Providers/RSSProvider.swift": 1]),
            // The page of the sync service.
            Place("the runner is told what the session has listed",
                  "listed: session.feedAuthListed)",
                  ["Sources/Networking/FeedAuthSync.swift": 1]),
            Place("the runner tells an arrival where the app listens",
                  "var center: NotificationCenter = .default",
                  ["Sources/Networking/FeedAuthSync.swift": 1]),
            Place("a held round names the reason of the plan",
                  "let reason = plan.hold?.logReason",
                  ["Sources/Networking/FeedAuthSync.swift": 1]),
            Place("the page reads the session again after its own changes",
                  "refreshFromSession()",
                  ["Sources/Views/MaerSyncSettingsView.swift": 6]),
            Place("the page takes over the refusal",
                  "refusal = MaerSyncCarriers.session.lastRefusal",
                  ["Sources/Views/MaerSyncSettingsView.swift": 2]),
            Place("the page takes over the refused token",
                  "tokenRefused = MaerSyncCarriers.session.unauthorized",
                  ["Sources/Views/MaerSyncSettingsView.swift": 1]),
            Place("a key change stands only at its address",
                  "keyChange.stands(forAddress: address)",
                  ["Sources/Views/MaerSyncSettingsView.swift": 1]),
            Place("the page observes the runner of the sealed logins",
                  "@ObservedObject private var feedAuth = FeedAuthSync.shared",
                  ["Sources/Views/MaerSyncSettingsView.swift": 1]),
            Place("the password moves while a new one is set",
                  #"if !settingNewPassword { CredentialField.secret("Password", text: $secret, id: "maer-sync-password") }"#,
                  ["Sources/Views/MaerSyncSettingsView.swift": 1]),
            Place("one value has one field",
                  "text: $secret", below: "Sources/Views/MaerSyncSettingsView.swift",
                  ["Sources/Views/MaerSyncSettingsView.swift": 2]),
            Place("the page has nothing to copy",
                  "UIPasteboard", below: "Sources/Views/MaerSyncSettingsView.swift"),
            Place("no view touches the code of a device",
                  "DeviceLinkCode", below: "Sources/Views/"),
            Place("the price is said beforehand",
                  "travel sealed with a key that comes from your account password, which the service never sees.",
                  ["Sources/Views/MaerSyncSettingsView.swift": 1]),
            Place("the loss is said beforehand",
                  "If the password is forgotten and no device holds the credentials any more, they are gone.",
                  ["Sources/Views/MaerSyncSettingsView.swift": 1]),
            Place("every credential field goes through the one wrapper",
                  "TitledCredential(title: title) { large in",
                  ["Sources/Views/CredentialFields.swift": 3]),
            Place("a field without a placeholder keeps its name for VoiceOver",
                  #"prompt: Text(verbatim: "")) { Text(title) }"#,
                  ["Sources/Views/CredentialFields.swift": 3]),
            Place("the symbol of a tab changes its colour without an animation",
                  ".transaction { $0.animation = nil }",
                  ["Sources/Views/MediaTabBar.swift": 1]),
            // Folders and marks.
            Place("the start of a folder asks its setting",
                  "PodcastFolderSettings.read(folderId: list.id).start == .allUnheard",
                  ["Sources/Providers/RoutinePlayback.swift": 1]),
            Place("the page reads the settings when the sheet closes",
                  "onDismiss: { settings = PodcastFolderSettings.read(folderId: folderId) }",
                  ["Sources/Views/Podcasts/PodcastFolderViews.swift": 1]),
            Place("the page reads the settings when choices arrive",
                  ".userChoicesAdopted)) { _ in settings = PodcastFolderSettings.read(folderId: folderId) }",
                  ["Sources/Views/Podcasts/PodcastFolderViews.swift": 1]),
            Place("the shows of a folder follow its order",
                  "by: settings.order,",
                  ["Sources/Views/Podcasts/PodcastFolderViews.swift": 1]),
            Place("the page of all folders shares the sort of the row",
                  "PodcastFolderRow.ordered(all, by: sort, newest: newest, unplayed: unplayed)",
                  ["Sources/Views/Podcasts/PodcastFolderViews.swift": 1]),
            Place("the podcast lists carry the one control of a sort",
                  "SectionSortControl(activeLabel: SortIndicator.summary([ SortIndicator.part(sort.label, ifNot: sort == .zuletztAktualisiert), ]))",
                  ["Sources/Views/Podcasts/PodcastFolderViews.swift": 1]),
            Place("the tile counts only when asked",
                  "PodcastFolderSettings.read(folderId: folder.id).showsCount",
                  ["Sources/Views/Podcasts/PodcastFolderViews.swift": 1]),
            Place("a mass of clears writes each list once",
                  "ForeignMarks.clearingTogether {",
                  ["Sources/Networking/PodcastCloudSync.swift": 1,
                   "Sources/Views/Podcasts/PodcastShowView.swift": 1])
        ]

        /// The places held file by file, each torn by a file that has the
        /// form once too often and by its own files without it.
        private func hold(_ places: [Place]) throws {
            let files = try Tree.shared.sources()
            let missing = Set(places.flatMap(\.stock.keys)).subtracting(files.map(\.path))
            #expect(missing.isEmpty, "a file of the stock is not in the tree: \(missing.sorted())")
            for place in places {
                let planted = TreeFile(path: place.below.hasSuffix(".swift") ? place.below : place.below + "Planted.swift", text: place.form)
                let emptied = place.stock.keys.sorted().map { TreeFile(path: $0, text: "") }
                for offender in [planted] + emptied where place.finding(in: offender) == nil {
                    Issue.record("\(place.name): the offender in \(offender.path) passes")
                }
            }
            Fence.eachFile(files, offenders: places.map {
                TreeFile(path: $0.below.hasSuffix(".swift") ? $0.below : $0.below + "Planted.swift", text: $0.form)
            }) { file in places.compactMap { $0.finding(in: file) } }
        }

        @Test("a rule of the podcasts is asked at its places, each with the arguments it needs", arguments: decisions)
        func everyRuleIsAskedWhole(_ decision: OneDecision) throws {
            try Fence.decision(decision, in: Tree.shared.sources())
        }

        @Test("what a surface of the podcasts shows and does stands at its places")
        func everyDecisionHasItsPlaces() throws {
            try hold(Self.places)
        }

        @Test("the note of an own download is written in one place, behind the answer of the download")
        func theNoteHasOnePlace() throws {
            try hold([Place("the note of an own download", "ownedByAutomation.insert(",
                            ["Sources/Views/Podcasts/PodcastHelpers.swift": 1])])
        }

        @Test("the half minute that makes an episode begun is read in one file")
        func theHalfMinuteHasOnePlace() throws {
            try Fence.wholeSet(Tree.shared.sources(), offenders: [
                TreeFile(path: "Sources/Views/Planted.swift", text: "let begun = heard >= PodcastAutoDownloadRules.startedAtLeast"),
            ]) { files in
                let readers = files.filter { $0.code.contains("startedAtLeast") }.map(\.path)
                return readers == ["Sources/Models/PodcastAutoDownloadRules.swift"] ? [] : ["the half minute is read in \(readers)"]
            }
        }

        /// Two passages of one file, the first before the second, both
        /// behind `after`.
        struct Order: Sendable {
            let name: String
            let path: String
            let after: String
            let first: String
            let then: String
        }

        static let orders: [Order] = [
            Order(name: "the similar shows stand below the episodes", path: "Sources/Views/Podcasts/PodcastShowView.swift",
                  after: "struct PodcastShowView", first: "EpisodeCollapse.shown(", then: "SimilarShowsSection(show:"),
            Order(name: "the sheet of the sign-in asks the rule before the feed", path: "Sources/Views/Podcasts/PodcastShowView.swift",
                  after: ".sheet(item: $signInShow, onDismiss: {", first: "FeedRefusal.asksAgainAfterSignIn(", then: "subs.recheckAccess(showId:"),
            Order(name: "the mark of the queue falls before its first way out", path: "Sources/ViewModels/PlayerViewModel.swift",
                  after: "private func buildQueue(startingAtTrackIndex", first: "queueWaitedForSignIn = false", then: "guard "),
            Order(name: "the directory is asked behind the rule", path: "Sources/Providers/PodcastSubscriptions.swift",
                  after: "static func historyAdditions(", first: "guard !staysHome(show.feedURL, defaults: defaults, ownHosts: ownHosts) else {",
                  then: "try await ask(show.feedURL)"),
            Order(name: "the password in force stands before the new one", path: "Sources/Views/MaerSyncSettingsView.swift",
                  after: "private var newPasswordSection: some View {", first: "CredentialField.secret(\"Password in force\"",
                  then: "CredentialField.secret(\"New password\""),
            Order(name: "a sign-in is stored before the page reads the session", path: "Sources/Views/MaerSyncSettingsView.swift",
                  after: "case .signedIn(let access, let account, let feed):", first: "MaerSyncSignIn.store(", then: "refreshFromSession()"),
        ]

        static func finding(_ order: Order, in text: String) -> String? {
            guard let after = text.range(of: order.after),
                  let first = text.range(of: order.first, range: after.upperBound..<text.endIndex),
                  let then = text.range(of: order.then, range: after.upperBound..<text.endIndex) else {
                return "\(order.name): a passage is missing"
            }
            return first.lowerBound < then.lowerBound ? nil : "\(order.name): the order is turned"
        }

        @Test("where one step has to come before the other, it does")
        func whatComesFirstComesFirst() throws {
            for order in Self.orders {
                let file = try Tree.shared.file(order.path)
                // The same file with the second passage before the first.
                let turned = file.squeezed.replacingOccurrences(of: order.after, with: order.after + " " + order.then + " ")
                Fence.eachFile([file], offenders: [TreeFile(path: order.path, text: turned)]) { file in
                    Self.finding(order, in: file.squeezed).map { ["\(order.name): \($0)"] } ?? []
                }
            }
        }
    }
}
