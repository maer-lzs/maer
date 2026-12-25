// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

extension SourceFences.SurfacePlaceFenceTests {
    private static let library = "Sources/Views/LibraryView.swift"
    private static let player = "Sources/Views/PlayerView.swift"
    private static let settings = "Sources/Views/SettingsView.swift"
    private static let tabBar = "Sources/Views/MediaTabBar.swift"
    private static let stats = "Sources/Views/StatsView.swift"
    private static let sourceMap = "Sources/Views/SourceMapCard.swift"
    private static let continueWidget = "LiveActivityWidget/ContinueListeningWidget.swift"
    private static let upNextWidget = "LiveActivityWidget/PodcastUpNextWidget.swift"

    /// What a surface does with the answer of a rule, and the calls of a rule
    /// in its own file: each whole, at its place. The rules themselves are
    /// run by their own tests; only a drawn page shows these lines, so a
    /// lost one is seen here.
    static let wires: [Passage] = [playerWires, columnWires, settingsWires, rowWires, sourceWires, pageWires, widgetWires, logLines]
        .flatMap { $0 }

    private static let playerWires: [Passage] = [
        Passage(text: "if parts.contains(.source) { catalogSourceControl }", places: [player: 1], otherwise: "the source line is not under the player's rows"),
        Passage(text: "if parts.contains(.airPlay) { airPlayControl }", places: [player: 1], otherwise: "AirPlay is not under the player's rows"),
        Passage(text: "let gap = Self.transportGap(tight: isAccessibilitySize)", places: [player: 1], otherwise: "the gap of the transport row does not follow the size"),
        Passage(text: " gap Button {", places: [player: 4], otherwise: "a gap of the transport row is a fixed one"),
        Passage(text: "Self.groundColour(colorLoader.accent, dark: colorScheme == .dark)", places: [player: 1], otherwise: "the ground does not take the cover's colour by the rule"),
        Passage(text: "Self.ground(groundColor, blackAt: Self.groundBlack(dark: colorScheme == .dark))", places: [player: 2],
                otherwise: "the sheet and the corners are not filled alike"),
        Passage(text: ".opacity(Self.groundFade(dragProgress: dragProgress)) .ignoresSafeArea()", places: [player: 1],
                otherwise: "the ground does not fade with the pull, or ends before the edges"),
        Passage(text: "SheetCorners(radius: cornerRadius)", places: [player: 1], otherwise: "the open corners are not drawn"),
        Passage(text: ".opacity(SheetCorners.opacity(dragProgress: dragProgress)) .ignoresSafeArea()", places: [player: 1],
                otherwise: "the corners stand open at rest"),
        Passage(text: "} message: { asked in Text(Self.words(of: asked).message) } .tint(Self.decisionText(dark: colorScheme == .dark))", places: [player: 1],
                otherwise: "the question loses its tint"),
        Passage(text: "if sideBySide, foldLine.fold != nil { FoldColumns { column in", places: [player: 1], otherwise: "the player does not divide at the fold"),
        Passage(text: "onOpenPlayer: openFullPlayer,", places: [library: 1], otherwise: "the playback bar does not open the player by its one way"),
        Passage(text: "onDecision: openFullPlayer)", places: [library: 1], otherwise: "the pill of a conflict does not open the player by its one way"),
        Passage(text: "private func openFullPlayer() { withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { isShowingFullPlayer = true", places: [library: 1],
                otherwise: "the player's one way in does not open it"),
        Passage(text: "if isShowingSearch { closeSearch() } selectedMediaType = target.tab pushToActive(target.route) }", places: [library: 1],
                otherwise: "a tap on the source does not choose the tab of its target, or chooses another after it"),
        Passage(text: "await ResumeRequest.whileTaken {", places: [library: 1], otherwise: "a start from outside is not marked as taken while it waits"),
    ]

