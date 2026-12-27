// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// A decision that left the views for a pure function falls in that
    /// function alone. The function's own cases prove what it answers; this
    /// fence proves that the surfaces ask it: none of its callers is gone,
    /// and the bare form of the decision stands nowhere beside it.
    @Suite struct SurfaceDecisionFenceTests {
        struct Decision: Sendable, CustomTestStringConvertible {
            /// The call the surfaces make, with its arguments where one of
            /// them could be fixed by hand.
            let call: String
            /// How many surfaces ask.
            let callers: Int
            /// The file of the function: the one place of the bare forms.
            var home = ""
            /// The decision taken by hand, whitespace as one space.
            var bare: [String] = []
            var testDescription: String { call }

            func asks(in file: TreeFile) -> Int {
                file.squeezed.components(separatedBy: call).count - file.squeezed.components(separatedBy: "func " + call).count
            }

            func findings(_ files: [TreeFile]) -> [String] {
                let asked = files.reduce(0) { $0 + asks(in: $1) }
                let drift = asked == callers ? [] : ["\(call) stands \(asked) times, \(callers) in the table"]
                return drift + files.filter { $0.path != home }.flatMap { file in
                    bare.filter { file.squeezed.contains($0) }.map { "\(file.path) decides by hand: \($0)" }
                }
            }
        }

        static let decisions: [Decision] = [
            Decision(call: "BottomBarReserve.underPages(fullPlayerShown: isShowingFullPlayer, tabsBelow: !tabBarPlacement.isSide)", callers: 1, home: "Sources/Views/BottomBarInset.swift",
                     bare: ["BottomBarReserve.total("]),
            // A tap on the idle bar opens Up Next.
            Decision(call: "IdleMiniBar(fill: fill, title: idleTitle(fill), compact: barCollapsed, slim: tabBarPlacement.isSide, onOpenQueue: { showQueueSheet = true })", callers: 1),
            Decision(call: "MiniPlayerBar.airPlayMark(glyph: glyph, height: buttonHeight)", callers: 1, home: "Sources/Views/MiniPlayerBar.swift",
                     bare: ["\"airplay.audio\""]),
            Decision(call: "Text(Self.gainHint)", callers: 1),
            // The restore is the content, so it stands before the maintenance.
            Decision(call: "await AppHousekeeping.start(content: { await playerCoordinator.restoreAtColdStart(library: viewModel)", callers: 1, home: "Sources/ViewModels/AppHousekeeping.swift",
                     bare: ["AppHousekeeping.maintenance()", "AppHousekeeping.startServices()"]),
            Decision(call: "AppHousekeeping.sceneChanged(to: newPhase)", callers: 1),
            Decision(call: "case .row: if showsOffer(.row) { freeAudiobooksSection }", callers: 1, home: "Sources/Views/LibraryView.swift",
                     bare: ["FreeAudiobooksPage(playerCoordinator: playerCoordinator, embedded: true"]),
            Decision(call: "case .sections: if showsOffer(.sections) { OpenCatalogsHeading() FreeAudiobooksPage(", callers: 1),
            Decision(call: "TabBrowse.showsBooksOffer(form, rowVisible: catalogRowVisible, anySourceActive: AppStorageKeys.librivoxActive || AppStorageKeys.gutenbergSourceActive || AppStorageKeys.archiveBooksActive)", callers: 1),
            Decision(call: "@AppStorage(AppStorageKeys.freeAudiobooksEnabled) private var catalogRowVisible", callers: 1),
            Decision(call: "ChartsLoad.stands(appleActive: AppStorageKeys.appleCatalogEnabledValue, rowVisible: chartsRowVisible)", callers: 1),
            Decision(call: "@AppStorage(AppStorageKeys.rowBooksChartsVisible) private var chartsRowVisible", callers: 1),
            // The property itself, the drawn row and the question to Apple.
            Decision(call: "chartsStand", callers: 3),
            // Shown again, the charts load.
            Decision(call: ".task(id: ChartsLoad(chip: selectedChip, visible: chartsRowVisible))", callers: 2),
            // Every pool of shows comes from the one selection.
            Decision(call: "PodcastDirectorySelection.directory()", callers: 4),
            Decision(call: "BookPageItem.offersDownload(entry.id)", callers: 2),
            // The provider of the title, never the running session's.
            Decision(call: "any AudioProvider { router.provider(entry.id) }", callers: 1),
            Decision(call: "provider: detailProvider", callers: 1),
            Decision(call: "BookDetailLayout.of(", callers: 5),
            Decision(call: "DetailCoverSide.side(", callers: 3),
            Decision(call: "DetailCoverCard.form(", callers: 1),
            Decision(call: "BookPageItem.shown(entry: entry.item, detail: detail)", callers: 1),
            // The playlist takes the title the page shows.
            Decision(call: "BookPageItem.shown(entry: entry.item, detail: cached)", callers: 1),
            Decision(call: ".shelvedEntry(id:", callers: 2,
                     bare: ["viewModel.entries.first(where: { $0.id == itemId })"]),
            Decision(call: "knownStand(of: itemId) ?? shelvedEntry(id: itemId)?.progress?.currentTime", callers: 1),
            Decision(call: "BookRouteEntry.resolve(", callers: 1),
            Decision(call: "htmlPlainTextOrNil(info?.", callers: 2),
            Decision(call: "Text(htmlPlainText(description))", callers: 3),
            Decision(call: "BookGroupsScreen(", callers: 1),
            // A tile of the search opens the page, no level of its own.
            Decision(call: "case .group(let kind): onOpenLibraryPage(.groups(kind))", callers: 1),
            // In the wide form the chapters stand in place, without the link to them.
            Decision(call: "trailingSections(isHero: false, showsChapterLink: false)", callers: 1),
            Decision(call: "coordinator: coordinator, entry: entry, embedded: true)", callers: 1),
            // The gutters of the book page at the fold: its left column, the heading and the rows of the chapters.
            Decision(call: ".padding(.leading, 24) .padding(.trailing, FoldSplit.pageGutter)", callers: 1),
            Decision(call: ".padding(.leading, FoldSplit.pageGutter) .padding(.trailing, 20)", callers: 1),
            Decision(call: "EdgeInsets(top: 8, leading: FoldSplit.pageGutter, bottom: 8, trailing: 20)", callers: 1),
            Decision(call: "List { rows().rowsTakeTheFoldGutter() }", callers: 1),
            // The search says so before the page it opens is pushed, so back leads into it.
            Decision(call: "searchReturn.opensPage() push(route, to: selectedMediaType)", callers: 1),
            Decision(call: "LibraryListRoute.bookTabEntries.map", callers: 1),
            Decision(call: "NavigationLink(value: LibraryListRoute.localFiles)", callers: 1),
            Decision(call: ".padding(CardMetrics.cornerInset)", callers: 4,
                     bare: ["infoPill.padding(12)"]),
            Decision(call: ".padding(Self.edgePadding)", callers: 1),
            Decision(call: ".overlay(alignment: .topTrailing) { CardMarks(itemId: entry.id, lock: nil) }", callers: 1),
            Decision(call: "CardMarks(itemId: item.id, lock: PodcastSubscriptions.shared.lock(feedURL: feed))", callers: 1),
            // The two covers of the book page beside the hero stand as the card.
            Decision(call: "asCard: true", callers: 2),
            // The one bar under a cover: on the hero card and under the book cover.
            Decision(call: "CoverProgressBar(", callers: 2),
            // The book page and the full player stand in the frame at the fold.
            Decision(call: "FoldColumns { column in", callers: 2),
            // The settings, a shelf of the start page, and the two frames built on it.
            Decision(call: "FoldColumns { _ in", callers: 4),
            Decision(call: "CardStatusLine(text:", callers: 2),
            Decision(call: "CardStatusLine.bookText(", callers: 2,
                     bare: ["lastPlayedText"]),
            Decision(call: "CardStatusLine.episodeText(", callers: 3),
            Decision(call: "CardStatusLine.lastHeard(", callers: 1,
                     bare: ["lastUpdate / 1000"]),
            Decision(call: "StandardCoverMarks(", callers: 11),
            Decision(call: "StandardCoverMarks(kind: kind,", callers: 7),
            // A tile takes its kind from the row it stands in.
            Decision(call: "@Environment(\\.coverGlyphKind) private var kind", callers: 6),
            Decision(call: ".overlay(alignment: .topTrailing) { StandardCoverMarks(kind: kind, lock: lock, availability: unavailable ? .offline : nil,", callers: 1),
            Decision(call: ".overlay(alignment: .topTrailing) { StandardCoverMarks(lock: lock, availability: unavailable ? .offline : nil,", callers: 1),
            Decision(call: ".overlay(alignment: .topTrailing) { StandardCoverMarks(lock: lock, coverSide: size) }", callers: 1),
            Decision(call: "CoverGlyphs.marks(hasKind: kind != nil, locked: (lock ?? .none) != .none, availability: availability,", callers: 1),
            Decision(call: "StandardCoverMarks(kind: kind, availability: CoverAvailability.of(failed: failed,", callers: 1),
            Decision(call: "Circle().fill(GlyphTone.shade) Circle().fill(GlyphTone.fill)", callers: 1),
            Decision(call: "fill: GlyphTone.fill, shade: GlyphTone.shade, glyphAfterTitle: true", callers: 1),
            // A tile measures its shorter side: a cover pressed out of square has no more room.
            Decision(call: ".onGeometryChange(for: CGFloat.self) { min($0.size.width, $0.size.height) } action: { coverSide = $0 }", callers: 4),
            Decision(call: "OfflineUnavailableBadge(size: .row)", callers: 1),
            // A failed download and a refused feed.
            Decision(call: "Circle().fill(GlyphTone.alert)", callers: 2),
            Decision(call: "ServiceKeyTrust.meeting(", callers: 2),
            Decision(call: "Self.line(of: heldKey)", callers: 1),
            Decision(call: "Self.words(forHeld: change.held)", callers: 1),
            Decision(call: "case .keyPinUnreadable: setStatus(String(localized: \"The stored key of this service cannot be read right now. Try again in a moment. Your password was not sent.\"), isError: true)", callers: 1),
            Decision(call: "Self.title(editing: editing?.name, addsShow: show != nil)", callers: 1),
            Decision(call: "Text(Self.label(of: .newestPerShow)).tag(PodcastFolderStart.newestPerShow)", callers: 1),
            Decision(call: "Text(Self.label(of: .allUnheard)).tag(PodcastFolderStart.allUnheard)", callers: 1),
            Decision(call: "SmartFolderSettingsSection(", callers: 1),
            Decision(call: "SmartFolderSheet(", callers: 2),
            Decision(call: ".navigationTitle(Text(\"Suggestions\"))", callers: 1),
            // The switch shows the hint, the key says it is dismissed.
            Decision(call: "AppSwitch(isOn: Binding(get: { !hintDismissed }, set: { hintDismissed = !$0 }))", callers: 1),
            Decision(call: "@AppStorage(AppStorageKeys.smartFoldersHintDismissed) private var hintDismissed", callers: 2),
            Decision(call: "RowHeading(title: \"Downloads list\"", callers: 2,
                     bare: ["downloadedExpanded"]),
            Decision(call: "LibriVoxTargets.of(", callers: 1),
            Decision(call: "keyField: apiKey", callers: 1),
            Decision(call: "Self.hasCredentials(viewModel.loginMode, username: viewModel.username, password: viewModel.password, token: viewModel.apiToken)", callers: 1),
            Decision(call: "Self.typedAccount(email: email, password: password)", callers: 1),
            Decision(call: "switch ContinueGround.of(family, face: face) { case .clear: Color.clear case .cover: coverBackground case .system: Color(.systemBackground) }", callers: 1),
            Decision(call: "WidgetRows.splitsWhilePlaying(isMedium: family == .systemMedium, isPlaying: snapshot.isPlaying, accessibilitySize: accessibility, besideCount: beside.count)", callers: 1),
            // Beside the playing half the rows give their covers to the titles.
            Decision(call: "if let split = playingSplit { HStack(spacing: 12) { playingHalf(split.snapshot) rowsFace(split.beside, covers: false) } }", callers: 1),
            Decision(call: "WidgetRows.besidePlaying(entry.homeRows, playing: snapshot.itemId, layout: entry.layout, accessibilitySize: accessibility)", callers: 1),
            Decision(call: "WidgetRows.rowHeight(available: space.size.height, rows: rows.count, spacing: spacing)", callers: 1),
            // Every row takes the height of the rule, and nothing stands under the last one.
            Decision(call: "VStack(alignment: .leading, spacing: spacing) { ForEach(rows, id: \\.itemId) { row in sourceRow(row, coverSide: side) .frame(height: height) } } } } .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)", callers: 1),
            // White over the cover, at the bottom of the widget.
            Decision(call: "Text(snapshot.title) .font(.subheadline.bold()) .foregroundStyle(.white) .lineLimit(2)", callers: 1),
            Decision(call: ".frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)", callers: 2),
            Decision(call: "WidgetRows.rowCoverSide(rowHeight: height, isLarge: family == .systemLarge, covers: covers, accessibilitySize: dynamicTypeSize.isAccessibilitySize)", callers: 1),
            Decision(call: "FoldSplit.columns(", callers: 1),
            Decision(call: "PlayerGrabHandle.top(topInset: topInset)", callers: 1),
            Decision(call: "PlayerGrabHandle.coverTop(topInset: topInset)", callers: 1),
            // The square cover of the full player and the bar under it take one width.
            Decision(call: "PlayerFit.uprightCover( barWidth: area.size.width - 2 * PlayerDismissZones.scrubberInset, areaHeight: area.size.height)", callers: 1),
            Decision(call: ".onChange(of: side, initial: true) { _, side in uprightCoverSide = side }", callers: 1),
            Decision(call: ".frame(width: maxSide, height: maxSide) .clipped() .coverCard()", callers: 1),
            Decision(call: "CoverFitting(image: image, pixelSize: pixels, backdrop: .blurredSelf)", callers: 3),
            // At the fold, side by side and upright.
            Decision(call: "cover(maxSide:", callers: 3),
            // What does not fit never widens the player and moves its side column.
            Decision(call: ".padding(columnPlacement?.edge ?? [], columnPlacement?.strip ?? 0) .frame(width: geo.size.width, height: geo.size.height)", callers: 1),
            Decision(call: ".frame(maxWidth: uprightCoverSide.flatMap(PlayerFit.uprightBar) ?? .infinity)", callers: 1),
            Decision(call: "PlayerFit.sideBySideCover(", callers: 1),
            Decision(call: "DetailButtonRow.form(", callers: 1),
            Decision(call: "FoldOrientation.uprightOnly(hingeClosed: hingeClosed)", callers: 1),
            Decision(call: "UIHingeInteraction {", callers: 1),
            // The hinge moved: the system asks the scene again.
            Decision(call: "self.hingeClosed = closed windowScene?.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()", callers: 1),
            // The scrim lies between the glass and what it carries.
            Decision(call: "content .background(shape.fill(Color.black.opacity(GlassScrim.opacity(dark: isDark)))) .compositingGroup() .glassEffect(.regular, in: shape)", callers: 2),
            Decision(call: "GridColumns.layout(", callers: 1),
            // The tile takes the width of its column, not its own default.
            Decision(call: "HomeRecentlyAddedTile(item: item, playerCoordinator: playerCoordinator, libraryViewModel: libraryViewModel, width: cardWidth)", callers: 1),
            // The token is made of contents alone: no count, and not the tab, which would compute the rows at every switch.
            Decision(call: "private var recomputeToken: String { HomeRecomputeToken.make( entryIds: libraryViewModel.entries.map(\\.id), continueEntries: libraryViewModel.continueListening.map { ($0.id, $0.progress?.lastUpdate ?? 0) }, recentlyAddedIds: libraryViewModel.recentlyAdded.map(\\.id), queueIds: queue.shownIds, recommendationsEnabled: recommendationsEnabled, rediscoverEnabled: rediscoverRowVisible, hiddenRevision: hiddenRevision, showFeeds: subs.shows.map(\\.feedURL), revision: revision.value) }", callers: 1),
            Decision(call: "HomeSections.turnedAway(startedMusic)", callers: 1, home: "Sources/Models/HomeSections.swift",
                     bare: ["!HomeSections.continueAccepts("]),
            Decision(call: "HomeSections.continueRanking(books: books, episodes: episodesShown)", callers: 1),
            Decision(call: "ListenAgainFetch.planPass(", callers: 1,
                     bare: ["subtracting(knownAlbumIds).sorted().compactMap"]),
            Decision(call: "ListenAgainFetch.fetchPass(", callers: 1),
            Decision(call: "HOME listenAgain started=\\(pendingStarted.count, privacy: .public)", callers: 1),
            Decision(call: "HomeSections.resolveStarted(", callers: 1),
            // A late answer reaches the row by the late store.
            Decision(call: "LateMusicValues.shared.addRecentAlbums(late.compactMap(resolve))", callers: 1),
            Decision(call: "InOrderLoads.all(", callers: 11),
            Decision(call: "BrowseMix.musicPlaceholder(for: item.id, started: ListeningStore.startedForm(item.id))", callers: 1),
            Decision(call: "Label(kind.label, systemImage: kind.glyphKind.systemImage)", callers: 1),
            Decision(call: "NextStepsRules.absDestination(isLoggedIn: authViewModel.isLoggedIn)", callers: 1),
            Decision(call: "case .loginForm: return AnyView(ABSLoginPage(", callers: 1),
            Decision(call: "case .sourcePage: return AnyView(ABSSourceView(", callers: 1),
            // Settings hand out the source page, which carries the form behind its button.
            Decision(call: "private func absPage() -> AnyView { AnyView(ABSSourceView(", callers: 1),
            Decision(call: "HomeAndAwayGuidePage()", callers: 1),
            Decision(call: "Text(\"**Split DNS.", callers: 1),
            Decision(call: "Text(\"**A VPN such as Tailscale", callers: 1),
            Decision(call: "Text(\"**A reverse proxy.", callers: 1),
            Decision(call: "PlayerViewModel.chooseSkipInterval(newValue, for: .spokenWord, running: coordinator.viewModel)", callers: 1, home: "Sources/ViewModels/PlayerViewModel.swift",
                     bare: ["AppStorageKeys.skipIntervalValue ="]),
            Decision(call: "PlayerViewModel.chooseSkipInterval(newValue, for: .music, running: coordinator.viewModel)", callers: 1, home: "Sources/ViewModels/PlayerViewModel.swift",
                     bare: ["AppStorageKeys.musicSkipIntervalValue ="]),
            // The page of the rows and the recommendations in Settings write a row through the one path.
            Decision(call: "AppRows.setVisible(row, newValue, note:", callers: 2),
            Decision(call: "ForEach(PlaybackSkip.options(for: .music)", callers: 1),
            // The root and the leaf that keeps its own scheme.
            Decision(call: ".noScrollBars()", callers: 2),
            Decision(call: "MetricRecord.shown(", callers: 1),
            Decision(call: "playable: !textOnly", callers: 1),
            Decision(call: "Tap.of(isPlaying: isPlayingThis, isCurrent: isCurrent, playable: playable, restarts: podcastRestartsOnPlay(item))", callers: 1),
            Decision(call: "PlayerToolRule.rowButtons(isLiveStream: viewModel.isLiveStream, isMusic: viewModel.isMusicItem, toolsAtSide: toolsAtSide)", callers: 1),
            // Each button of the row draws the control of its name.
            Decision(call: "if buttons.contains(.speed) { SpeedMenu(viewModel: viewModel, valueOnly: toolsAsSymbols) .frame(maxWidth: .infinity) }", callers: 1),
            Decision(call: "if buttons.contains(.queue) { queueControl .frame(maxWidth: .infinity) }", callers: 1),
            Decision(call: "if buttons.contains(.repeats) { RepeatButton(iconOnly: toolsAsSymbols) .frame(maxWidth: .infinity) }", callers: 1),
            Decision(call: "if buttons.contains(.sleepTimer) { SleepTimerMenu(viewModel: viewModel, columnCell: toolsAsSymbols, onPlayer: true) .frame(maxWidth: .infinity) }", callers: 1),
            Decision(call: "if buttons.contains(.sound) { EffectsButton(viewModel: viewModel, iconOnly: toolsAsSymbols) .frame(maxWidth: .infinity) }", callers: 1),
            Decision(call: "if buttons.contains(.more) { moreMenu .frame(maxWidth: .infinity) }", callers: 1),
            Decision(call: "ForEach(PlayerToolRule.menuTools(isMusic: viewModel.isMusicItem, tools: tools), id: \\.self) { control(for: $0) }", callers: 1),
            Decision(call: "ForEach(PlayerToolRule.glyphTools(tools), id: \\.self) { control(for: $0) }", callers: 1),
            // Every tool opens the control of its name.
            Decision(call: "switch tool { case .queue: queueControl case .bookmarks: bookmarksControl case .lyrics: lyricsControl case .transcript: transcriptControl case .driveMode: driveModeControl case .markFinished: markFinishedControl case .playlist: playlistControl case .source: catalogSourceControl }", callers: 1),
            Decision(call: "moreTools } label: { Label(\"More\", systemImage: \"ellipsis.circle\") }", callers: 1),
            // The menu offers the parts of a title that has some.
            Decision(call: "if hasChapterEntry { Button { showChapters = true } label: {", callers: 1),
            Decision(call: "Group { glyphTools SleepTimerMenu(viewModel: viewModel, columnCell: true) }", callers: 1),
            Decision(call: "PlayerHeaderRule.subtitleOpensParts(isFallback: viewModel.chaptersAreFallback, hasParts: hasChapterEntry)", callers: 1),
            // The line of the part and the counter both open the parts.
            Decision(call: "hasParts: hasChapterEntry) { partsLine {", callers: 2),
            Decision(call: "Button { showChapters = true } label: { content() }", callers: 1),
            Decision(call: "PlayerHeaderRule.showsCounter(isFallback: viewModel.chaptersAreFallback, hasParts: hasChapterEntry)", callers: 1),
            Decision(call: "PlayerHeaderRule.keepsOnlyTimeLeft(accessibilitySize: isAccessibilitySize, durationsEstimated: viewModel.durationsEstimated)", callers: 1),
            Decision(call: "(shortLine ? Text(verbatim: left) : whole)", callers: 1),
            // VoiceOver hears the end too where the line keeps only the time left.
            Decision(call: ".accessibilityLabel(whole)", callers: 1),
            Decision(call: "PlayerDismissZones.noticeSlot( controlsFrame: controlsFrame, container: proxy.size, topInset: topInset, bottomInset: bottomInset, pillHeight: noticePillHeight)", callers: 1),
            // The answer that places the pill tells the controls whether it has room.
            Decision(call: ".onChange(of: slot != nil, initial: true) { _, hasRoom in pillHasRoom = hasRoom }", callers: 1),
            Decision(call: "ControlsNoticeLines(notices: coordinator.notices, error: viewModel.errorMessage)", callers: 1),
            Decision(call: ".environment(\\.noticePillHasRoom, pillHasRoom)", callers: 1),
            // The scrubber and the live row stand clear of the side strips.
            Decision(call: ".padding(.horizontal, PlayerDismissZones.scrubberInset)", callers: 2),
            // An episode row keeps the page's margin.
            Decision(call: ".padding(.horizontal, FoldSplit.pageGutter)", callers: 1,
                     bare: [".padding(.horizontal, 12) .padding(.vertical, 10)"]),
        ]

        @Test("a decision of the surfaces falls in its one function, and every surface asks it", arguments: decisions)
        func everySurfaceAsks(decision: Decision) throws {
            let files = try Tree.shared.shipped().filter { file in
                file.squeezed.contains(decision.call) || decision.bare.contains { file.squeezed.contains($0) }
            }
            // One caller answers by itself; one surface decides by hand.
            let asking = try #require(files.first { decision.asks(in: $0) > 0 })
            let silent = TreeFile(path: asking.path, text: asking.squeezed.replacingOccurrences(of: decision.call, with: "fixed("))
            let byHand = decision.bare.map { TreeFile(path: "Sources/Views/Planted.swift", text: $0) }
            // A new caller joins the table, so it never hides a lost one.
            let another = TreeFile(path: "Sources/Views/Planted.swift", text: decision.call)
            Fence.wholeSet(files, offenders: [silent, another] + byHand) { decision.findings($0) }
        }
    }
}
