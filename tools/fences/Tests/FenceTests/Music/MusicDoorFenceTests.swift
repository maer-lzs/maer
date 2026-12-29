// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// The one door of each start, row and request of the music area: who
    /// goes through it, and that nobody goes around it.
    @Suite struct MusicDoorFenceTests {
        static let decisions: [OneDecision] = [
            // The rows of what was heard, dated by the one rule. The music tab
            // leaves out stations, books and own lists; "Listen Again" has them.
            OneDecision("RecentlyPlayedRow.merged(", in: "Sources/Models/RecentlyPlayedRow.swift",
                        askedIn: ["Sources/ViewModels/SharedRows.swift": [
                            #"RecentlyPlayedRow.merged( albums: heard.map(\.id), albumTimes: RecentlyPlayedRow.shelfMoments(heard, server: LateMusicValues.shared.progress, positions: positions, plays: PlaylistPlaysStore.moments()), continued: [], stations: [], stationTimes: [:], catalog: tracks.map(\.id), catalogTimes: RecentlyPlayedRow.catalogTimes(tracks), limit: Int.max)"#,
                            #"RecentlyPlayedRow.merged( albums: ids, albumTimes: albumTimes, continued: continued, stations: RadioStore.recents().map(\.id), stationTimes: stationTimes, catalog: tracks.map(\.id), catalogTimes: catalogTimes, ownLists: heardLists, limit: limit)"#,
                        ]],
                        beside: [(#"\.lastUpdate / 1000"#, "times[id] = $0.lastUpdate / 1000")]),
            OneDecision("RecentlyPlayedRow.shelfMoments(", in: "Sources/Models/RecentlyPlayedRow.swift",
                        askedIn: ["Sources/ViewModels/SharedRows.swift": [
                            "RecentlyPlayedRow.shelfMoments(heard, server: LateMusicValues.shared.progress, positions: positions, plays: PlaylistPlaysStore.moments())",
                            "RecentlyPlayedRow.shelfMoments(heard, server: LateMusicValues.shared.progress, positions: positions, plays: plays)",
                        ]]),
            OneDecision("RecentlyPlayedRow.catalogTimes(", in: "Sources/Models/RecentlyPlayedRow.swift",
                        askedIn: ["Sources/ViewModels/SharedRows.swift": ["RecentlyPlayedRow.catalogTimes(tracks)", "RecentlyPlayedRow.catalogTimes(tracks)"]],
                        beside: [(#"\.updatedAtMs / 1000"#, "times[id] = $0.updatedAtMs / 1000")]),
            // Every way to start a Mär playlist, a folder's among them.
            OneDecision("RoutinePlayback.start(", in: "Sources/Providers/RoutinePlayback.swift",
                        askedIn: [
                            "Sources/Views/LibraryView.swift": ["RoutinePlayback.start(list, in: lists, on: playerCoordinator)"],
                            "Sources/AppShortcuts.swift": ["RoutinePlayback.start(list, in: PlaylistQuery.lists(), on: SiriDoors.coordinator, shuffled: shuffled)"],
                        ]),
            // The start behind a button that is there also when a list holds
            // nothing to play now.
            OneDecision("RoutinePlayback.startOrSay(", in: "Sources/Providers/RoutinePlayback.swift",
                        askedIn: [
                            "Sources/CarPlay/CarPlaySceneDelegate.swift": ["RoutinePlayback.startOrSay($0, in: $1, on: $2)"],
                            // The row, the page of all folders, and the two
                            // buttons on the page of one.
                            "Sources/Views/Podcasts/PodcastFolderViews.swift": [
                                "RoutinePlayback.startOrSay(folder, in: store, on: playerCoordinator)",
                                "RoutinePlayback.startOrSay(folder, in: store, on: playerCoordinator)",
                                "RoutinePlayback.startOrSay(folder, in: store, on: playerCoordinator)",
                                "RoutinePlayback.startOrSay(folder, in: store, on: playerCoordinator, shuffled: true)",
                            ],
                            "Sources/Views/Music/PlaylistCard.swift": ["RoutinePlayback.startOrSay(list, in: store, on: $0)"],
                            "Sources/Views/Music/MusicLibraryPages.swift": ["RoutinePlayback.startOrSay(playlist, in: store, on: playerCoordinator)"],
                        ]),
            // A title a person puts into Up Next: a server playlist goes in as
            // its songs from every surface that can draw one.
            OneDecision("UpNextDoor.add(", in: "Sources/ViewModels/UpNextDoor.swift",
                        askedIn: [
                            "Sources/Views/TabContentLayout.swift": ["UpNextDoor.add(ids, next: true, isOnline: isOnline)",
                                                                     "UpNextDoor.add(ids, next: false, isOnline: isOnline)"],
                            "Sources/Views/BookGridComponents.swift": [
                                "UpNextDoor.add([entry.id], next: true, isOnline: isOnline, coordinator: playerCoordinator)",
                                "UpNextDoor.add([entry.id], next: false, isOnline: isOnline, coordinator: playerCoordinator)"],
                        ]),
            OneDecision("UpNextDoor.pool(", in: "Sources/ViewModels/UpNextDoor.swift",
                        askedIn: ["Sources/Views/Music/MusicView.swift": ["UpNextDoor.pool(for: item)"]]),
            // The songs of an album or a playlist, with its download behind a
            // silent server.
            OneDecision("CollectionSongs.serverPool(", in: "Sources/ViewModels/CollectionSongs.swift",
                        askedIn: [
                            "Sources/ViewModels/UpNextDoor.swift": ["CollectionSongs.serverPool($0)", "CollectionSongs.serverPool($0)"],
                            "Sources/Views/Music/AddToPlaylistSheet.swift": ["CollectionSongs.serverPool(id, from: music, stored: stored)"],
                            "Sources/Views/Music/MusicAlbumView.swift": ["CollectionSongs.serverPool(item.id)"],
                            "Sources/Views/Music/MusicView.swift": ["CollectionSongs.serverPool(item.id)"],
                            "Sources/Views/Music/PlaylistCard.swift": ["CollectionSongs.serverPool($0)"],
                        ]),
            // Once per pass of the page, and for the card's shuffle and cover.
            OneDecision("RoutinePlayback.held(", in: "Sources/Providers/RoutinePlayback.swift",
                        askedIn: ["Sources/Views/Music/MusicLibraryPages.swift": ["RoutinePlayback.held($0, in: store)"],
                                  "Sources/Views/Music/PlaylistCard.swift": ["RoutinePlayback.held(list, in: store)", "RoutinePlayback.held(list, in: store)"]]),
            OneDecision("RoutinePlayback.request(", in: "Sources/Providers/RoutinePlayback.swift",
                        askedIn: ["Sources/AppShortcuts.swift": ["RoutinePlayback.request(listId, in: store.playlists, complete: !store.startIncomplete)"],
                                  "Sources/Views/LibraryView.swift": ["RoutinePlayback.request(id, in: lists.playlists, complete: !lists.startIncomplete)"]]),
            OneDecision("RoutinePlayback.autoDownloadOffer(", in: "Sources/Providers/RoutinePlayback.swift",
                        askedIn: ["Sources/Views/Music/AddToPlaylistSheet.swift": ["RoutinePlayback.autoDownloadOffer(for: expanded.ids)"]]),
            OneDecision("RoutineRule.offered(", in: "Sources/Models/RoutineRule.swift",
                        askedIn: ["Sources/Views/Podcasts/PodcastShowView.swift": ["RoutineRule.offered(feedKey: PodcastIdentity.feedKey(show.feedURL))"]]),
            OneDecision("PodcastFolder.fileable(", in: "Sources/Models/PodcastFolder.swift",
                        askedIn: ["Sources/Views/Podcasts/PodcastHelpers.swift": ["PodcastFolder.fileable(show)"],
                                  "Sources/Views/Podcasts/PodcastShowView.swift": ["PodcastFolder.fileable(storedShow)"]]),
            // Where the listener stands is one order, the auto-download's. A
            // rule plays downloaded episodes too, so none counts as downloaded.
            OneDecision("PodcastAutoDownloadRules.nextInOrder(", in: "Sources/Models/PodcastAutoDownloadRules.swift",
                        askedIn: ["Sources/Models/RoutineRule.swift": ["PodcastAutoDownloadRules.nextInOrder( episodes.map { .init(guid: $0.guid, pubDate: $0.pubDate) }, isPlayed: { byGuid[$0]?.isPlayed ?? false }, isStarted: { byGuid[$0]?.isStarted ?? false }, isDownloaded: { _ in false }, limit: count)"]]),
            OneDecision("ResumeRequest.order(", in: "Sources/MaerApp.swift",
                        askedIn: ["Sources/Views/LibraryView.swift": ["ResumeRequest.order(routineId: ResumeRequest.pendingRoutineId, pending: ResumeRequest.pending, itemId: ResumeRequest.pendingItemId)"]]),
            OneDecision("ResumeRequest.standing(", in: "Sources/MaerApp.swift",
                        askedIn: ["Sources/AppShortcuts.swift": ["ResumeRequest.standing(routineId: ResumeRequest.pendingRoutineId, pending: ResumeRequest.pending, itemId: ResumeRequest.pendingItemId)"]]),
            OneDecision("ResumeRequest.endRoutineWait(", in: "Sources/MaerApp.swift",
                        askedIn: ["Sources/Views/LibraryView.swift": [#"ResumeRequest.endRoutineWait("a later request")"#, #"ResumeRequest.endRoutineWait("the app left the foreground")"#]]),
        ]

        @Test("a start, a row and a request of the music area go through their one door", arguments: decisions.indices)
        func theDoors(_ index: Int) throws {
            try Fence.decision(Self.decisions[index], in: Tree.shared.sources())
        }

        // STOCK WITHOUT SINGLE REASONS: each form stands once per site that
        // goes through the door; the comments name the promise of a group.
        static let places: [String: [String: Int]] = [
            // A rule is read for playback in one place.
            "RoutineRule(id:": ["Sources/Providers/RoutinePlayback.swift": 3, "Sources/Models/RoutineRule.swift": 1],
            // Only the person's own press switches the downloads of a show on.
            "PodcastAutoDownload.setEnabled(": ["Sources/ViewModels/PodcastGeneralSettings.swift": 1, "Sources/Views/Music/AddToPlaylistSheet.swift": 1],
            "Button(\"Download Automatically\") { PodcastAutoDownload.setEnabled(show.id, true)": ["Sources/Views/Music/AddToPlaylistSheet.swift": 1],
            "if outcome == .added { offeringAutoDownload = ": ["Sources/Views/Music/AddToPlaylistSheet.swift": 1],
            // What a rule picked resumes on every way: in order, shuffled
            // from the card, from the page and from the button.
            "ShufflePool.of(start.items, resuming: start.fromRule)": ["Sources/Views/Music/PlaylistCard.swift": 1],
            ".of(playable, resuming: start.fromRule)": ["Sources/Views/Music/MusicLibraryPages.swift": 1],
            "Self.start(pool: pool, isOnline: isOnline, coordinator: playerCoordinator)": ["Sources/Views/Music/ShufflePlayButton.swift": 1],
            "restart: Self.restartsFirst(items, resuming: resuming)": ["Sources/ViewModels/PlayerCoordinator.swift": 1],
            "await coordinator.shufflePlay(items: items, contextSource: contextSource, resuming: resuming)": ["Sources/Views/Music/ShufflePlayButton.swift": 1],
            "contextSource: contextSource ?? String(localized: \"Shuffle\"), resuming: resuming)": ["Sources/ViewModels/PlayerCoordinator.swift": 1],
            // The corner of a card goes through the button's door, so an
            // empty draw says why.
            "ShufflePlayButton.start(pool: source.shuffleDraw, isOnline: isOnline, coordinator: playerCoordinator, contextSource: source.title)": ["Sources/Views/Music/PlaylistCard.swift": 1],
            "contextSource: list.name, resuming: start.fromRule)": ["Sources/Providers/RoutinePlayback.swift": 2],
            "contextSource: name, resuming: resuming)": ["Sources/Providers/RoutinePlayback.swift": 2],
            // The page of a list follows each source of the answers.
            "@ObservedObject private var answerSources = RoutineAnswerSources.shared": ["Sources/Views/Music/MusicLibraryPages.swift": 1],
            "RoutineRuleRow(line: line": ["Sources/Views/Music/MusicLibraryPages.swift": 1],
            "ListeningRevision.shared.bump(occasion)": ["Sources/Views/Podcasts/PodcastPlayState.swift": 1],
            "ListeningRevision.shared.bump(\"subscriptions\")": ["Sources/Providers/PodcastSubscriptions.swift": 1],
            // The page of a show offers each rule under its own words.
            "AddToPlaylistButton(itemId: rule.id, knownTitles: [rule.id: show.title], label: RoutineWords.rule(rule.kind))": ["Sources/Views/Podcasts/PodcastShowView.swift": 1],
            // Only the start writes why a rule picks nothing.
            "logAbsence(rule, said)": ["Sources/Providers/RoutinePlayback.swift": 1],
            // The music tab shows only the lists whose home is music.
            "$0.home == .music": ["Sources/Views/Music/MusicView.swift": 1],
            "playlists(at: .music)": ["Sources/ViewModels/SharedRows.swift": 1],
            "SharedRows.musicPlaylists(server: sortedPlaylists, router: router)": ["Sources/Views/Music/MusicView.swift": 1],
            "vm.playlists.count + musicLists.count": ["Sources/Views/Music/MusicView.swift": 1],
            // A request that waits goes on when the lists arrive, and a new
            // one clears the older ones.
            ".onReceive(routineLists.$playlists.dropFirst())": ["Sources/Views/LibraryView.swift": 1],
            "ResumeRequest.pending = false ResumeRequest.pendingItemId = nil ResumeRequest.pendingRoutineId = routine.id": ["Sources/AppShortcuts.swift": 1],
            "if newPhase == .background { updateQuickActions() ResumeRequest.endRoutineWait(": ["Sources/Views/LibraryView.swift": 1],
            // A request says what came of it; only waiting is silent.
            "case .wait: Logger.library.notice(\"ROUTINE request": ["Sources/Views/LibraryView.swift": 1],
            "case .missing: ResumeRequest.pendingRoutineId = nil routineRequestFailed(String(localized: \"This routine is not on this device.\"))": ["Sources/Views/LibraryView.swift": 1],
            "if !(await RoutinePlayback.start(list, in: lists, on: playerCoordinator)) { routineRequestFailed(String(localized: \"This routine picks nothing right now.\"))": ["Sources/Views/LibraryView.swift": 1],
            // The one sync of the app hears a played list at once.
            "if self === Self.shared { hearPlaylistPlays() }": ["Sources/Networking/UserChoiceCloudSync.swift": 1],
            // The two stores of the radio say when a value does not encode.
            "Logger.library.error(\"RADIO discovery cache not saved": ["Sources/Models/RadioModels.swift": 1],
            "Logger.library.error(\"RADIO play counts not saved": ["Sources/Models/RadioModels.swift": 1],
            // The song page asks the state of the kept list and says a
            // failure as a sentence.
            "wholeAt = provider.songListWholeAt": ["Sources/Views/Music/MusicLibraryPages.swift": 1],
            "provider.songPage(offset: offset, size: pageSize, sort: musicSort)": ["Sources/Views/Music/MusicLibraryPages.swift": 1],
            "errorText = outcome.failure": ["Sources/Views/Music/MusicLibraryPages.swift": 1],
            "genre not asked of source": ["Sources/Providers/MusicUnion.swift": 2],
            // A downloaded song takes its kept cover to the new address and
            // keeps it until the server's picture arrives.
            "Artwork.rename(from: old, to: new) Artwork.invalidate(new) await Artwork.persist(new)": ["Sources/Providers/SubsonicProvider.swift": 1],
            "!downloads.hasScanned || downloads.downloadedItemIds.contains(Self.itemId(songId: $0))": ["Sources/Providers/SubsonicProvider.swift": 1],
        ]

        @Test("what passes a door hands on what the door needs", arguments: places.keys.sorted())
        func thePlaces(_ form: String) throws { try Fence.places(of: form, are: Self.places[form] ?? [:]) }

        @Test("a page's answer for a rule writes no line: only the start does")
        func theAnswerIsQuiet() throws {
            let path = "Sources/Providers/RoutinePlayback.swift"
            let loud = try Tree.shared.file(path).replacing("guard let show else { return .showUnknown }",
                                                            with: "guard let show else { Logger.library.notice(\"\"); return .showUnknown }")
            try Fence.eachFile([Tree.shared.file(path)], offenders: [loud]) { file in
                let answers = PlaylistSurfaceFenceTests.blocks("static func answer(", in: file.squeezed)
                if answers.isEmpty { return ["the answer is not found"] }
                return answers.filter { $0.contains("Logger") || $0.contains("logAbsence(") }.map { _ in "the answer writes a line" }
            }
        }

        @Test("every rule of the row of what was heard has a caller in the app")
        func everyRuleOfTheRowIsAsked() throws {
            let path = "Sources/Models/RecentlyPlayedRow.swift"
            let idle = try Tree.shared.file(path).replacing("static func knownTime(", with: "static func deviceTimes() {}\n    static func knownTime(")
            try Fence.wholeSet(Tree.shared.sources(), offenders: [idle]) { files in
                let rules = try files.at(path).squeezed.matches(of: /static func (\w+)\(/).map { String($0.1) }
                if rules.isEmpty { return ["no rule is found"] }
                return rules.filter { rule in
                    let calls = files.reduce(0) { $0 + $1.count(of: "\(rule)(") }
                    let declared = files.reduce(0) { $0 + $1.count(of: "func \(rule)(") }
                    return calls <= declared
                }.map { "\($0) stands without a caller in the app" }
            }
        }

        // MARK: The shuffles

        /// Every shuffle entry in the views, per file and by the form its
        /// pool takes: `fetched` for a source that turns a failure into an
        /// empty list, `server` for a music server's songs with their
        /// failure mark, `of` for a list already in hand, `passed` for a
        /// menu item that hands on the pool its caller built. A list fetched
        /// in place (`of-await`) is its own form and stands in no entry: a
        /// fetch that swallowed its failure reads as empty there.
        // STOCK WITHOUT SINGLE REASONS: the comments above the entries say why.
        static let entryStock: [String: Int] = [
            // `albumSongs` turns a failed release fetch into no songs.
            "CatalogSourcePage.swift:fetched": 1,
            // `shuffleLibrarySongItems` turns a failed library fetch into no songs.
            "MusicLibraryPages.swift:fetched": 1,
            // The playable songs of the page.
            "MusicLibraryPages.swift:of": 1,
            // `CatalogShuffleSongs` turns a failed catalogue fetch into no songs.
            "MusicView.swift:fetched": 1,
            "MusicView.swift:server": 1,
            "MusicView.swift:passed": 1,
            "MusicAlbumView.swift:server": 1,
            "PlaylistCard.swift:server": 1,
            // The entries of a list of the device.
            "PlaylistCard.swift:of": 1,
        ]

        /// The form of each shuffle entry: its line and the two after it, up
        /// to the first closing brace.
        static func entryForms(in code: String) -> [String] {
            let lines = code.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            return lines.indices.filter { index in
                ["ShufflePlayButton(", "shuffleDraw: {", "songs: {"].contains { lines[index].contains($0) }
            }.map { index in
                let window = lines[index..<min(index + 3, lines.count)].joined(separator: "\n")
                let body = window.range(of: "}").map { String(window[..<$0.upperBound]) } ?? window
                let forms = [(".fetched(", "fetched"), ("serverPool(", "server"), (".of(await", "of-await"), (".of(", "of"), ("pool: songs", "passed")]
                return forms.first { body.contains($0.0) }?.1 ?? "unknown"
            }
        }

        @Test("every shuffle of the views says by its form whether a failure can read as empty")
        func everyShuffleEntryIsInTheStock() throws {
            let offenders = ["ShufflePlayButton(playerCoordinator: c, style: .icon) { .fetched(await a()) }",
                             "ShufflePlayButton(playerCoordinator: c, style: .icon) {\n    await CollectionSongs.serverPool(id)\n}",
                             "shuffleDraw: { .of(await load()) },", "songs: { .songs(await load()) },"]
                .map { TreeFile(path: "Sources/Views/X.swift", text: $0) }
            try Fence.wholeSet(Tree.shared.files(in: ["Sources/Views"]), offenders: offenders) { files in
                var counts: [String: Int] = [:]
                for file in files { for form in Self.entryForms(in: file.code) { counts["\(file.name):\(form)", default: 0] += 1 } }
                return StockDrift.findings(counts: counts, stock: Self.entryStock)
            }
        }

        // MARK: Saves and comments

        /// A value that does not encode is said in the log. The files here
        /// still drop it.
        // STOCK WITHOUT SINGLE REASONS: each site stands from before the rule;
        // an entry goes when its save says so in the log.
        static let swallowedEncodes: [String: Int] = [
            "Sources/Networking/StatsCarrier.swift": 1, "Sources/Networking/StandCarrier.swift": 1, "Sources/Networking/Artwork+Memo.swift": 1,
            "Sources/Networking/GPodderParking.swift": 1, "Sources/Networking/JellyfinClient.swift": 1,
            "Sources/Networking/ResolutionCacheStore.swift": 1, "Sources/Networking/Artwork.swift": 1, "Sources/Networking/BookmarkQueue.swift": 1,
            "Sources/Models/KnownServers.swift": 1, "Sources/Models/BrowsedEpisodes.swift": 2, "Sources/Models/AppStorageKeys.swift": 2,
            "Sources/Models/WidgetShared.swift": 1, "Sources/Models/SongCoverArtMemo.swift": 1,
        ]

        @Test("no further save drops a value that does not encode")
        func noFurtherEncodeIsSwallowed() throws {
            let offender = TreeFile(path: "Sources/Models/RadioModels.swift", text: "if let data = try? JSONEncoder().encode(cache) {}")
            try Fence.wholeSet(Tree.shared.sources(), offenders: [offender]) { files in
                var counts: [String: Int] = [:]
                for file in files {
                    let count = file.squeezed.ranges(of: "try? JSONEncoder().encode(").count
                    if count > 0 { counts[file.path] = count }
                }
                return StockDrift.findings(counts: counts, stock: Self.swallowedEncodes)
            }
        }

        @Test("no comment names an answer it waits for")
        func noCommentWaitsForAWord() throws {
            let offender = TreeFile(path: "Sources/X.swift", text: "/// Stays until\n/// the word comes.\nlet a = 1")
            try Fence.eachFile(Tree.shared.files(in: ["Sources", "MaerTests"]), offenders: [offender]) { file in
                let comments = file.lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.hasPrefix("//") }
                    .map { $0.drop { $0 == "/" }.trimmingCharacters(in: .whitespaces) }.joined(separator: " ").lowercased()
                return comments.contains("until the word") ? ["a comment waits for an answer"] : []
            }
        }
    }
}