    private static let columnWires: [Passage] = [
        Passage(text: ".onPreferenceChange(SideColumnSchemeKey.self) { sidePageScheme = $0 }", places: [library: 1],
                otherwise: "no page's word reaches the side column"),
        Passage(text: ".environment(\\.colorScheme, sideColumnScheme)", places: [library: 1], otherwise: "the column does not take the page's brightness"),
        Passage(text: ".environment(\\.colorScheme, tabBarPlacement.isSide ? sideColumnScheme : systemColorScheme)", places: [library: 1],
                otherwise: "the playback bar does not take the column's brightness"),
        Passage(text: "BottomBarCollapseReader { barCollapsed in mediaBar(upright: true, collapsed: barCollapsed) }", places: [library: 1],
                otherwise: "the column does not fold with the bar"),
        Passage(text: "selected: selectedMediaType) { BottomBarState.shared.expand() return }", places: [library: 1],
                otherwise: "a tap on the folded column does more than open it"),
        Passage(text: ".readsReservedStrip(ofWidth: strip, $reservedSide)", places: [library: 1, settings: 1], otherwise: "the reserved strip is not read"),
        Passage(text: ".readsVerticalBarSide($verticalBarSide)", places: [library: 1, settings: 1], otherwise: "the placement does not follow the system's edge"),
        Passage(text: ".takesInput(false)", places: ["Sources/Views/VerticalBarSideReader.swift": 1], otherwise: "the strip reader's background takes input"),
        Passage(text: ".darkPageBesideSideColumn()",
                places: ["Sources/Views/BookDetailScreen.swift": 1, "Sources/Views/Podcasts/PodcastEpisodeDetailView.swift": 1],
                otherwise: "a dark page does not tell the column"),
        Passage(text: "static let sideMeasure: CGFloat = 48", places: ["Sources/Models/TabBarPlacement.swift": 1], otherwise: "the column has another measure"),
        // The cog, the search and its close button; the player's and the
        // settings' own close button.
        Passage(text: "SideRoundButton(", places: [library: 3, player: 1, settings: 1], otherwise: "a round button of the column is built beside the one"),
        Passage(text: "upright: upright, collapsed: collapsed)", places: [library: 1], otherwise: "the upright bar is another tab bar"),
        Passage(text: "TabRowCandidate(cells: TabBarCell.shown(cells, selected: selected, collapsed: collapsed),", places: [tabBar: 1],
                otherwise: "the folded column shows more than the chosen tab"),
        Passage(text: "Capsule() .fill(SurfaceTint.pillBaseColor) .overlay(Capsule().fill(cell.tint.opacity(SurfaceTint.pillOpacity)))", places: [tabBar: 1],
                otherwise: "the chosen pill has no base under its tint"),
        Passage(text: ".foregroundStyle(selected == cell.id ? cell.wordTint : Color.primary)", places: [tabBar: 1],
                otherwise: "the word on the pill is not drawn in its own colour"),
        Passage(text: ".accessibilityLabel(Text(cell.label))", places: [tabBar: 1], otherwise: "a tab has no name for VoiceOver"),
        Passage(text: ".accessibilityShowsLargeContentViewer", places: [tabBar: 1], otherwise: "a long press does not show the tab large"),
        Passage(text: ".stroke(.tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))", places: ["Sources/Views/MiniPlayerBar.swift": 1],
                otherwise: "the ring of the mini player is not in the bar's tint"),
        Passage(text: ".labelStyle(.titleAndIcon) .foregroundStyle(.tint)", places: ["Sources/Views/MiniPlayerBar.swift": 1],
                otherwise: "the sleep timer of the mini player is not in the bar's tint"),
        // The search page lies over its tab, inside the tab's own stack.
        Passage(text: "searchPage", places: [library: 2], otherwise: "the search page stands at a second place"),
        Passage(text: ".accessibilityHidden(true) if isShowingSearch { searchPage.tint(SurfaceTint.color(.search, neutral: AppTheme.accent)) }", places: [library: 1],
                otherwise: "the search page stands outside the tab's stack"),
        Passage(text: "scrollEdgeEffectHidden(true, for: .top)", places: ["Sources/Views/TopScrollEdge.swift": 1], otherwise: "the settings show a top edge"),
    ]

