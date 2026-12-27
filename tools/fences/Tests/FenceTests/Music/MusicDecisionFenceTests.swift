// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The decisions of the music surfaces fall in functions with a test of
    /// their own. This fence holds the wire: who asks each of them, with
    /// what, and what a view does with the answer.
    @Suite struct MusicDecisionFenceTests {
        /// What a view does with an answer: a passage of its code, every run
        /// of whitespace as one space, and how often it stands in which file.
        struct Passage {
            let text: String
            let stands: [String: Int]
            init(_ text: String, _ stands: [String: Int]) { self.text = text; self.stands = stands }
        }

        private static let pages = "Sources/Views/Music/MusicLibraryPages.swift"
        private static let archive = "Sources/Views/Music/ArchiveMusicPages.swift"
        private static let tab = "Sources/Views/Music/MusicView.swift"
        private static let tabModel = "Sources/Views/Music/MusicViewModel.swift"
        private static let album = "Sources/Views/Music/MusicAlbumView.swift"
        private static let card = "Sources/Views/Music/PlaylistCard.swift"
        private static let ownList = "Sources/Views/Music/OwnListTile.swift"
        private static let browse = "Sources/Views/Music/MusicBrowseViews.swift"
        private static let addSheet = "Sources/Views/Music/AddToPlaylistSheet.swift"
        private static let search = "Sources/Views/SearchScreen.swift"
        private static let home = "Sources/Views/HomeView.swift"
        private static let mixed = "Sources/Views/MixedMediaPage.swift"
        private static let car = "Sources/CarPlay/CarPlaySceneDelegate.swift"
        private static let library = "Sources/Views/LibraryView.swift"
        private static let gpodderPage = "Sources/Views/GPodderSettingsView.swift"
        private static let jellyfinPage = "Sources/Views/JellyfinSourceView.swift"
        private static let subsonicPage = "Sources/Views/SubsonicSourceView.swift"
        private static let address = "Sources/Views/CredentialFields.swift"
        private static let show = "Sources/Views/Podcasts/PodcastShowSettingsSheet.swift"
        private static let scope = "Sources/Views/MediaAvailabilityScope.swift"
        private static let rows = "Sources/ViewModels/SharedRows.swift"
        private static let housekeeping = "Sources/ViewModels/AppHousekeeping.swift"
        private static let recentRow = "Sources/Models/RecentlyPlayedRow.swift"
        private static let detailPlan = "Sources/Models/DetailLoadPlan.swift"
        private static let sourceRule = "Sources/Models/MusicSourceRule.swift"
        private static let destination = "Sources/Models/PlaylistDestination.swift"

        // MARK: Who asks, and with what

        static let decisions: [OneDecision] = [
            // What a failed page says, and whether an answer still counts.
            OneDecision("LoadFailedView.saysNextPage(", in: "Sources/Views/LoadFailedView.swift", askedIn: [
                archive: [#"LoadFailedView.saysNextPage(failed: loadFailed, showsNothing: rows.values.allSatisfy(\.isEmpty))"#,
                          "LoadFailedView.saysNextPage(failed: loadFailed, showsNothing: items.isEmpty)",
                          "LoadFailedView.saysNextPage(failed: loadFailed, showsNothing: items.isEmpty)"],
                "Sources/Views/CatalogSourcePage.swift": ["LoadFailedView.saysNextPage(failed: loadFailed, showsNothing: items.isEmpty)"],
                pages: ["LoadFailedView.saysNextPage(failed: errorText != nil, showsNothing: songs.isEmpty)",
                        "LoadFailedView.saysNextPage(failed: failure != nil, showsNothing: albums.isEmpty && songs.isEmpty)",
                        "LoadFailedView.saysNextPage(failed: loadFailed, showsNothing: items.isEmpty)"],
            ]),
            OneDecision("MusicPageLoad.superseded(", in: "Sources/Views/Music/MusicPageBody.swift", askedIn: [
                pages: [#"MusicPageLoad.superseded("jamendo shelf", runs.isCurrent(run))"#],
                tabModel: [#"MusicPageLoad.superseded("albums offset=\(offset)", isCurrent())"#,
                           #"MusicPageLoad.superseded("albums", isCurrent())"#,
                           #"MusicPageLoad.superseded("albums", isCurrent())"#,
                           #"MusicPageLoad.superseded("music shelves", isCurrent())"#],
            ]),
            // What the album page shows first, and what a refresh may replace.
            OneDecision("DetailLoadPlan.decide(", in: detailPlan, askedIn: [
                album: ["DetailLoadPlan.decide(hasStored: stored != nil, isConnected: isOnline)"],
            ]),
            OneDecision("DetailLoadPlan.adopts(", in: detailPlan, askedIn: [
                album: ["DetailLoadPlan.adopts(fetchedTrackCount: list.chapters.count, storedTrackCount: stored.map { Self.trackList(of: $0).chapters.count }, emptiedHere: emptied || Self.removedHere[item.id] != nil)"],
            ]),
            OneDecision("MusicPopularity.bars(", in: "Sources/Models/MusicModels.swift", askedIn: [
                album: ["MusicPopularity.bars(playCounts: music.trackPlayCounts(forItemId: item.id))"],
            ]),
            // The menus of a tile. Their own file asks them too: see the passages.
            OneDecision("CollectionMenuItems.catalog(", in: tab, askedIn: [
                "Sources/Views/BrowseRow.swift": ["CollectionMenuItems.catalog(item, playerCoordinator: playerCoordinator)"],
            ]),
            OneDecision(".musicItemMenu(", in: tab, askedIn: [
                browse: [".musicItemMenu(item: entry.item, playerCoordinator: playerCoordinator)"],
                pages: [".musicItemMenu(item: entry.item, playerCoordinator: playerCoordinator)"],
            ]),
            // Which rows stand, and what a tile of them can take out.
            OneDecision("SharedRows.listenAgain(", in: rows, askedIn: [
                car: ["SharedRows.listenAgain(albums: recent, continued: continued, limit: Int(CPMaximumNumberOfGridImages))"],
                home: ["SharedRows.listenAgain(albums: recentMusicItems, continued: Set(continueIds), limit: limit)"],
                mixed: ["SharedRows.listenAgain(albums: listenAgainAlbums, continued: Set(continueIds), limit: Self.listenAgainLimit)"],
            ]),
            OneDecision("SharedRows.listenAgainTile(", in: rows, askedIn: [
                home: ["SharedRows.listenAgainTile(id)", "SharedRows.listenAgainTile(id, album: item)"],
                mixed: ["SharedRows.listenAgainTile(id)", "SharedRows.listenAgainTile(id, album: item)"],
            ]),
            OneDecision("SharedRows.musicHeard(", in: rows, askedIn: [
                car: ["SharedRows.musicHeard(shelf: answer.value ?? [])",
                      "SharedRows.musicHeard(shelf: await recentAlbums().value ?? [])"],
                tab: ["SharedRows.musicHeard(shelf: vm.recent)"],
            ]),
            OneDecision("SharedRows.musicRecentlyPlayed(", in: rows, askedIn: [
                car: ["SharedRows.musicRecentlyPlayed(heard: recent)"],
                tab: ["SharedRows.musicRecentlyPlayed(heard: heardMusic)"],
            ]),
            OneDecision("SharedRows.musicPlaylists(", in: rows, askedIn: [
                car: ["SharedRows.musicPlaylists(server: answer.value ?? [])",
                      "SharedRows.musicPlaylists(server: lists.value ?? [])"],
                browse: ["SharedRows.musicPlaylists(server: playlists, router: router)"],
                tab: ["SharedRows.musicPlaylists(server: sortedPlaylists, router: router)"],
            ]),
            OneDecision("LateMusicValues.merged(", in: "Sources/Providers/LateMusicValues.swift", askedIn: [
                rows: ["LateMusicValues.merged(shelf: shelf, started: LateMusicValues.shared.recentAlbums)"],
            ]),
            OneDecision("RecentlyPlayedRow.merged(", in: recentRow, askedIn: [
                rows: [#"RecentlyPlayedRow.merged( albums: heard.map(\.id), albumTimes: RecentlyPlayedRow.shelfMoments(heard, server: LateMusicValues.shared.progress, positions: positions, plays: PlaylistPlaysStore.moments()), continued: [], stations: [], stationTimes: [:], catalog: tracks.map(\.id), catalogTimes: RecentlyPlayedRow.catalogTimes(tracks), limit: Int.max)"#,
                       #"RecentlyPlayedRow.merged( albums: ids, albumTimes: albumTimes, continued: continued, stations: RadioStore.recents().map(\.id), stationTimes: stationTimes, catalog: tracks.map(\.id), catalogTimes: catalogTimes, ownLists: heardLists, limit: limit)"#],
            ]),
            OneDecision("RecentlyPlayedRow.shelfMoments(", in: recentRow, askedIn: [
                rows: ["RecentlyPlayedRow.shelfMoments(heard, server: LateMusicValues.shared.progress, positions: positions, plays: PlaylistPlaysStore.moments())",
                       "RecentlyPlayedRow.shelfMoments(heard, server: LateMusicValues.shared.progress, positions: positions, plays: plays)"],
            ]),
            // The search under music.
            OneDecision("MusicSourceRule.searchChoice(", in: sourceRule, askedIn: [
                search: ["MusicSourceRule.searchChoice(musicServer, scope: scope, among: router.musicServers())"],
            ]),
            OneDecision("MusicSourceRule.offersSearchChoice(", in: sourceRule, askedIn: [
                search: ["MusicSourceRule.offersSearchChoice(scope: scope, isQueryActive: isQueryActive, among: servers)"],
            ]),
            OneDecision("SearchEmptyLine.of(", in: "Sources/Models/SearchModels.swift", askedIn: [
                search: ["SearchEmptyLine.of(libraryEmpty: unnarrowed.isEmpty, shownEmpty: own.isEmpty, narrowed: narrowedServer != nil, searching: model.isSearching, allSourcesFailed: model.allSourcesFailed)"],
            ]),
            // The name of the server a title comes from.
            OneDecision(".musicSourceLabel(forItemId:", in: "Sources/AppSession.swift", askedIn: [
                car: [".musicSourceLabel(forItemId: item.id)"],
                "Sources/Views/ItemRouterEnvironment.swift": [".musicSourceLabel(forItemId: $0)"],
                addSheet: [".musicSourceLabel(forItemId:)"],
            ]),
            OneDecision("PlaylistCardSource.server(", in: card, askedIn: [
                rows: ["PlaylistCardSource.server($0, sourceLabel: router.sourceLabel($0.itemId))"],
            ]),
            // The sentences beside the playlists.
            OneDecision("MaerPlaylistFooter.text(", in: destination, askedIn: [
                pages: ["MaerPlaylistFooter.text(anyMusicServer: !PlaylistPresenter.servers(for: []).isEmpty, routine: playlist.isRoutine)"],
            ]),
            OneDecision("PlaylistOnlyMaerSentence.text(", in: destination, askedIn: [
                addSheet: ["PlaylistOnlyMaerSentence.text(namedServer: namedServer, anyMusicServer: !PlaylistPresenter.servers(for: []).isEmpty)"],
            ]),
            // The sign-in at a server, and the move of the ids after it.
            OneDecision("CleartextConsent.asksOnCommit(", in: "Sources/Models/CleartextConsent.swift", askedIn: [
                address: ["CleartextConsent.asksOnCommit(text)"],
            ]),
            OneDecision("JellyfinQuickConnect.run(", in: "Sources/Networking/JellyfinQuickConnect.swift", askedIn: [
                jellyfinPage: [#"JellyfinQuickConnect.run( look: { await client.quickConnectAnswer(secret: start.secret) }, finish: { await JellyfinProvider.finishQuickConnect(client: client, secret: start.secret) { user in Self.keep(serverURL: address, username: user, password: "") } }, wait: { try await JellyfinQuickConnect.waitBetweenLooks() })"#],
            ]),
            OneDecision("NavidromeRekeyRun.runIfDue(", in: "Sources/Networking/NavidromeRekeyRun.swift", askedIn: [
                housekeeping: [#"NavidromeRekeyRun.runIfDue(by: "maintenance")"#],
            ]),
        ]

        @Test("every decision of the music surfaces is asked where it is shown, with what the view holds, and nowhere the table does not know")
        func everyDecisionIsAsked() throws {
            let files = try Tree.shared.sources()
            for decision in Self.decisions { try Fence.decision(decision, in: files) }
        }

        // MARK: What a view does with the answer

        // STOCK WITHOUT SINGLE REASONS: each number is how often the passage
        // stands in that file; the comment above a group says what it holds.
        static let passages: [Passage] = [
            // A failed next page is said under what the list shows.
            Passage(#"LoadFailedView.saysNextPage(failed: errorText != nil, showsNothing: songs.isEmpty) { LoadFailedView(form: .line, sentence: "Could not load more.")"#, [pages: 1]),
            Passage(#"LoadFailedView.saysNextPage(failed: failure != nil, showsNothing: albums.isEmpty && songs.isEmpty) { LoadFailedView(form: .line, sentence: "Could not load more.")"#, [pages: 1]),
            Passage(#"LoadFailedView.saysNextPage(failed: loadFailed, showsNothing: items.isEmpty) { LoadFailedView(form: .line, sentence: "Could not load more.")"#,
                    [pages: 1, archive: 2, "Sources/Views/CatalogSourcePage.swift": 1]),
            Passage(#"LoadFailedView.saysNextPage(failed: loadFailed, showsNothing: rows.values.allSatisfy(\.isEmpty)) { LoadFailedView(form: .line, sentence: "Could not load more.")"#, [archive: 1]),
            Passage("let missing = Self.missing(in: rows)", [archive: 1]),
            Passage(#"if MusicPageLoad.superseded("jamendo shelf", runs.isCurrent(run)) { return }"#, [pages: 1]),
            // Each list of a genre carries the failure of its own next page.
            Passage("albumList.failure ?? songList.failure", [pages: 1]),
            Passage("albumList = Self.landed(outcome, on: held)", [pages: 1]),
            Passage("songList = Self.landed(outcome, on: held)", [pages: 1]),
            // A row of an album or playlist takes its song from the detail
            // when the server does not name it, and says when neither does.
            Passage("await trackEntry(index)", [album: 3]),
            // The album page: the stored detail, the page offline, a refusal, the bars.
            Passage("let stored = albumDownloads.loadCachedDetail(forItemId: item.id)", [album: 1]),
            Passage("case .offlineMissing: loadFailure = .offline", [album: 1]),
            Passage(#"EmptyStateView("Not available offline""#, [album: 1]),
            Passage("guard plan.failureIsThePages else {", [album: 1]),
            Passage("if let refusal { actionRefusal = refusal } else { dismissView() }", [album: 1]),
            Passage("try await music.setStar(itemId: item.id, starred: target) }) { starred = !target actionRefusal = refusal }", [album: 1]),
            Passage("let bars = popularity", [album: 1]),
            Passage("bars: bars.indices.contains(index) ? bars[index] : 0", [album: 1]),
            // The one menu of a collection: who draws it, and each entry.
            Passage("CollectionMenuItems(", [card: 1, ownList: 1, tab: 2]),
            Passage(".musicItemMenu(item: item, playerCoordinator: playerCoordinator, isAlbum: true)", [tab: 1]),
            Passage("if isAlbum { CollectionMenuItems( playerCoordinator: playerCoordinator, itemId: item.id, isPlayable: isPlayable, play: { await playerCoordinator.open(item: item) }, queuePool: { await UpNextDoor.pool(for: item) }, songs: { await CollectionSongs.serverPool(item.id) }, knownTitles: [item.id: item.title], details: { pushRoute(.album(item)) })", [tab: 1]),
            // The card of a server playlist offers to play what its cover does not dim.
            Passage("MediaAvailabilityScope(itemId: source.id, anyOf: source.downloadIds) { unavailable, _ in CollectionMenuItems( playerCoordinator: playerCoordinator, itemId: source.id, isPlayable: offersShuffle && (source.isDeviceList || !unavailable), play: { await source.open(playerCoordinator) }, queuePool: source.shufflePool, songs: source.shuffleDraw, addPool: source.shufflePool,", [card: 1]),
            Passage(#".contextMenu { CollectionMenuItems( playerCoordinator: playerCoordinator, itemId: source.id, isPlayable: PlaylistPresentation.offersShuffle(trackCount: source.songCount), play: { await source.open(playerCoordinator) }, queuePool: source.shufflePool, songs: source.shuffleDraw, addPool: source.shufflePool,"#, [ownList: 1]),
            Passage(".contextMenu { CollectionMenuItems.catalog(item, playerCoordinator: playerCoordinator)", [tab: 1, "Sources/Views/BrowseRow.swift": 1]),
            Passage(#"ForEach(entries, id: \.self) { button(for: $0) }"#, [tab: 1]),
            Passage(#"case .play: Button { Task { await play() } } label: { Label("Play", "#, [tab: 1]),
            Passage(#"case .playNext: Button { Task { await Self.queueUp(queuePool, next: true, in: queue, isOnline: isOnline, coordinator: playerCoordinator) } } label: { Label("Play Next", "#, [tab: 1]),
            Passage(#"case .playLast: Button { Task { await Self.queueUp(queuePool, next: false, in: queue, isOnline: isOnline, coordinator: playerCoordinator) } } label: { Label("Play Last", "#, [tab: 1]),
            Passage("case .shuffle: ShufflePlayButton(playerCoordinator: playerCoordinator, style: .menuItem, pool: songs)", [tab: 1]),
            Passage("case .addToPlaylist: AddToPlaylistButton(itemId: itemId, knownTitles: knownTitles, resolve: resolveEntries)", [tab: 1]),
            Passage("case .catalogDetails: if let catalogDetails { CatalogDetailsButton(itemId: catalogDetails) }", [tab: 1]),
            Passage(#"case .details: if let details { Button { details() } label: { Label("Details", "#, [tab: 1]),
            Passage("case .download: downloadEntry", [tab: 1]),
            Passage("var downloadEntry: some View { if let musicDownload { MusicDownloadMenuItems(itemId: musicDownload) }", [tab: 1]),
            Passage("case .removeFromListenAgain: ListenAgainRemoveButton()", [tab: 1]),
            // A tile of Listen Again carries what takes it out of the row.
            Passage(".modifier(ListenAgainRemove(tile: SharedRows.listenAgainTile(id)))", [home: 1, mixed: 1]),
            Passage(".modifier(ListenAgainRemove(tile: SharedRows.listenAgainTile(id, album: item)))", [home: 1, mixed: 1]),
            Passage("tile.remove()", ["Sources/Views/ListenAgainRemove.swift": 1]),
            // The rows draw again when Start resolves heard music late.
            Passage("@ObservedObject private var lateMusic = LateMusicValues.shared", [tab: 1, home: 1]),
            // The speed of a show is loaded as it is stored, not as it is shown.
            Passage("rate = AppStorageKeys.float(AppStorageKeys.podcastShowRate(showId))", [show: 1]),
            Passage("Self.selection(of: $rate)", [show: 1]),
            Passage("selection: speedSelection", [show: 1]),
            // The search: one server's silence is not the library's.
            Passage("let own = Self.narrowed(unnarrowed, to: narrowedServer)", [search: 1]),
            Passage("let autoCatalog = emptyLine == .library", [search: 1]),
            Passage("if emptyLine == .server, !model.ownFailed, let chosen = narrowedServer,", [search: 1]),
            Passage("MusicServerRow(servers: servers, chosen: narrowedServer) { musicServer = $0 }", [search: 1]),
            // The one capsule question, and the rows that draw its answer.
            Passage("router.sourceLabel(", [rows: 1, "Sources/Views/PlayQueueRow.swift": 1, search: 2, pages: 2, tab: 1, browse: 1, album: 1]),
            Passage("router.sourceLabel(item.id)", ["Sources/Views/PlayQueueRow.swift": 1, tab: 1, album: 1]),
            Passage("router.sourceLabel(artist.itemId)", [search: 1, browse: 1]),
            Passage("router.sourceLabel(result.id)", [search: 1]),
            Passage("router.sourceLabel(entry.item.id)", [pages: 1]),
            Passage("router.sourceLabel(id)", [pages: 1]),
            Passage("if let sourceCapsule { OriginCapsule(", ["Sources/Views/MediaRowContent.swift": 1]),
            // An item is asked at its own server.
            Passage(".musicProvider(for: id).allArtists()", ["Sources/Views/PlayerView.swift": 1]),
            Passage("session.musicProvider(for: itemId)", ["Sources/ViewModels/SearchDoor.swift": 1, library: 1]),
            Passage("AppSession.shared.musicProvider(for: $0).album(ofSong: $0)", ["Sources/ViewModels/ListenHistoryOpen.swift": 1]),
            Passage(".musicProvider(for: key).kind(of: key)", [home: 1]),
            // The audiobook shelf leaves out the main library, which it has already.
            Passage("Self.mixesIn(isMain: provider === session.provider, servesBooks: provider.mediaTypes.contains(.audiobooks), available: provider.isAvailable)",
                    ["Sources/ViewModels/LibraryViewModel.swift": 1]),
            // A playlist card, and the scope that says what of it is here.
            Passage("MediaAvailabilityScope(itemId: source.id, anyOf: source.downloadIds) { unavailable, allHere in", [card: 1]),
            Passage("StandardCoverMarks(availability: CoverAvailability.of(failed: false, downloaded: allHere, unavailable: unavailable)", [card: 1]),
            Passage("anyOf.map { downloadManager.downloadState(of: $0) }", [scope: 1]),
            Passage("several?.allHere ?? false", [scope: 1]),
            // The address field asks on return and when it loses the focus.
            Passage("guard asksBeforeCleartext, CleartextConsent.asksOnCommit(text) else { return } asking = true", [address: 1]),
            Passage(".onSubmit { commit() }", [address: 1]),
            Passage("if !now { commit() }", [address: 1]),
            Passage(".cleartextSignInQuestion(isPresented: $asking, address: text)", [address: 1]),
            // The field for the key says what it is for.
            Passage(#"Text("Optional. With a key from your server's settings, Mär signs in with it alone and never sends the password. Navidrome 0.65 and newer offers it.")"#,
                    ["Sources/Views/SubsonicSourceView.swift": 1]),
            // The log keeps the kind of a failure, the page its sentence.
            Passage("let technical = FreeCatalog.logReason(error) ?? FailureReason.of(error)", ["Sources/ViewModels/CatalogStockService.swift": 1]),
            // What this device knows about its sources.
            Passage("session.musicAccessUnknown", ["Sources/Views/SourceMapCard.swift": 1]),
            Passage("session.rereadUnknownMusicAccess()", [housekeeping: 2]),
            // The player keeps it for an open that may fail.
            Passage("heardLast: AppStorageKeys.heardLastItemIdValue", [library: 1, "Sources/ViewModels/PlayerCoordinator.swift": 1]),
            Passage(".quickConnectOffered()", [jellyfinPage: 1]),
            Passage("if quickConnectOffered || quickConnectTask != nil {", [jellyfinPage: 1]),
            // The pages of the two servers: a draft says so, a lost encryption
            // is said first, and nothing is asked that cannot be answered.
            Passage("if hasDraft { Text(\"Not saved yet.\")", [gpodderPage: 1, jellyfinPage: 1, subsonicPage: 1]),
            Passage("SourcePageWrite.afterSignIn(answer, dropped: dropped)", [gpodderPage: 1, jellyfinPage: 1, subsonicPage: 1]),
            Passage("if Self.storesBeforeAsking(hasDraft: hasDraft, apiKey: apiKey.text, apiKeyAtOpen: apiKeyAtOpen) {", [subsonicPage: 1]),
            Passage("Self.whyNotAsked(reachable: provider.isAvailable, hasDraft: hasDraft)", [subsonicPage: 1]),
            Passage("if let sentence = Self.sentence(ofLibraries: answer) { setStatus(sentence, isError: true) }", [subsonicPage: 1]),
            Passage("guard Self.startsQuickConnect(running: quickConnectTask != nil, isTesting: isTesting) else { return }", [jellyfinPage: 1]),
            Passage(".disabled(!Self.startsQuickConnect(running: quickConnectTask != nil, isTesting: isTesting))", [jellyfinPage: 1]),
            // What a page asks again, and whose answer it takes.
            Passage("else if Self.lacksShelves(rows: shelfRows, failures: shelfFailures) { await loadShelves() }", [pages: 1]),
            Passage("await loadDetail() await loadMosaic()", [album: 1]),
            Passage("Self.answered(item.id, trackCount: list.chapters.count, since: removal)", [album: 1]),
            Passage("if !starredRead, await music.isStarred(itemId: item.id) == target { starredRead = true return }", [album: 1]),
            Passage("if let isStarred { starred = isStarred starredRead = true }", [album: 1]),
            Passage("guard !starring else { return } let target = !starred starred = target starring = true Task { defer { starring = false }", [album: 1]),
            Passage("} else { starredRead = true }", [album: 1]),
            Passage("Self.held(asked: asked, opened: artists, serverMissing: serverMissing)", [browse: 1]),
            Passage("if let loadedUnder, loadedUnder != account { asked = [] portraitRow = [] }", [browse: 1]),
            Passage("if loadedUnder != source.account() { loadedUnder = source.account() playlists = [] }", [browse: 1]),
            Passage("if runs.isCurrent(run) { playlists = lists }", [browse: 1]),
            Passage(".task { if playlists.isEmpty { readAgain() } }", [browse: 1]),
            Passage(".onReceive(source.changed()) { _ in readAgain() } .onMusicSourcesChange { readAgain() }", [browse: 1]),
            // What is chosen or can be tapped is said to VoiceOver too.
            Passage(".accessibilityAddTraits(selected ? .isSelected : [])", [pages: 1]),
            Passage(".accessibilityAddTraits(lyrics.synced && line.start != nil ? .isButton : [])", ["Sources/Views/Music/LyricsPanel.swift": 1]),
        ]

        @Test("every music surface does with the answer what it must, and no other file does it beside the table")
        func everyAnswerIsUsed() throws {
            let files = try Tree.shared.sources()
            // Each passage once taken out of each of its files, and a new place.
            var offenders = [TreeFile.planted("tile(id)\n    .modifier(ListenAgainRemove(tile: SharedRows.listenAgainTile(id)))")]
            var stock: [String: Int] = [:]
            for passage in Self.passages {
                for (path, count) in passage.stands {
                    stock["\(path): \(passage.text)"] = count
                    let text = try files.at(path).squeezed.replacingOccurrences(of: passage.text, with: "gone")
                    offenders.append(TreeFile(path: path, text: text))
                }
            }
            Fence.stock(files, keyed: stock, offenders: offenders) { file in
                var counts: [String: Int] = [:]
                for passage in Self.passages {
                    let count = file.squeezed.components(separatedBy: passage.text).count - 1
                    if count > 0 { counts["\(file.path): \(passage.text)"] = count }
                }
                return counts
            }
        }

        @Test("the album page asks whether an answer may replace the stored detail before it takes it")
        func theRefreshAsksBeforeItReplaces() throws {
            let page = try Tree.shared.file(Self.album)
            let ask = "guard DetailLoadPlan.adopts(", take = "detail = fetched"
            let late = TreeFile(path: Self.album, text: page.squeezed.replacingOccurrences(of: ask, with: "\(take) \(ask)"))
            let never = TreeFile(path: Self.album, text: page.squeezed.replacingOccurrences(of: take, with: ""))
            Fence.eachFile([page], offenders: [late, never]) { file in
                guard let asked = file.squeezed.range(of: ask), let taken = file.squeezed.range(of: take) else {
                    return ["the page no longer asks, or no longer takes an answer"]
                }
                return asked.upperBound <= taken.lowerBound ? [] : ["the answer replaces the stored detail before the rule is asked"]
            }
        }

        /// The books library of a second source is a server's answer and can
        /// come after the start; without this the shelf keeps the mix it
        /// made before.
        @Test("a source that changes what it serves wakes the audiobook shelf")
        func theSourcesWakeTheShelf() throws {
            let page = try Tree.shared.file(Self.library)
            let hook = ".onChange(of: session.sourcesVersion) {"
            let call = "viewModel.refreshSecondarySources(from: session.allProviders)"
            let elsewhere = TreeFile(path: Self.library, text: page.squeezed.replacingOccurrences(of: call, with: "")
                + " .onChange(of: isOnline) { \(call) }")
            let otherwise = TreeFile(path: Self.library, text: page.squeezed.replacingOccurrences(of: hook, with: ".onChange(of: isOnline) {"))
            Fence.eachFile([page], offenders: [elsewhere, otherwise]) { file in
                guard let start = file.squeezed.range(of: hook) else { return ["the page no longer follows the sources"] }
                let rest = file.squeezed[start.upperBound...]
                let body = rest.range(of: ".onChange(of:").map { rest[..<$0.lowerBound] } ?? rest
                return body.contains(call) ? [] : ["the shelf is not woken when a source changes what it serves"]
            }
        }

        /// The card shows what the scope hands down; a grip of its own on
        /// the downloader would draw it again with every progress.
        @Test("the playlist card reads no download state itself and dims what cannot play here")
        func theCardHoldsNoDownloader() throws {
            let card = try Tree.shared.file(Self.card)
            let dims = ".opacity(unavailable ? 0.5 : 1)"
            let grip = card.appending("let here = DownloadManager.shared.isDownloaded(itemId: id)")
            Fence.eachFile([card], offenders: [grip, card.replacing(dims, with: "")]) { file in
                (file.code.contains("DownloadManager") ? ["the card holds the downloader"] : [])
                    + (file.code.contains(dims) ? [] : ["a list that cannot play looks playable"])
            }
        }

        static let coverCapsule = "Sources/Views/CoverCapsule.swift"
        /// The look of the capsule on a cover, as it stands and as a pill.
        static let looks = [".background(.black.opacity(0.55), in: Capsule())",
                            ".background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: radius"]

        @Test("the capsule on a cover is drawn in one place")
        func oneCoverCapsuleLook() throws {
            let copy = TreeFile(path: "Sources/Views/X.swift", text: "Text(name)\n    .background(.black.opacity(0.55), in: Capsule())")
            let changed = TreeFile(path: Self.coverCapsule, text: "struct CoverCapsule {}")
            try Fence.wholeSet(Tree.shared.sources(), offenders: [copy, changed]) { files in
                files.filter { file in file.path != Self.coverCapsule && Self.looks.contains { file.squeezed.contains($0) } }
                    .map { "\($0.path): a copy of the capsule on a cover" }
                    + (files.contains { $0.path == Self.coverCapsule && $0.squeezed.contains(Self.looks[1]) }
                        ? [] : ["the look this fence watches is not the one the capsule draws"])
            }
        }

        /// One lazy stack switched from long results to a short catalogue
        /// card drew nothing on iOS 27; an identity of its own cures it.
        @Test("the catalogue view of the search has an identity of its own")
        func theCatalogViewIsItsOwnList() throws {
            let screen = try Tree.shared.file(Self.search)
            Fence.eachFile([screen], offenders: [screen.replacing(".id(showCatalog)", with: "")]) { file in
                guard let stack = file.code.range(of: "LazyVStack(alignment: .leading, spacing: 0) {"),
                      let end = file.code.range(of: ".bottomBarClearance()", range: stack.upperBound..<file.code.endIndex),
                      file.code.range(of: ".id(showCatalog)", range: stack.upperBound..<end.lowerBound) != nil
                else { return ["the results stack keeps its identity over the switch to the catalogue"] }
                return []
            }
        }

        @Test("no log line takes the sentence of a page as its reason")
        func noLogLineTakesThePagesSentence() throws {
            let offender = TreeFile(path: "Sources/X.swift", text: "Logger.library.error(\"failed \\(FreeCatalog.failureReason(error, online: true) ?? \"\")\")")
            try Fence.eachFile(Tree.shared.sources(), offenders: [offender]) { file in
                file.codeLines.filter { $0.contains("Logger.") && $0.contains("failureReason(") }
                    .map { "the page's sentence in the log: \($0)" }
            }
        }

        /// A list that counts what stayed of a page: an entry the reader
        /// dropped, or one it had already, is missing from the count.
        private static let countsWhatStayed = Pattern(
            #"\b(?:offset|received)\s*\+=\s*\w+\.(?:items\.)?count\b|\boffset\s*=\s*\w+\.count\b"#
                + #"|\blastCount\s*=\s*\w+\.(?:items\.)?count\b|\bnext\.(?:items\.)?count\s*<\s*(?:\w*[pP]ageSize|size)\b"#)

        @Test("no list of music pages ends or moves on by what stayed of a page")
        func pagesEndAtWhatCame() throws {
            let forms = ["offset += next.items.count", "let offset = items.count", "lastCount = next.count", "offset = songs.count",
                         "if next.count < pageSize { reachedEnd = true }", "if next.items.count < albumPageSize { end = true }",
                         "songsReachedEnd = next.count < songPageSize"]
            let files = try Tree.shared.files(in: ["Sources/Views/Music", "Sources/Models"])
            Fence.eachFile(files, offenders: forms.map { TreeFile.planted($0, at: "Sources/Views/Music/X.swift") }) { file in
                Self.countsWhatStayed.matches(in: file.code).map { "\($0[0])" }
            }
        }

        /// The German of the sentences a source's page and the playlists say.
        static let german = [
            "Mär playlists stay on your devices and can mix everything: music from %@, open catalogs and local files.":
                "Mär-Playlists bleiben auf deinen Geräten und dürfen alles mischen: Musik von %@, offene Kataloge und lokale Dateien.",
            "These entries only fit into a Mär playlist.": "Diese Einträge passen nur in eine Mär-Playlist.",
        ]

        @Test("the sentences of the Mär playlists stand in the catalog with their German, the old ones are gone")
        func thePlaylistSentences() throws {
            let empty = TreeFile(path: "Sources/Localizable.xcstrings", text: #"{"strings": {"K": {}}}"#)
            let old = TreeFile(path: "Sources/Localizable.xcstrings", text: #"{"strings": {"Device playlists stay here.": {}}}"#)
            try Fence.eachFile([Tree.shared.file("Sources/Localizable.xcstrings")], offenders: [empty, old]) { file in
                let values = try StringCatalog.values(of: file).filter { $0.language == "de" }
                let missing = Self.german.filter { pair in !values.contains { $0.key == pair.key && $0.text == pair.value } }
                    .map { "no German: \($0.key)" }
                return try missing + StringCatalog.keys(of: file)
                    .filter { $0.contains("device playlist") || $0.hasPrefix("Device playlists") }.map { "an old sentence: \($0)" }
            }
        }

        /// Sentences whose German may be worded anew, but not be missing; the
        /// server's name one of them takes stands in its German too.
        static let translated = [
            "Sign in with Quick Connect",
            "In Jellyfin, where you are signed in, open Quick Connect and enter this code.",
            "The code is no longer valid. Start Quick Connect again.",
            "This Jellyfin sign-in is no longer valid. Sign in again.",
            "Mär playlists stay on your devices and can mix everything: music from your music server, open catalogs and local files.",
            "These entries can only go into a Mär playlist: %@ cannot reference a catalog or local address.",
            "These entries can only go into a Mär playlist: your music server cannot reference a catalog or local address.",
        ]

        @Test("the sentences of Quick Connect and of the playlist sheet have a German that keeps the server's name")
        func theSentencesHaveAGerman() throws {
            let empty = TreeFile(path: "Sources/Localizable.xcstrings", text: #"{"strings": {"Sign in with Quick Connect": {}}}"#)
            try Fence.eachFile([Tree.shared.file("Sources/Localizable.xcstrings")], offenders: [empty]) { file in
                let german = Set(try StringCatalog.values(of: file)
                    .filter { $0.language == "de" && !$0.text.isEmpty && ($0.text.contains("%@") || !$0.key.contains("%@")) }.map(\.key))
                return Self.translated.filter { !german.contains($0) }.map { "no German, or none with the server's name: \($0)" }
            }
        }
    }
}
