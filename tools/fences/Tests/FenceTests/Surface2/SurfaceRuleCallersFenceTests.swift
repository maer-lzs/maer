// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The decisions of the surfaces are proven where they are run. Here
    /// stands that the surfaces ask them, each call whole: a place that
    /// decides by itself again, or hands over a fixed value, is red. A
    /// decision asked in the file that makes it stands with its call in
    /// `SurfacePlaceFenceTests`, and so does what a page does with an answer.
    @Suite struct SurfaceRuleCallersFenceTests {
        static let decisions: [OneDecision] = [
            // The player and its sheet.
            OneDecision("PlayerParts.foot(", in: "Sources/Models/PlayerParts.swift", askedIn: [
                "Sources/Views/PlayerView.swift": ["PlayerParts.foot(toolsAtSide: toolsAtSide, hasSource: tools.contains(.source))"],
            ]),
            OneDecision("SheetCorners.reveal(", in: "Sources/Views/PlayerView.swift", askedIn: [
                "Sources/Views/FullPlayerOverlay.swift": ["SheetCorners.reveal(progress: progress)"],
            ]),
            OneDecision("RateStep.nearest(", in: "Sources/Models/ViewShowRules.swift", askedIn: [
                "Sources/Views/SettingsView.swift": ["RateStep.nearest(AppStorageKeys.defaultPlaybackRateValue, in: Self.speedSteps)"],
            ]),
            // The tab bar, the side column and the settings.
            OneDecision("TabBarCell.tapOnlyOpens(", in: "Sources/Views/MediaTabBar.swift", askedIn: [
                "Sources/Views/LibraryView.swift": ["TabBarCell.tapOnlyOpens(collapsed: collapsed, tapped: newValue, selected: selectedMediaType)"],
            ]),
            OneDecision("TabBarWords.rungs(", in: "Sources/Models/TabBarWords.swift", askedIn: [
                "Sources/Views/MediaTabBar.swift": ["TabBarWords.rungs(Self.labelSizes, accessibilitySize: accessibilitySize, wordsOn: wordsOn)"],
            ]),
            OneDecision("SurfaceTint.wordColor(", in: "Sources/Views/MediaType+Tint.swift", askedIn: [
                "Sources/Views/LibraryView.swift": ["SurfaceTint.wordColor(.tab(scope.tab), neutral: .primary)"],
                "Sources/Views/MediaTabBar.swift": ["SurfaceTint.wordColor(.tab(type), neutral: .primary)"],
            ]),
            OneDecision("SurfaceTint.pillWord(", in: "Sources/Models/SurfaceTint.swift", askedIn: [
                "Sources/Views/MediaType+Tint.swift": ["SurfaceTint.pillWord(tone, grounds: SurfaceTint.pillGrounds(dark: dark))"],
            ]),
            OneDecision("SurfaceTint.tone(", in: "Sources/Models/SurfaceTint.swift", askedIn: [
                "Sources/Views/MediaType+Tint.swift": ["SurfaceTint.tone(type, dark: dark)"],
            ]),
            OneDecision("SettingsPresentation.of(", in: "Sources/Models/TabBarPlacement.swift", askedIn: [
                "Sources/Views/LibraryView.swift": ["SettingsPresentation.of(tabBarPlacement)"],
            ]),
            OneDecision("SideColumnStyle.scheme(", in: "Sources/Views/SideColumnParts.swift", askedIn: [
                "Sources/Views/LibraryView.swift": ["SideColumnStyle.scheme(page: sidePageScheme, system: systemColorScheme)"],
            ]),
            OneDecision("SideColumnStyle.asked(", in: "Sources/Views/SideColumnParts.swift", askedIn: [
                "Sources/Views/LibraryView.swift": ["SideColumnStyle.asked($0, visible: selectedMediaType == type)"],
            ]),
            OneDecision("TabRecomputeGate.shouldCompute(", in: "Sources/Models/TabRecomputeGate.swift", askedIn: [
                "Sources/Views/PodcastsView.swift": [
                    "TabRecomputeGate.shouldCompute(isActive: isActive, content: content, lastComputed: lastComputed, now: Date(), staleAfter: nil)",
                ],
                "Sources/Views/Radio/RadioView.swift": [
                    "TabRecomputeGate.shouldCompute(isActive: isActive, content: content, lastComputed: lastLoaded, now: Date(), staleAfter: RadioTabKeys.staleAfter)",
                ],
            ]),
            OneDecision("BookDetailLayout.of(", in: "Sources/Models/BookDetailLayout.swift", askedIn: [
                "Sources/Views/BookDetailScreen.swift": [
                    "BookDetailLayout.of(width: geo.size.width, height: geo.size.height, compactHeight: verticalSizeClass == .compact)",
                ],
                "Sources/Views/BrowseRow.swift": [
                    "BookDetailLayout.of(width: geo.size.width, height: geo.size.height, compactHeight: verticalSizeClass == .compact)",
                ],
                "Sources/Views/FoldColumns.swift": [
                    "BookDetailLayout.of(width: geo.size.width, height: geo.size.height, compactHeight: verticalSizeClass == .compact)",
                    "BookDetailLayout.of(width: geo.size.width, height: geo.size.height, compactHeight: verticalSizeClass == .compact)",
                ],
                "Sources/Views/SettingsView.swift": [
                    "BookDetailLayout.of(width: geo.size.width, height: geo.size.height, compactHeight: verticalSizeClass == .compact)",
                ],
            ]),
            // Rows, lists and statistics.
            OneDecision("ReviewPromptRules.place(", in: "Sources/Models/ReviewPromptRules.swift", askedIn: [
                "Sources/Views/LibraryView.swift": [
                    "ReviewPromptRules.place(tab: selectedMediaType, fullPlayerShown: isShowingFullPlayer, driveModeActive: driveMode.isActive)",
                ],
            ]),
            OneDecision("PodcastEpisodeOrder.ordered(", in: "Sources/ViewModels/PodcastEpisodeOrder.swift", askedIn: [
                "Sources/ViewModels/SharedRows.swift": ["PodcastEpisodeOrder.ordered(show, newestFirst: preferences.newestFirst)"],
                "Sources/Views/Podcasts/PodcastShowView.swift": ["PodcastEpisodeOrder.ordered(show, newestFirst: newestFirst)"],
            ]),
            OneDecision("stats.itemSeconds(", in: "Sources/Models/ListeningStats.swift", askedIn: [
                "Sources/Views/StatsView.swift": ["stats.itemSeconds(matching: ItemNamespace.isPodcastEpisode)"],
            ]),
            OneDecision("ListeningByClass.topShows(", in: "Sources/Models/ListeningByClass.swift", askedIn: [
                "Sources/Views/StatsView.swift": [
                    "ListeningByClass.topShows(seconds: stats.itemSeconds(matching: ItemNamespace.isPodcastEpisode), limit: Self.topLimit, atLeast: Double(Self.shortest), row: row)",
                ],
            ]),
            OneDecision("ListeningByClass.showsFooter(", in: "Sources/Models/ListeningByClass.swift", askedIn: [
                "Sources/Views/StatsView.swift": ["ListeningByClass.showsFooter(itemsTravel: stats.itemsTravel)"],
            ]),
            OneDecision("LibraryCompleteness.emptyAnswerHolds(", in: "Sources/Models/LibraryCompleteness.swift", askedIn: [
                "Sources/Models/SourceLibraries.swift": ["LibraryCompleteness.emptyAnswerHolds(listed: known.count, heldBefore: byLibrary.count)"],
                "Sources/ViewModels/LibraryViewModel.swift": ["LibraryCompleteness.emptyAnswerHolds(listed: distinct, heldBefore: heldBefore)"],
            ]),
            OneDecision("StaleStateHint.of(", in: "Sources/Models/StaleStateHint.swift", askedIn: [
                "Sources/Views/LibraryView.swift": ["StaleStateHint.of(isOnline: isOnline)"],
            ]),
            OneDecision("paging.apply(", in: "Sources/ViewModels/CatalogPopularSource.swift", askedIn: [
                "Sources/Views/CatalogSourcePage.swift": ["paging.apply(answer)", "paging.apply(answer)"],
            ]),
            // The source map and its pages.
            OneDecision("SourceMapSyncLine.of(", in: "Sources/Models/SourceMap.swift", askedIn: [
                "Sources/Views/SourceMapCard.swift": ["SourceMapSyncLine.of(facts.syncStanding, host: facts.syncHost.map(Self.breakableHost))"],
            ]),
            OneDecision("MaerSyncStandingReader.current(", in: "Sources/Networking/MaerSyncStandingReader.swift", askedIn: [
                "Sources/Views/SettingsView.swift": ["MaerSyncStandingReader.current()", "MaerSyncStandingReader.current()"],
                "Sources/Views/SourceMapCard.swift": ["MaerSyncStandingReader.current()"],
            ]),
            OneDecision("MaerSyncAccess.read(", in: "Sources/Networking/MaerSyncClient.swift", askedIn: [
                "Sources/Networking/ChoiceCarrier.swift": ["MaerSyncAccess.read()"],
                "Sources/Networking/ClaimCarrier.swift": ["MaerSyncAccess.read()"],
                "Sources/Networking/ICloudWay.swift": ["MaerSyncAccess.read()"],
                "Sources/Networking/MaerSyncCarriers.swift": ["MaerSyncAccess.read()"],
                "Sources/Networking/MaerSyncCatalog.swift": ["MaerSyncAccess.read()"],
                "Sources/Networking/PlaylistCarrier.swift": ["MaerSyncAccess.read()"],
                "Sources/Networking/StandCarrier.swift": ["MaerSyncAccess.read()"],
                "Sources/Networking/StatsCarrier.swift": ["MaerSyncAccess.read()"],
                "Sources/Views/MaerSyncSettingsView.swift": ["MaerSyncAccess.read()"],
                "Sources/Views/SettingsView.swift": ["MaerSyncAccess.read()"],
            ]),
            // What a page shows of an answer.
            OneDecision("HomePass.mayApply(", in: "Sources/Models/ViewShowRules.swift", askedIn: [
                "Sources/Views/HomeView.swift": ["HomePass.mayApply(pass: pass, latest: lateMusic.latestPass)"],
            ]),
            OneDecision("HomePass.mayWriteWidget(", in: "Sources/Models/ViewShowRules.swift", askedIn: [
                "Sources/Views/HomeView.swift": ["HomePass.mayWriteWidget(libraryLoaded: libraryViewModel.resolvedOnce)"],
            ]),
            OneDecision("BookmarkSheetState.offline(", in: "Sources/Models/ViewShowRules.swift", askedIn: [
                "Sources/Views/BookmarksSheet.swift": [
                    "BookmarkSheetState.offline(status: (error as? ReportedStatus)?.reportedStatus)",
                    "BookmarkSheetState.offline(status: (error as? ReportedStatus)?.reportedStatus)",
                    "BookmarkSheetState.offline(status: (error as? ReportedStatus)?.reportedStatus)",
                ],
            ]),
            OneDecision("BookmarkSheetState.offlineAfterDelete(", in: "Sources/Models/ViewShowRules.swift", askedIn: [
                "Sources/Views/BookmarksSheet.swift": ["BookmarkSheetState.offlineAfterDelete(succeeded: true, wasOffline: isOfflineView)"],
            ]),
            OneDecision("SearchDrill.clearsOnScopeChange(", in: "Sources/Models/ViewShowRules.swift", askedIn: [
                "Sources/Views/SearchScreen.swift": ["SearchDrill.clearsOnScopeChange(drillCameWithChange: drillCameWithScope)"],
            ]),
            OneDecision("AskedStill.current(", in: "Sources/Models/ViewWriteRules.swift", askedIn: [
                "Sources/Views/MaerSyncSettingsView.swift": ["AskedStill.current(asked: asked, now: now)"],
                "Sources/Views/Music/AddToPlaylistSheet.swift": [#"AskedStill.current(asked: pickedBefore, now: server.map { "\($0)" } ?? "")"#],
                "Sources/Views/PodcastSourceView.swift": [#"AskedStill.current(asked: asked, now: "\(source)|\(SourcePageWrite.typed(searchText))")"#],
                "Sources/Views/Radio/RadioGenreView.swift": [
                    "AskedStill.current(asked: key, now: RadioGenreCountries.loadKey(tag: tag, codes: effectiveCodes))",
                ],
                "Sources/Views/Radio/RadioView.swift": ["AskedStill.current(asked: asked, now: discoveryKey)"],
                "Sources/Views/SearchScreen.swift": [#"AskedStill.current(asked: asked, now: "\(scope)")"#],
                "Sources/Views/SurfaceStateRules.swift": ["AskedStill.current(asked: question, now: asked())"],
            ]),
            OneDecision("running.shows(", in: "Sources/Models/ViewWriteRules.swift", askedIn: [
                "Sources/Views/PodcastSourceView.swift": ["running.shows(now: question)"],
            ]),
            OneDecision("running.ends(", in: "Sources/Models/ViewWriteRules.swift", askedIn: [
                "Sources/Views/PodcastSourceView.swift": ["running.ends(asked)", "running.ends(asked)"],
            ]),
            OneDecision("LibriVoxTargets.of(", in: "Sources/Models/ViewShowRules.swift", askedIn: [
                "Sources/Providers/LibriVoxImporter.swift": ["LibriVoxTargets.of(serverAvailable: available, fetched: libs)"],
            ]),
            OneDecision("QuickActionRule.step(", in: "Sources/Models/ViewShowRules.swift", askedIn: [
                "Sources/Views/LibraryView.swift": ["QuickActionRule.step(lastPlayedId: lastId, resolvable: lastItem != nil)"],
            ]),
            OneDecision("ShowAccessRemedy.of(", in: "Sources/Views/Podcasts/ShowAccessRefusedBanner.swift", askedIn: [
                "Sources/Views/Podcasts/PodcastShowView.swift": [
                    "ShowAccessRemedy.of( tokenAddress: PodcastFeedAddress.isTokenFeedURL(show.feedURL), credentials: .of(PodcastFeedAuth.access(feedKey: PodcastIdentity.feedKey(show.feedURL))))",
                ],
            ]),
            // What a page writes.
            OneDecision("SourcePageWrite.addressToStore(", in: "Sources/Models/ViewWriteRules.swift", askedIn: [
                "Sources/Views/SubsonicSourceView.swift": ["SourcePageWrite.addressToStore(field: serverURL, committed: committed)"],
            ]),
            OneDecision("AppStorageKeys.setMusicServerEnabled(", in: "Sources/Models/AppStorageKeys.swift", askedIn: [
                "Sources/Views/JellyfinSourceView.swift": ["AppStorageKeys.setMusicServerEnabled(write, key: AppStorageKeys.jellyfinEnabled)"],
                "Sources/Views/SubsonicSourceView.swift": ["AppStorageKeys.setMusicServerEnabled(write, key: AppStorageKeys.subsonicEnabled)"],
            ]),
            OneDecision("SourcePageWrite.switchToWrite(", in: "Sources/Models/ViewWriteRules.swift", askedIn: [
                "Sources/Views/GPodderSettingsView.swift": ["SourcePageWrite.switchToWrite(readAtOpen: enabledAtOpen, onPage: enabled)"],
                "Sources/Views/JellyfinSourceView.swift": ["SourcePageWrite.switchToWrite(readAtOpen: enabledAtOpen, onPage: enabled)"],
                "Sources/Views/SubsonicSourceView.swift": ["SourcePageWrite.switchToWrite(readAtOpen: enabledAtOpen, onPage: enabled)"],
            ]),
            OneDecision("SourcePageWrite.afterLoad(", in: "Sources/Models/ViewWriteRules.swift", askedIn: [
                "Sources/Views/SubsonicSourceView.swift": [
                    "SourcePageWrite.afterLoad(before: before, onPage: assignment, stored: AppStorageKeys.subsonicAssignment)",
                ],
            ]),
            OneDecision("LibraryChoice.kept(", in: "Sources/Models/ViewWriteRules.swift", askedIn: [
                "Sources/Views/ABSSourceView.swift": [#"LibraryChoice.kept(selected: selectedLibraryId, answer: availableLibraries.map(\.id))"#],
            ]),
            OneDecision("LibraryChoice.shown(", in: "Sources/Models/ViewWriteRules.swift", askedIn: [
                "Sources/Views/ABSSourceView.swift": [#"LibraryChoice.shown(selected: selectedLibraryId, answer: availableLibraries.map(\.id))"#],
            ]),
            OneDecision("FeedSubscribeWay.goesToServer(", in: "Sources/Providers/FeedSubscribeWay.swift", askedIn: [
                "Sources/Providers/SubscribeTap.swift": ["FeedSubscribeWay.goesToServer($0)"],
            ]),
            OneDecision("PinchflatClient.signIn(", in: "Sources/Networking/PinchflatClient.swift", askedIn: [
                "Sources/ViewModels/PinchflatConnect.swift": [
                    "PinchflatClient.signIn(url: url, typedToken: SourcePageWrite.typed(asked.token), typedUser: SourcePageWrite.typed(asked.user), password: asked.password)",
                ],
            ]),
            OneDecision("PinchflatConnect.run(", in: "Sources/ViewModels/PinchflatConnect.swift", askedIn: [
                "Sources/Views/PodcastSourceView.swift": [
                    #"PinchflatConnect.run({ .init(address: pinchflatURL, token: pinchflatToken, user: pinchflatUser, password: pinchflatPassword) }, signingInAt: signInAt, stored: { asked in ServerHeaders.finishAttempt(signedIn: true) if pinchflatToken == asked.token { pinchflatToken = "" } if pinchflatPassword == asked.password { pinchflatPassword = "" } }, asking: askOrigin)"#,
                ],
            ]),
            OneDecision("PinchflatConnect.sentence(", in: "Sources/ViewModels/PinchflatConnect.swift", askedIn: [
                "Sources/Views/PodcastSourceView.swift": ["PinchflatConnect.sentence(for: error, address: address)"],
            ]),
            OneDecision("SharedRows.hideEpisode(", in: "Sources/ViewModels/SharedRows.swift", askedIn: [
                "Sources/Views/Podcasts/PodcastHelpers.swift": ["SharedRows.hideEpisode(item.id)"],
            ]),
            OneDecision("SharedRows.notHidden(", in: "Sources/ViewModels/SharedRows.swift", askedIn: [
                "Sources/Views/PodcastsView.swift": ["SharedRows.notHidden(nextUp)", "SharedRows.notHidden(sections.nextUp)"],
            ]),
            OneDecision("PodcastAutoDownloadRules.stillOwned(", in: "Sources/Models/ViewWriteRules.swift", askedIn: [
                "Sources/Views/Podcasts/PodcastHelpers.swift": [
                    "PodcastAutoDownloadRules.stillOwned(owned: owned, present: present, scanned: dm.hasScanned, begun: begun)",
                ],
            ]),
            // What the app leaves for the widgets.
            OneDecision("CoverColorLoader.bottomComponents(", in: "Sources/Views/CoverColorLoader.swift", askedIn: [
                "Sources/ViewModels/PlayerViewModel+Widget.swift": ["CoverColorLoader.bottomComponents(of: image)"],
            ]),
            OneDecision("WidgetCoverWriter.write(", in: "Sources/Providers/WidgetCoverWriter.swift", askedIn: [
                "Sources/Providers/ContinueRowsWriter.swift": ["WidgetCoverWriter.write(covered, into: .continueRows)"],
                "Sources/Providers/PlayQueue.swift": ["WidgetCoverWriter.write(covered, into: .upNext)"],
            ]),
            OneDecision("store.stale(", in: "Sources/Models/WidgetShared.swift", askedIn: [
                "Sources/Providers/WidgetCoverWriter.swift": ["store.stale(in: present, keeping: kept)"],
            ]),
            OneDecision("PlayerViewModel.downscaled(", in: "Sources/ViewModels/PlayerViewModel+Widget.swift", askedIn: [
                "Sources/Providers/WidgetCoverWriter.swift": ["PlayerViewModel.downscaled(image, maxPixel: store.pixel)"],
            ]),
        ]

        @Test("the surfaces ask each rule, each call with its arguments", arguments: decisions.indices)
        func everyRuleIsAsked(index: Int) throws {
            try Fence.decision(Self.decisions[index], in: Tree.shared.sources())
        }
    }
}