    private static let settingsWires: [Passage] = [
        Passage(text: "showSettings && SettingsPresentation.of(tabBarPlacement) == form", places: [library: 1], otherwise: "the settings' form does not follow the rule"),
        Passage(text: ".sheet(isPresented: settingsShown(as: .sheet)) { settingsPage.followsAppearanceChoice() }", places: [library: 1],
                otherwise: "the settings do not open as a sheet"),
        Passage(text: ".fullScreenCover(isPresented: settingsShown(as: .fullScreen)) { settingsPage.followsAppearanceChoice() }", places: [library: 1],
                otherwise: "the settings do not open over the whole screen"),
        Passage(text: "$showSettings", only: library, otherwise: "the settings open past the rule of their form"),
        Passage(text: ".environment(\\.bottomBarInset, 0) .environment(\\.foldLine, foldLine) }", places: [library: 1],
                otherwise: "the settings do not know where the fold lies"),
        Passage(text: "== .twoColumns { FoldColumns { _ in sectionForm(atFold: true) { firstSections } } trailing: { _ in sectionForm(atFold: true) { secondSections } }",
                places: [settings: 1], otherwise: "the settings do not divide at the fold"),
        Passage(text: "sectionForm(atFold: false) { firstSections secondSections }", places: [settings: 1], otherwise: "one column leaves out a half of the settings"),
        Passage(text: "Form {", places: [settings: 1], only: settings, otherwise: "a second form of sections"),
        Passage(text: ".contentMargins(.horizontal, atFold ? FoldSplit.pageGutter : nil, for: .scrollContent)", places: [settings: 1],
                otherwise: "the sections at the fold keep another gutter"),
        Passage(text: "FoldSplit.pageGutter",
                places: [settings: 1, "Sources/Views/BookDetailScreen.swift": 4, "Sources/Views/FoldColumns.swift": 2,
                         "Sources/Views/Podcasts/PodcastComponents.swift": 1],
                otherwise: "a page at the fold keeps a gutter of its own"),
        Passage(text: "@AppStorage(AppStorageKeys.tabBarWords) private var tabBarWords = TabBarWords.defaultOn", places: [settings: 1, tabBar: 1],
                otherwise: "the switch of the words and the bar do not read the same value"),
    ]

    private static let rowWires: [Passage] = [
        Passage(text: "ShowAllRow(", places: [library: 1, "Sources/Views/Music/PlaylistNameList.swift": 1, "Sources/Views/PodcastsView.swift": 1],
                otherwise: "a preview has no line to its page"),
        Passage(text: "ShowAllRow(total: viewModel.sortedFilteredEntries.count, hasMore: allBooksHasMore, destination: LibraryListRoute.allBooks,", places: [library: 1],
                otherwise: "the line under the books leads to another page"),
        Passage(text: "ShowAllRow(total: recentShows.count, hasMore: recentShows.count > recentShowsPreview.count, destination: PodcastRoute.subscriptions,",
                places: ["Sources/Views/PodcastsView.swift": 1], otherwise: "the line under the shows leads to another page"),
        Passage(text: "ShowAllRow(total: lists.count, hasMore: lists.count > limit, destination: MusicRoute.maerPlaylists(home),",
                places: ["Sources/Views/Music/PlaylistNameList.swift": 1], otherwise: "the line under the playlists leads to another page"),
        Passage(text: "if let destination, RowPreview.showsChevron(total: total, shown: shown) { link(destination) }",
                places: ["Sources/Views/TabContentLayout.swift": 1], otherwise: "a heading leads on although the row shows everything"),
        Passage(text: "Self.ordered(show, newestFirst: preferences.newestFirst)", places: ["Sources/Views/Podcasts/PodcastShowView.swift": 1],
                otherwise: "the show page keeps an order of its own"),
        // The pages that follow what was heard.
        Passage(text: "@ObservedObject private var revision = ListeningRevision.shared",
                places: ["Sources/Views/BookDetailScreen.swift": 1, "Sources/Views/HomeView.swift": 1, "Sources/Views/ListenHistoryScreen.swift": 1,
                         "Sources/Views/Music/MusicView.swift": 1],
                otherwise: "a page does not follow what was heard"),
        Passage(text: ".task(id: revision.value)", places: ["Sources/Views/ListenHistoryScreen.swift": 1], otherwise: "the history is read once per opening"),
        Passage(text: "catchUp.bump(loaded:", places: ["Sources/ViewModels/LibraryViewModel.swift": 1], otherwise: "the library drops an early event"),
        Passage(text: "catchUp.loaded()", places: ["Sources/ViewModels/LibraryViewModel.swift": 1], otherwise: "the library does not catch up on an early event"),
        Passage(text: "listenAgainTotal", otherwise: "Start counts what was heard in drawing"),
        Passage(text: "switch Self.face(unread: unread, loaded: loaded, isEmpty: entries.isEmpty) { case .unreadable: EmptyStateView(\"Listening History\", systemImage: \"exclamationmark.triangle\", description: Text(\"Your listening history cannot be read on this device right now.\"))",
                places: ["Sources/Views/ListenHistoryScreen.swift": 1], otherwise: "a history that cannot be read is not said"),
        Passage(text: ".accessibilityElement(children: .ignore) .accessibilityLabel(Text(Self.barAccessibility(date: day.date, seconds: day.seconds).label)) .accessibilityValue(Text(Self.barAccessibility(date: day.date, seconds: day.seconds).value))",
                places: [stats: 1], otherwise: "a bar says neither its day nor its time"),
        Passage(text: "Self.dayLabel(day.date)", places: [stats: 1], otherwise: "the day over a bar is drawn beside its one label"),
    ]

