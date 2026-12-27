// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The decisions of podcasts, feeds, imports and gpodder that fall in one
    /// function: who asks it, with what, and the form in which a place would
    /// decide by itself. What the function answers is run in `MaerTests`;
    /// here stands only that the places ask it, each call whole.
    @Suite struct PodcastDecisionFenceTests {
        static let decisions: [String: OneDecision] = [
            "the conflict page asks what applying does next": OneDecision(
                "sync.applyStep(", in: "Sources/Networking/GPodderSync.swift",
                askedIn: ["Sources/Views/GPodderConflictResolutionView.swift": ["sync.applyStep(keep: { keep })"]],
                // The page may not judge a state it loaded before.
                beside: [(#"GPodderSync\.applyStep\(on:"#, "GPodderSync.applyStep(on: .ready(snapshot), keep: keep)")]),
            "a conflict's choices": OneDecision(
                "GPodderConflictResolution.choices(", in: "Sources/Networking/GPodderConflictResolution.swift",
                askedIn: ["Sources/Networking/GPodderSync.swift": [
                    "GPodderConflictResolution.choices(keep: keep, local: s.localNorms, server: s.serverNorms)",
                ]]),
            "where gpodder offers to disconnect": OneDecision(
                "GPodderSync.storedDisconnectPlace(", in: "Sources/Networking/GPodderSync.swift",
                askedIn: ["Sources/Views/GPodderSettingsView.swift": ["GPodderSync.storedDisconnectPlace(rest: rest)"]]),
            "whether an episode action may carry its address": OneDecision(
                "GPodderVisibleSubscriptions.mayCarryActions(", in: "Sources/Networking/GPodderVisibleSubscriptions.swift",
                askedIn: ["Sources/Networking/GPodderSync.swift": [
                    "GPodderVisibleSubscriptions.mayCarryActions(feedURL: found.show.feedURL, premiumOptIn: AppStorageKeys.gpodderSyncsPremiumFeedsEnabled)",
                    "GPodderVisibleSubscriptions.mayCarryActions(feedURL: show.feedURL, premiumOptIn: premiumOptIn, reason: whyHome)",
                ]]),
            "whether an audio address may go to gpodder": OneDecision(
                "GPodderVisibleSubscriptions.holdsBack(", in: "Sources/Networking/GPodderVisibleSubscriptions.swift",
                askedIn: ["Sources/Networking/GPodderSync.swift": [
                    "GPodderVisibleSubscriptions.holdsBack(found.episode.audioURL, premiumOptIn: AppStorageKeys.gpodderSyncsPremiumFeedsEnabled)",
                    "GPodderVisibleSubscriptions.holdsBack(c.audioURL, premiumOptIn: premiumOptIn)",
                ]]),
            "whether the page says private feeds never leave": OneDecision(
                "GPodderVisibleSubscriptions.saysNeverSynced(", in: "Sources/Networking/GPodderVisibleSubscriptions.swift",
                askedIn: [
                    "Sources/Views/PodcastSourceView.swift": [
                        "GPodderVisibleSubscriptions.saysNeverSynced(premiumOptIn: AppStorageKeys.gpodderSyncsPremiumFeedsEnabled)",
                    ],
                    "Sources/Views/Podcasts/PremiumFeedsSection.swift": [
                        "GPodderVisibleSubscriptions.saysNeverSynced(premiumOptIn: AppStorageKeys.gpodderSyncsPremiumFeedsEnabled)",
                    ],
                ]),
            "the running time an episode action carries": OneDecision(
                "GPodderPushRules.total(", in: "Sources/Models/GPodderPushRules.swift",
                askedIn: ["Sources/Networking/GPodderSync.swift": ["GPodderPushRules.total(entry.duration)"]],
                beside: [(#"Int\(entry\.duration\)"#, "let total = Int(entry.duration)")]),
            "from when the next push of positions gathers": OneDecision(
                "GPodderPushRules.cursorAfterPush(", in: "Sources/Models/GPodderPushRules.swift",
                askedIn: ["Sources/Networking/GPodderSync.swift": ["GPodderPushRules.cursorAfterPush(gatheredAtSeconds: gatheredAt)"]]),
            "the running time taken from outside": OneDecision(
                "UsableDuration.of(", in: "Sources/Models/UsableDuration.swift",
                askedIn: ["Sources/Models/AntennaPodDatabase.swift": ["UsableDuration.of(duration)"],
                          "Sources/Providers/LocalLibrary.swift": ["UsableDuration.of(duration)", "UsableDuration.of(duration.seconds)"],
                          "Sources/Providers/PodcastImport.swift": ["UsableDuration.of(duration)"],
                          "Sources/Providers/PodcastSubscriptions.swift": ["UsableDuration.of(match.state.duration)"]]),
            "the shows of the statistics": OneDecision(
                "ListeningByClass.topShows(", in: "Sources/Models/ListeningByClass.swift",
                askedIn: ["Sources/Views/StatsView.swift": [
                    "ListeningByClass.topShows(seconds: stats.itemSeconds(matching: ItemNamespace.isPodcastEpisode), limit: Self.topLimit, atLeast: Double(Self.shortest), row: row)",
                ]]),
            "the sentence under the shows of the statistics": OneDecision(
                "ListeningByClass.showsFooter(", in: "Sources/Models/ListeningByClass.swift",
                askedIn: ["Sources/Views/StatsView.swift": ["ListeningByClass.showsFooter(itemsTravel: stats.itemsTravel)"]]),
            "whether an import names no followed show": OneDecision(
                "ForeignImportPreview.namesNoFollowedShow(", in: "Sources/Models/ForeignStateMatcher.swift",
                askedIn: ["Sources/Views/Podcasts/ForeignImportSheet.swift": [
                    "ForeignImportPreview.namesNoFollowedShow(feeds: feeds, inSource: inSource)",
                ]]),
            "how a picked file is read": OneDecision(
                "ForeignImportReading.read(", in: "Sources/Views/Podcasts/ForeignImportSheet.swift",
                askedIn: ["Sources/Views/NextStepsView.swift": ["ForeignImportReading.read(result, source: source)"],
                          "Sources/Views/PodcastSourceView.swift": ["ForeignImportReading.read(result, source: source)"]],
                beside: [(#"PodcastImport\.readLibrary\("#, "PodcastImport.readLibrary(source: source, at: url)")]),
            "whether a show can lie in a folder": OneDecision(
                "PodcastFolder.fileable(", in: "Sources/Models/PodcastFolder.swift",
                askedIn: ["Sources/Views/Podcasts/PodcastHelpers.swift": ["PodcastFolder.fileable(show)"],
                          "Sources/Views/Podcasts/PodcastShowView.swift": ["PodcastFolder.fileable(storedShow)"]],
                beside: [(#"isServerShow \? nil : storedShow"#, "show: isServerShow ? nil : storedShow")]),
            "whether an episode carries the mark for explicit content": OneDecision(
                "PodcastExplicit.marks(", in: "Sources/Models/PodcastExplicit.swift",
                askedIn: [
                    "Sources/Views/Podcasts/PodcastComponents.swift": [
                        "PodcastExplicit.marks(episode: $0.episode.explicit, show: $0.show.explicit)",
                    ],
                    "Sources/Views/Podcasts/PodcastEpisodeDetailView.swift": [
                        "PodcastExplicit.marks( episode: ep.explicit, show: subscribedShow?.explicit)",
                    ],
                    "Sources/Views/Podcasts/PodcastShowView.swift": ["PodcastExplicit.marks(show: s.explicit)"],
                ],
                beside: [(#"Text\("E"\)|\? "E" :"#, "Text(\"E\")")]),
            "the show a page stands for": OneDecision(
                "PodcastShowSources.stored(", in: "Sources/ViewModels/PodcastShowSources.swift",
                askedIn: ["Sources/Views/Podcasts/PodcastShowView.swift": [
                    "PodcastShowSources.stored(seed: seedShow, normalizedFeed: normalizedFeed, subscribed: subs.shows, absShows: absPodcast.shows)",
                ]]),
            "whether an episode plays": OneDecision(
                "PodcastSubscriptions.isPlayableEpisode(", in: "Sources/Providers/PodcastSubscriptions.swift",
                askedIn: ["Sources/Views/Podcasts/PodcastEpisodeDetailView.swift": [
                    "PodcastSubscriptions.isPlayableEpisode(itemId: item.id, episode: podcastEpisode)",
                ]]),
            "whether a channel is mirrored": OneDecision(
                "PodcastSubscriptions.shared.isMirrored(feedURL:", in: "Sources/Providers/PodcastSubscriptions.swift",
                askedIn: ["Sources/ViewModels/SearchDoor.swift": ["PodcastSubscriptions.shared.isMirrored(feedURL: feedURL)"],
                          "Sources/Views/PodcastSourceView.swift": ["PodcastSubscriptions.shared.isMirrored(feedURL: entry.feedURL)"]],
                beside: [(#"mirror\(\) > 0"#, "let back = await mirror() > 0")]),
            // Followed by hand it leaves the hidden list, and the mirror
            // writes no sign-in over the person's.
            "whether a channel is followed by hand": OneDecision(
                "subs.isFollowedByHand(", in: "Sources/Providers/PodcastSubscriptions.swift",
                askedIn: ["Sources/Networking/PinchflatClient.swift": ["subs.isFollowedByHand(feedURL: feedURL)"],
                          "Sources/Views/PodcastSourceView.swift": ["subs.isFollowedByHand(feedURL: entry.feedURL)"]]),
            "whether a hit of the search is mirrored": OneDecision(
                "SearchDoor.isMirrored(", in: "Sources/ViewModels/SearchDoor.swift",
                askedIn: ["Sources/Views/SearchScreen.swift": ["SearchDoor.isMirrored(feedURL: result.id)"]]),
            "the headline of a failed subscription": OneDecision(
                "SubscribeTap.failureTitle(", in: "Sources/Providers/SubscribeTap.swift",
                askedIn: [
                    "Sources/Views/PodcastSourceView.swift": ["SubscribeTap.failureTitle(alreadyHeld: subscribeErrorAlreadyHeld)"],
                    "Sources/Views/Podcasts/PodcastShowView.swift": ["SubscribeTap.failureTitle(alreadyHeld: true)"],
                    "Sources/Views/Podcasts/PodcastSubscribeNoticeHost.swift": [
                        "SubscribeTap.failureTitle(alreadyHeld: subs.tapFailureAlreadyHeld)",
                    ],
                ]),
            "the sentence for a feed kept apart": OneDecision(
                "PodcastSubscriptions.keptApartSentence(", in: "Sources/Providers/PodcastSubscriptions.swift",
                askedIn: [
                    "Sources/Providers/SubscribeTap.swift": [
                        "PodcastSubscriptions.keptApartSentence(title)", "PodcastSubscriptions.keptApartSentence(title)",
                    ],
                    "Sources/Views/Podcasts/PodcastShowView.swift": ["PodcastSubscriptions.keptApartSentence(title)"],
                ]),
            "what the page of a catalog title says of its feed": OneDecision(
                "localFeed.after(", in: "Sources/Providers/SubscribeTap.swift",
                askedIn: ["Sources/Views/CatalogDetailExtras.swift": ["localFeed.after(answer)"]]),
            "whether a private feed goes to the server": OneDecision(
                "AppStorageKeys.absPrivateFeeds(", in: "Sources/Models/AppStorageKeys.swift",
                askedIn: [
                    "Sources/Providers/ABSPodcastProvider.swift": [
                        #"AppStorageKeys.absPrivateFeeds(server: AppStorageKeys.string(AppStorageKeys.absSignedInServer) ?? "")"#,
                    ],
                    "Sources/Providers/FeedSubscribeWay.swift": [
                        #"AppStorageKeys.absPrivateFeeds(server: AppStorageKeys.string(AppStorageKeys.absSignedInServer) ?? "")"#,
                    ],
                    "Sources/Providers/PodcastSubscriptionSync.swift": [
                        #"AppStorageKeys.absPrivateFeeds(server: AppStorageKeys.string(AppStorageKeys.absSignedInServer) ?? "")"#,
                    ],
                    "Sources/Views/PodcastSourceView.swift": ["AppStorageKeys.absPrivateFeeds(server: Self.absServer)"],
                ]),
            "why a feed stays on this device": OneDecision(
                "PodcastSubscriptions.homeReason(", in: "Sources/Providers/PodcastSubscriptions.swift",
                askedIn: [
                    "Sources/Providers/FeedSubscribeWay.swift": ["PodcastSubscriptions.homeReason(feedURL)"],
                    "Sources/Networking/GPodderVisibleSubscriptions.swift": [
                        "PodcastSubscriptions.homeReason($0, ownHosts: ownHosts)", "PodcastSubscriptions.homeReason($0)",
                    ],
                    "Sources/Providers/PodcastSubscriptionSync.swift": ["PodcastSubscriptions.homeReason($0)"],
                ]),
            "the moment a login had": OneDecision(
                "PodcastFeedAuth.moment(", in: "Sources/Networking/PodcastFeedAuth.swift",
                askedIn: [
                    "Sources/Views/PodcastSourceView.swift": ["PodcastFeedAuth.moment(feedKey: feedKey)"],
                    "Sources/Views/Podcasts/PodcastShowView.swift": [
                        "PodcastFeedAuth.moment(feedKey: PodcastIdentity.feedKey(show.feedURL))",
                        "PodcastFeedAuth.moment(feedKey: PodcastIdentity.feedKey(show.feedURL))",
                    ],
                ]),
            "how a login is put back": OneDecision(
                "PodcastFeedAuth.putBack(", in: "Sources/Networking/PodcastFeedAuth.swift",
                askedIn: ["Sources/Views/PodcastSourceView.swift": [
                    "PodcastFeedAuth.putBack(feedKey: feedKey, user: login.user, password: login.password, momentMs: momentBefore, defaults: .standard)",
                ]]),
            "the server's episode of a feed's episode": OneDecision(
                "ABSPodcastProvider.serverEpisodeId(", in: "Sources/Providers/ABSPodcastProvider.swift",
                askedIn: ["Sources/Networking/PodcastServerSave.swift": [
                    "ABSPodcastProvider.serverEpisodeId(in: abs.episodes(ofShow: info.showId), title: info.feed.title, publishedAt: info.feed.publishedAt, before: before)",
                ]],
                beside: [(#"abs\.serverEpisodeId\(showId:"#, "abs.serverEpisodeId(showId: id, title: title)")]),
            "whether an adoption touches a show": OneDecision(
                "PodcastShowPreferences.adoptionTouches(", in: "Sources/Models/PodcastShowMode.swift",
                askedIn: [
                    "Sources/Views/Podcasts/PodcastShowSettingsSheet.swift": [
                        "PodcastShowPreferences.adoptionTouches(PodcastShowPreferences.adoptedKeys(note.userInfo), showId: show.id)",
                        "PodcastShowPreferences.adoptionTouches(PodcastShowPreferences.adoptedKeys(note.userInfo), showId: showId)",
                    ],
                    "Sources/Views/Podcasts/PodcastShowView.swift": [
                        "PodcastShowPreferences.adoptionTouches(PodcastShowPreferences.adoptedKeys(note.userInfo), showId: preferencesId)",
                    ],
                ]),
            "how the choices of a show are read": OneDecision(
                "PodcastShowPreferences.load(", in: "Sources/Models/PodcastShowMode.swift",
                askedIn: [
                    "Sources/ViewModels/SharedRows.swift": [
                        "PodcastShowPreferences.load(showId: show.id, mode: PodcastEpisodeOrder.mode(of: show), defaults: defaults)",
                    ],
                    "Sources/Views/Podcasts/PodcastShowSettingsSheet.swift": [
                        "PodcastShowPreferences.load(showId: show.id, mode: .subscribed)",
                        "PodcastShowPreferences.load(showId: show.id, mode: .subscribed)",
                    ],
                    "Sources/Views/Podcasts/PodcastShowView.swift": ["PodcastShowPreferences.load(showId: preferencesId, mode: mode)"],
                ],
                // `save` keeps a choice on this device; a page says it to the
                // other devices through `store`.
                beside: [(#"\.save\(showId:"#, "preferences.save(showId: id, mode: mode)")]),
            "how the cover of an episode is picked": OneDecision(
                "PodcastCover.source(", in: "Sources/Models/PodcastCover.swift",
                askedIn: [
                    "Sources/Models/BrowsedEpisodes.swift": [
                        "PodcastCover.source(episodeImage: found.episode.imageURL, showArtwork: found.show.artworkURL)",
                    ],
                    "Sources/Providers/RSSProvider.swift": [
                        "PodcastCover.source(episodeImage: found.episode.imageURL, showArtwork: found.show.artworkURL)",
                    ],
                ],
                beside: [(#"imageURL \?\? "#, "coverURL: episode.imageURL ?? show.artworkURL")]),
            "whether an address of a cover is one": OneDecision(
                "PodcastCover.present(", in: "Sources/Models/PodcastCover.swift",
                askedIn: ["Sources/Providers/PodcastSubscriptions.swift": ["PodcastCover.present(pi.image)"]],
                beside: [(#"imageURL: pi\.image"#, "imageURL: pi.image")]),
            "the paid shows of the tab": OneDecision(
                "PremiumShows.pick(", in: "Sources/Models/TabRecomputeGate.swift",
                askedIn: ["Sources/Views/PodcastsView.swift": [
                    "PremiumShows.pick(allShows, index: subs.lockIndex)",
                    "PremiumShows.pick(PodcastShowSources.active(), index: subs.lockIndex)",
                ]]),
            "the paid shows of the tab's row": OneDecision(
                "PremiumShows.row(", in: "Sources/Models/TabRecomputeGate.swift",
                askedIn: ["Sources/Views/PodcastsView.swift": ["PremiumShows.row(premiumShows, folded: premiumFolded)"]]),
            "what the podcast tab's sections hang on": OneDecision(
                "PodcastsTabKeys.content(", in: "Sources/Models/TabRecomputeGate.swift",
                askedIn: ["Sources/Views/PodcastsView.swift": [
                    "PodcastsTabKeys.content(hiddenRevision: hiddenRevision, pinchflatFolded: pinchflatFolded, premiumFolded: premiumFolded, sort: subscriptionSort.rawValue, locks: subs.lockIndex.contentKey)",
                ]]),
            "the key of the podcast tab's task": OneDecision(
                "PodcastsTabKeys.taskExtra(", in: "Sources/Models/TabRecomputeGate.swift",
                askedIn: ["Sources/Views/PodcastsView.swift": ["PodcastsTabKeys.taskExtra(isActive: isActive, content: recomputeContent)"]]),
            "the key of the radio tab's task": OneDecision(
                "RadioTabKeys.taskKey(", in: "Sources/Models/TabRecomputeGate.swift",
                askedIn: ["Sources/Views/Radio/RadioView.swift": [
                    #"RadioTabKeys.taskKey(isActive: isActive, activeItemId: playerCoordinator.activeItem?.id ?? "")"#,
                ]]),
            "whether a tab computes now": OneDecision(
                "TabRecomputeGate.shouldCompute(", in: "Sources/Models/TabRecomputeGate.swift",
                askedIn: [
                    "Sources/Views/PodcastsView.swift": [
                        "TabRecomputeGate.shouldCompute(isActive: isActive, content: content, lastComputed: lastComputed, now: Date(), staleAfter: nil)",
                    ],
                    "Sources/Views/Radio/RadioView.swift": [
                        "TabRecomputeGate.shouldCompute(isActive: isActive, content: content, lastComputed: lastLoaded, now: Date(), staleAfter: RadioTabKeys.staleAfter)",
                    ],
                ]),
            "the token of Discover on Start": OneDecision(
                "HomeDiscoverToken.make(", in: "Sources/Models/TabRecomputeGate.swift",
                askedIn: ["Sources/Views/HomeView.swift": [
                    #"HomeDiscoverToken.make(recommendationsEnabled: recommendationsEnabled, contentVersion: recommendations.contentVersion, ownedFeeds: PodcastShowSources.ownedShows().map(\.feedURL))"#,
                ]]),
            "whether an answer is a block": OneDecision(
                "FeedBlockMark.after(", in: "Sources/Models/FeedBlockMark.swift",
                askedIn: ["Sources/Providers/PodcastSubscriptions.swift": [
                    "FeedBlockMark.after(blocked: PodcastFeedBlock.isBlocked(feedHead: head), withAccess: sendsAccess, read: show != nil)",
                ]]),
            "how a lifted block travels": OneDecision(
                "sync.noteFeedUnblock(", in: "Sources/Networking/UserChoiceCloudSync.swift",
                askedIn: ["Sources/Providers/PodcastSubscriptions.swift": ["sync.noteFeedUnblock(key)"]]),
            "the name of a chart genre": OneDecision(
                "PodcastCategoryMapping.topicName(", in: "Sources/Models/PodcastCategoryMapping.swift",
                askedIn: ["Sources/ViewModels/SimilarShowsLoader.swift": ["PodcastCategoryMapping.topicName(forGenreId: genreId)"]]),
            "the name of a topic": OneDecision(
                "SmartFolderSuggestion.name(", in: "Sources/Models/SmartFolderSuggestion.swift",
                askedIn: ["Sources/Models/PodcastCategoryMapping.swift": ["SmartFolderSuggestion.name(for: topic)"],
                          "Sources/Providers/SmartFolders.swift": ["SmartFolderSuggestion.name(for: suggestion.category)"],
                          "Sources/ViewModels/SimilarShowsLoader.swift": ["SmartFolderSuggestion.name(for: category)"],
                          "Sources/Views/Podcasts/SmartFolderSheet.swift": ["SmartFolderSuggestion.name(for: suggestion.category)"]]),
            "the title of a show outside the app": OneDecision(
                "OutwardShowTitle.of(", in: "Sources/Models/OutwardPodcast.swift",
                askedIn: ["Sources/AppShortcuts.swift": [
                    "OutwardShowTitle.of(title: $0.title, feedURL: $0.feedURL)",
                    "OutwardShowTitle.of(title: show.title, feedURL: show.feedURL)",
                ], "Sources/Networking/PodcastRefreshService.swift": ["OutwardShowTitle.of(title: show.title, feedURL: show.feedURL)"]]),
            "the id of an episode outside the app": OneDecision(
                "OutwardEpisodeId.of(", in: "Sources/Models/OutwardPodcast.swift",
                askedIn: ["Sources/AppShortcuts.swift": ["OutwardEpisodeId.of(itemId)"]],
                beside: [(#"\bid = offer\.itemId\b"#, "id = offer.itemId")]),
            "what the switch does to the server's shows after a sync": OneDecision(
                "PodcastServerExclusivity.afterSync(", in: "Sources/Models/PodcastServerExclusivity.swift",
                askedIn: ["Sources/Networking/UserChoiceCloudSync.swift": [
                    "PodcastServerExclusivity.afterSync( gpodder: gpodder, abs: abs, gpodderStamp: stamps[AppStorageKeys.gpodderEnabled], absStamp: stamps[AppStorageKeys.absPodcastsEnabled])",
                ]]),
        ]

        @Test("a decision about podcasts falls in one function, and its places ask it", arguments: Self.decisions.keys.sorted())
        func theDecisionFallsInOneFunction(_ name: String) throws {
            try Fence.decision(#require(Self.decisions[name]), in: Tree.shared.sources())
        }
    }
}