    private static let sourceWires: [Passage] = [
        Passage(text: "ServerGuidesSection()", places: ["Sources/Views/NextStepsView.swift": 1, "Sources/Views/SetupView.swift": 1],
                otherwise: "a first level shows no guides"),
        Passage(text: "ServerGuidesSection(area: area)", places: [sourceMap: 1], otherwise: "an area's page shows no guides"),
        Passage(text: "if Self.showsTick(connected: Self.isConnected(area, facts: facts), accessibilitySize: typeSize.isAccessibilitySize) {", places: [sourceMap: 1],
                otherwise: "the tick of an area does not follow the rule"),
        Passage(text: "if Self.showsTick(connected: line.connected, accessibilitySize: typeSize.isAccessibilitySize) {", places: [sourceMap: 1],
                otherwise: "the tick of the sync row does not follow the rule"),
        Passage(text: "SourceMapRowLabel(title: Self.title(area), symbol: area.symbol, line: Self.stateLine(area, facts: facts))", places: [sourceMap: 1],
                otherwise: "an area draws a row of its own"),
        Passage(text: "SourceMapRowLabel(title: \"Mär Sync\", symbol: \"server.rack\", line: Text(line.text))", places: [sourceMap: 1],
                otherwise: "the sync row is drawn beside the areas' label"),
        Passage(text: "} header: { Text(\"Between your devices\")", places: [sourceMap: 1], otherwise: "the sync row stands without its heading"),
        Passage(text: "MaerSyncSettingsView()", places: [settings: 2, sourceMap: 1], otherwise: "a way to the page of the service is gone"),
        // `.access != nil` would read an unreadable access as none.
        Passage(text: "MaerSyncAccess.read().servesFamilies",
                places: ["Sources/Networking/PodcastFeedAuth.swift": 1, "Sources/Views/MaerSyncSettingsView.swift": 1, settings: 1],
                otherwise: "an unreadable access reads as none"),
        Passage(text: "if authViewModel.accessUnknown { Text(\"The server access can be read once", places: ["Sources/Views/ABSSourceView.swift": 1],
                otherwise: "the page shows a placeholder as the signed-in address"),
        Passage(text: "if authViewModel.isLoggedIn, !authViewModel.accessUnknown {", places: ["Sources/Views/ABSSourceView.swift": 1],
                otherwise: "the page judges an address it could not read"),
        Passage(text: "credentials: .of(PodcastFeedAuth.access(feedKey: PodcastIdentity.feedKey(show.feedURL)))",
                places: ["Sources/Views/Podcasts/PodcastShowView.swift": 1], otherwise: "the show page reads an unreadable sign-in as none"),
        Passage(text: "ShownAddressText(",
                places: ["Sources/Views/PodcastSourceView.swift": 1, "Sources/Views/Podcasts/NotFollowedRow.swift": 1,
                         "Sources/Views/Podcasts/PremiumFeedsSection.swift": 1, "Sources/Views/RadioSourceView.swift": 1],
                otherwise: "a page shows an address with its access"),
        Passage(text: "assignment = after.page if let write = after.write { AppStorageKeys.subsonicAssignment = write }",
                places: ["Sources/Views/SubsonicSourceView.swift": 1], otherwise: "a choice made during the load is shown and not stored"),
        Passage(text: "if let event = KeyChange.event(held: held, offered: offered, asked: asked, now: serverURL) { keyChange = event }",
                places: ["Sources/Views/MaerSyncSettingsView.swift": 1], otherwise: "a changed key stands under another address"),
        Passage(text: "Picker(selection: $selectedLibraryId)", otherwise: "the picker is bound to the stored choice itself"),
        Passage(text: "AppStorageKeys.jellyfinEnabledValue = enabled", only: "Sources/Views/JellyfinSourceView.swift",
                otherwise: "the page writes its switch at every save"),
    ]

    private static let pageWires: [Passage] = [
        Passage(text: "Image(systemName: hint.symbol)", places: [library: 1], otherwise: "the hint of the tabs has a symbol of its own"),
        Passage(text: "Text(hint.text)", places: [library: 1], otherwise: "the hint of the tabs has a sentence of its own"),
        Passage(text: "Offline: last known state", places: ["Sources/Models/StaleStateHint.swift": 1], otherwise: "the hint of the tabs has a sentence of its own"),
        Passage(text: "loadingGenreId = nil guard AskedStill.current(asked: asked, now: \"\\(scope)\") else { return }",
                places: ["Sources/Views/SearchScreen.swift": 1], otherwise: "a genre page lands in the drill of the scope chosen meanwhile"),
        Passage(text: "async let topTask = Self.nationalPopular(nationalEffectiveCode)", places: ["Sources/Views/Radio/RadioView.swift": 1],
                otherwise: "the national row loads beside its one fetch"),
        Passage(text: "guard case .listed = ServerLibraryAnswer.of(fetched: fetched?.map(\\.id)), let fetched else { return nil }",
                places: ["Sources/Models/ViewShowRules.swift": 1], otherwise: "a failed list of libraries counts as an empty one"),
        Passage(text: "if PodcastTranscript.refusesBefore(contentLength: stated) {", places: ["Sources/Providers/PodcastTranscript.swift": 1],
                otherwise: "a transcript that says it is too long is loaded"),
        Passage(text: "if PodcastTranscript.stopsReading(received: data.count) { stopped = true break", places: ["Sources/Providers/PodcastTranscript.swift": 1],
                otherwise: "a transcript is read without an end"),
        Passage(text: "let (songIds, unloaded) = await Self.songs(of: ids) { await music.songIds(forItemId: $0) }",
                places: ["Sources/Views/Music/AddToPlaylistSheet.swift": 1], otherwise: "titles without songs drop out in silence"),
        Passage(text: "let appeared = await Self.awaitedEpisode { await abs.refresh()", places: ["Sources/Networking/PodcastServerSave.swift": 1],
                otherwise: "the saved episode is awaited beside its one way"),
        Passage(text: "guard let urls = Self.picked(result), !urls.isEmpty else { return }", places: ["Sources/Views/LocalFilesView.swift": 1],
                otherwise: "a failed file picker is passed over"),
        Passage(text: "return try slice(from: data, query: query)", places: ["Sources/Networking/CatalogStockFetch.swift": 1],
                otherwise: "an answer to another query is taken"),
    ]

    private static let widgetWires: [Passage] = [
        Passage(text: "if Self.lastWidgetCoverItemId == item.id { snapshot.coverTint = Self.lastWidgetCoverTint }",
                places: ["Sources/ViewModels/PlayerViewModel+Widget.swift": 1], otherwise: "a new snapshot of the same title loses the colour"),
        Passage(text: "lastWidgetCoverTint = CoverColorLoader.bottomComponents(of: image)", places: ["Sources/ViewModels/PlayerViewModel+Widget.swift": 1],
                otherwise: "the colour of the cover is not kept"),
        Passage(text: "saved.coverTint = lastWidgetCoverTint saved.save()", places: ["Sources/ViewModels/PlayerViewModel+Widget.swift": 1],
                otherwise: "the saved snapshot does not learn the colour"),
        Passage(text: "self.refreshSharedCover(from: image)", places: ["Sources/ViewModels/PlayerViewModel+NowPlaying.swift": 3],
                otherwise: "the widget's cover does not follow the player's"),
        Passage(text: "if self.item?.id == stationID { self.refreshSharedCover(from: image) }", places: ["Sources/ViewModels/PlayerViewModel+NowPlaying.swift": 1],
                otherwise: "the widget gets the picture of a station that is gone"),
        Passage(text: "entry.snapshot?.coverTint.flatMap(Self.color(of:))", places: [continueWidget: 2], otherwise: "the widget passes over the colour of the cover"),
        Passage(text: "bottomComponents", only: continueWidget, otherwise: "the widget computes the colour itself"),
        Passage(text: ".frame(height: space.size.height * WidgetRows.bandCoverFraction(accessibilitySize: dynamicTypeSize.isAccessibilitySize)) .overlay(alignment: .top) { coverImage } .clipped()",
                places: [continueWidget: 1], otherwise: "the cover does not take its share of the small widget"),
        Passage(text: ".overlay { coverWithBand }", places: [continueWidget: 1], otherwise: "the playing half lays its text over the cover"),
        Passage(text: "if covered.count < PodcastQueueSnapshot.coveredCount {", places: ["Sources/Providers/PlayQueue.swift": 1],
                otherwise: "the queue leaves more covers than the widget shows"),
        Passage(text: "let name = WidgetCoverStore.upNext.name(for: id)", places: ["Sources/Providers/PlayQueue.swift": 1],
                otherwise: "the queue names its covers beside their store"),
        Passage(text: "if family == .systemMedium {", places: [upNextWidget: 1], otherwise: "the covers of the queue stand at another size"),
        Passage(text: "cover(it)", places: [upNextWidget: 1], otherwise: "the queue shows no covers"),
        Passage(text: "WidgetCovers.images(.upNext, named:", places: [upNextWidget: 1], otherwise: "the queue reads the covers of another widget"),
        Passage(text: "WidgetCovers.images(.continueRows, named:", places: [continueWidget: 1], otherwise: "the rows read the covers of another widget"),
    ]

    /// Lines of the fallbacks whose text names nothing of one case: the test
    /// that runs the fallback may read the line of a neighbour.
    private static let logLines: [Passage] = [
        Passage(text: "Logger.rss.error(\"PODCAST feed episodes: the server answered another shape\") throw APIError.invalidResponse",
                places: ["Sources/Networking/APIClient.swift": 1], otherwise: "feed episodes of another shape pass without a line"),
        Passage(text: "Logger.library.notice(\"LIBRARY start rows of another shape, rows from the pages: \\(FailureReason.of(error), privacy: .public)\") return LibrarySeed()",
                places: ["Sources/Networking/APIClient.swift": 1], otherwise: "start rows of another shape pass without a line"),
        Passage(text: "guard feed != nil || code != nil else { Logger.library.notice(\"FEEDAUTH round ends: neither a feed key nor a code stands\") return }",
                places: ["Sources/Networking/FeedAuthSync.swift": 1], otherwise: "a round without a key passes without a line"),
        Passage(text: "Logger.library.error(\"MUSICSTAMPS register unreadable: stored in another form, kept as it is, no stamp written\")",
                places: ["Sources/Models/MusicServerStamps.swift": 1], otherwise: "a register of another form passes without a line"),
        Passage(text: "Logger.library.error(\"DOWNLOADS file kept under its old ending, the rename failed: \\(FailureReason.of(error), privacy: .public)\")",
                places: ["Sources/Networking/DownloadManager.swift": 1], otherwise: "a rename that failed passes without a line"),
    ]
}
