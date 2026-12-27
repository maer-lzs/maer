// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
import TreeReader

extension SourceFences {
    /// Who asks a decision, and who may not. The decisions themselves are run
    /// by the tests of the app; what those cannot see is a view or a second
    /// store that stops asking, or answers by itself. Two tables for the whole
    /// tree: the calls of a function, each whole (`OneDecision`), and the
    /// wordings that are no call from outside, each with its files and how
    /// often it stands there.
    @Suite struct DecisionCallersFenceTests {
        static let decisions: [OneDecision] = [
            // The listening history: one way in for a hearing, one for a mark.
            OneDecision("ListenHistoryOpen.open(", in: "Sources/ViewModels/ListenHistoryOpen.swift",
                        askedIn: ["Sources/Views/ListenHistoryScreen.swift": ["ListenHistoryOpen.open(entry)"]]),
            OneDecision("ListenHistoryOpen.sentence(", in: "Sources/ViewModels/ListenHistoryOpen.swift",
                        askedIn: [
                            "Sources/Views/ListenHistoryScreen.swift": ["ListenHistoryOpen.sentence(for: await ListenHistoryOpen.open(entry))"],
                        ]),
            OneDecision(".historyOffMain(", in: "Sources/Storage/ListenHistory.swift",
                        askedIn: ["Sources/Views/ListenHistoryScreen.swift": [".historyOffMain(family)"]]),
            OneDecision(".noteHeard(", in: "Sources/Storage/ListenHistory.swift", askedIn: [
                "Sources/ViewModels/PlayerViewModel.swift": [
                    #".noteHeard(id: id, family: .book, title: item?.media.metadata?.title ?? "", subtitle: item?.media.metadata?.authorName ?? "")"#,
                    ".noteHeard(id: song.rowId, family: .music, title: song.title, subtitle: song.artist)",
                ],
            ]),
            OneDecision("ListenHistory.songHeard(", in: "Sources/Storage/ListenHistory.swift", askedIn: [
                "Sources/ViewModels/PlayerViewModel.swift": [
                    "ListenHistory.songHeard(song: song.key, position: currentTime - song.start, duration: song.duration, noted: historyNotedSong)",
                ],
            ]),
            OneDecision("ListenHistory.bookFinished(", in: "Sources/Storage/ListenHistory.swift", askedIn: [
                "Sources/ViewModels/PlayerViewModel.swift": ["ListenHistory.bookFinished(before: phaseBefore, after: phaseAfter)"],
            ]),
            // With the books shelf: a title the shelf holds is a book.
            OneDecision("ListenHistory.family(", in: "Sources/Storage/ListenHistory.swift", askedIn: [
                "Sources/ViewModels/PlayerViewModel.swift": [
                    "ListenHistory.family(of: id, markedForm: ListeningStore.backup(id).flatMap(ProgressMark.markedForm), onBookShelf: AppSession.shared.libraryViewModel.entry(id: id) != nil)",
                ],
            ]),
            OneDecision("ListenHistory.catalogSongId(", in: "Sources/Storage/ListenHistory.swift", askedIn: [
                "Sources/ViewModels/PlayerViewModel.swift": [
                    "ListenHistory.catalogSongId(itemId: id, trackIndex: currentTrackIndex, trackCount: tracks.count)",
                ],
            ]),
            OneDecision(".noteFinished(", in: "Sources/Storage/ListenHistory.swift", askedIn: [
                "Sources/ViewModels/BookFinishMark.swift": [
                    #".noteFinished(target, id: entry.id, title: entry.item.media?.metadata?.title ?? "", subtitle: entry.item.media?.metadata?.authorName ?? "")"#,
                ],
            ]),

            // Reads of what is stored. The totals and the podcast rows read
            // more than one table; every other base is reckoned in the chain.
            OneDecision("RowBase.afterLoad(", in: "Sources/Storage/RowBase.swift", askedIn: [
                "Sources/Models/ListeningStats.swift": ["RowBase.afterLoad(rows: stock, skipped: skipped)"],
                "Sources/Providers/PodcastSubscriptions.swift": ["RowBase.afterLoad(rows: loaded.isEmpty ? nil : loaded, skipped: skipped)"],
                "Sources/Storage/RowChain.swift": ["RowBase.afterLoad(rows: load.rows, skipped: load.skipped)",
                                                   "RowBase.afterLoad(rows: rows, skipped: skipped)"],
            ]),
            OneDecision("CorruptStore.setAsideUnlessTexts(", in: "Sources/Models/CorruptStore.swift", askedIn: [
                "Sources/Models/AppStorageKeys+Door.swift": [
                    #"CorruptStore.setAsideUnlessTexts(defaultsKey: key, defaults: defaults, label: "SETTINGS list of texts \(key)")"#,
                ],
                "Sources/Models/ForeignMarks.swift": [
                    #"CorruptStore.setAsideUnlessTexts(defaultsKey: key, defaults: defaults, label: "FOREIGN marks")"#,
                ],
                "Sources/Networking/UserChoiceCloudSync.swift": [
                    #"CorruptStore.setAsideUnlessTexts(defaultsKey: listKey, defaults: defaults, label: "CHOICE list \(listKey)")"#,
                    #"CorruptStore.setAsideUnlessTexts(defaultsKey: RecentSearches.storageKey, defaults: defaults, label: "SEARCH recent terms")"#,
                ],
            ]),

            // Downloads and imports. A button starts by hand; beside the
            // buttons only the preload, the repair by the player
            // (`fetchMissing`) and the episodes start a download, and with
            // the directories of the catalogs they are all that loads by
            // itself: each asks the one question whether it may.
            OneDecision(".downloadByHand(", in: "Sources/Networking/DownloadManager.swift", askedIn: [
                "Sources/Views/BookDetailScreen.swift": [".downloadByHand(item: detail, provider: provider, kind: .audiobooks)"],
                "Sources/Views/Music/MusicAlbumView.swift": ["_ = .downloadByHand(item: detail, provider: provider, kind: .music)"],
            ]),
            OneDecision(".download(item:", in: "Sources/Networking/DownloadManager.swift", askedIn: [
                "Sources/Providers/AudiobookPreloader.swift": [".download(item: detail, provider: router.provider(id), kind: .audiobooks, wifiOnly: true)"],
                "Sources/Views/Podcasts/PodcastHelpers.swift": [".download(item: detail, provider: provider, kind: .podcasts, wifiOnly: true)"],
            ]),
            OneDecision(".fetchMissing(item:", in: "Sources/Networking/DownloadManager.swift", askedIn: [
                "Sources/ViewModels/PlayerViewModel.swift": [".fetchMissing(item: item, provider: provider)",
                                                             ".fetchMissing(item: item, provider: provider)"],
            ]),
            OneDecision("NetworkStatus.mayLoadByItself(", in: "Sources/Networking/NetworkStatus.swift", askedIn: [
                "Sources/Networking/DownloadManager.swift": ["NetworkStatus.mayLoadByItself()"],
                "Sources/Providers/AudiobookPreloader.swift": ["NetworkStatus.mayLoadByItself()"],
                "Sources/ViewModels/CatalogStockService.swift": ["NetworkStatus.mayLoadByItself()"],
                "Sources/Views/Podcasts/PodcastHelpers.swift": ["NetworkStatus.mayLoadByItself()"],
            ]),
            OneDecision("NetworkStatus.path(", in: "Sources/Networking/NetworkStatus.swift", askedIn: [
                "Sources/ViewModels/CatalogStockService.swift": ["NetworkStatus.path()"],
                "Sources/Views/CellularDownload.swift": ["NetworkStatus.path()"],
            ]),
            OneDecision("library.importFiles(", in: "Sources/Providers/LocalLibrary.swift",
                        askedIn: ["Sources/Providers/LocalProvider.swift": ["library.importFiles(urls)"]]),

            // One model per title, the start tab of a harness.
            OneDecision(".load(item:", in: "Sources/ViewModels/PlayerViewModel.swift", askedIn: [
                "Sources/ViewModels/PlayerCoordinator.swift": [
                    ".load(item: detail, isOfflineFallback: offlineFallback, detailIsKept: detailIsKept, restart: effectiveRestart, restartIsConcluded: !restart)",
                ],
            ]),
            OneDecision("UITestSeed.restoresLastTab(", in: "Sources/UITestSeed.swift", askedIn: [
                "Sources/Views/LibraryView.swift": ["UITestSeed.restoresLastTab(arguments: ProcessInfo.processInfo.arguments)"],
            ]),
            OneDecision("PodcastShowSources.statsTitle(", in: "Sources/ViewModels/PodcastShowSources.swift", askedIn: [
                "Sources/Views/StatsView.swift": ["PodcastShowSources.statsTitle(forShowId: $0, episodeIds: $1)"],
            ]),
        ]

        @Test("each function is asked where its table says, with these arguments", arguments: decisions.indices)
        func askedWithTheseArguments(_ index: Int) throws {
            try Fence.decision(Self.decisions[index], in: Tree.shared.sources())
        }

        struct Row: Sendable, CustomTestStringConvertible {
            let wording: String
            let files: [String]
            let times: Int
            let why: String
            var testDescription: String { wording }

            /// `times`: how often the wording stands in each of its files.
            init(_ wording: String, _ files: [String], times: Int = 1, _ why: String) {
                self.wording = wording
                self.files = files.map { "Sources/" + $0 }
                self.times = times
                self.why = why
            }
        }

        static let rows: [Row] = [
            // The listening history: one row, one page, one way in and out.
            Row("\"Title unknown\"", ["Views/HistoryRow.swift"], "the words for a missing title stand in the one row"),
            Row("Text(Self.shownTitle(title))", ["Views/HistoryRow.swift"], "the row asks for its title"),
            Row("Self.secondLine(subtitle: subtitle,", ["Views/HistoryRow.swift"], "the row builds its second line by the one rule"),
            Row("HistoryRow(title:", ["Views/ListenHistoryScreen.swift", "Views/Podcasts/PodcastHistoryView.swift"],
                "both histories draw the one row"),
            Row("HistoryRow(title: entry.title, subtitle: entry.subtitle, date: ListenHistory.shownDate(entry))",
                ["Views/ListenHistoryScreen.swift"], "who and when stand below the title; a date nobody noted is not shown"),
            Row("HistoryRow(title: entry.episodeTitle, subtitle: entry.showTitle, date: PodcastListenLog.shownDate(entry))",
                ["Views/Podcasts/PodcastHistoryView.swift"], "the show stands below the episode; a date nobody noted is not shown"),
            Row("Task { await open(entry) }", ["Views/ListenHistoryScreen.swift"], "a row is a button into the opener"),
            Row("opening?.cancel() opening = Task { await open(entry) }", ["Views/ListenHistoryScreen.swift"], "a new tap ends the one before"),
            Row(".onDisappear { opening?.cancel() }", ["Views/ListenHistoryScreen.swift"], "leaving the page ends the tap"),
            Row("openFailure = ListenHistoryOpen.sentence(", ["Views/ListenHistoryScreen.swift"], "a row without a target keeps its sentence"),
            Row(".sentenceAlert($openFailure)", ["Views/ListenHistoryScreen.swift"], "and the page says it"),
            Row("pushToActive(target.route)", ["Views/LibraryView.swift"], "every target from the player opens its route"),
            Row("ListenHistoryScreen(family: .book)", ["Views/LibraryView.swift"], "the books tab opens the one page"),
            Row("ListenHistoryScreen(family: .music)", ["Views/Music/MusicNavigation.swift"], "the music tab opens the one page"),
            Row("ListeningHistoryRow(route: LibraryListRoute.history", ["Views/LibraryView.swift"], "the books tab ends with its history"),
            Row("ListeningHistoryRow(route: MusicRoute.history", ["Views/Music/MusicView.swift"], "the music tab ends with its history"),
            Row("ListeningHistoryRow(route: PodcastRoute.history", ["Views/PodcastsView.swift"], "the podcast tab ends with its history"),
            Row(".history(family)", [], "no page reads on the main thread"),
            Row(".markUnheard(", [], "a taken back finish goes through the finish mark"),
            Row("self.noteListeningHistory(", ["ViewModels/PlayerViewModel.swift"], "the tick notes a hearing once"),
            Row("PodcastListenLog.shared.followAtStart()", ["ViewModels/AppHousekeeping.swift"], "the log follows its account at the start"),
            Row("ListenHistory.shared.followAtStart()", ["ViewModels/AppHousekeeping.swift"], "the history follows its account at the start"),
            Row("EstimatedPlace.shared.followAtStart()", ["ViewModels/AppHousekeeping.swift"], "the kept places follow their account at the start"),

            // The hand-over of a stock to another account: one mantle, and
            // the logs hold none of it.
            Row(".handOver(", ["Storage/ShelfFollower.swift"], "the mantle alone calls the hand-over"),
            Row("func follow(owner scope: String", ["Providers/MaerPlaylists.swift", "Providers/PodcastSubscriptions.swift",
                                                    "ViewModels/PlaybackNotices.swift"], "stocks with a hand-over of their own"),
            Row("func follow(owner scope: String", ["Storage/ShelfLogOwner.swift"], times: 2, "history and log share the one of ShelfLogOwner"),
            Row("func followAtStart(", ["Storage/ShelfLogOwner.swift", "ViewModels/PlaybackNotices.swift"],
                "history and log share the one of ShelfLogOwner"),
            Row("func followIfHeld(", ["Storage/ShelfLogOwner.swift", "ViewModels/PlaybackNotices.swift"],
                "history and log share the one of ShelfLogOwner"),
            Row("func waitsForHandOver(", [], "history and log keep no wait of their own"),
            Row("func replace(with incoming: Resting?", ["Providers/MaerPlaylists.swift", "Providers/PodcastSubscriptions.swift",
                                                          "Storage/ShelfLogOwner.swift"], "history and log share the one of ShelfLogOwner"),
            Row("func handOver(to scope", ["Storage/ShelfLogOwner.swift"], "history and log share the one of ShelfLogOwner"),

            // Reads of what is stored.
            Row("stringArray(forKey:", [], "a list of texts is read through the door, which sets another kind aside"),
            Row("AppStorageKeys.jumpRing(", [], "the jumps of a title stand in rows, not under a key per title"),
            Row("\"bookmarkCache.\"", ["Storage/CarrierRows.swift"], "only the move names the keys per title"),
            Row("\"jumpRing.\"", ["Models/UserChoiceSync.swift", "Storage/CarrierRows.swift"],
                "only the move and the class of the keys for older builds name them"),
            Row("INSERT INTO stand (", ["Storage/StandStore.swift"], "a stand is inserted by one statement"),
            Row("INSERT INTO stand_flushed (", ["Storage/StandStore.swift"], "a flushed stand is inserted by one statement"),
            Row("appendingPathComponent(\"LocalAudio\"", ["Providers/LocalLibrary.swift"], "only the shared library names its folder"),

            // Downloads and imports.
            Row("failed: downloads.phase[itemId]?.isFailed ?? false, downloaded: downloaded,", ["Views/CardDownloadBadge.swift"], "a failed download leaves a mark on its card"),
            Row("Self.failureClears(", ["Networking/DownloadManager.swift"], "a failure after a cancel clears"),
            Row("notTakenOver = await source.importFiles(urls)", ["Views/LocalFilesView.swift"], "the page keeps how many files failed"),
            Row("Self.notTakenOverLine(notTakenOver)", ["Views/LocalFilesView.swift"], "the import says how many files failed"),

            // What a write takes with it, and what a line may say.
            Row("queue.remove(itemId:", ["ViewModels/PlayerViewModel+Sync.swift"], times: 3,
                "a round, a mark and a later stand of the server take a waiting stand"),
            Row("queue.remove(itemId: item.id, ifStill: queuedBefore)", ["ViewModels/PlayerViewModel+Sync.swift"], times: 2,
                "a round and a mark take only the one they saw"),
            Row("queue.remove(itemId:", ["Providers/ABSPodcastProvider.swift"], times: 2,
                "a mark on an episode takes its waiting place, one mark and many in one go"),
            Row("queue.remove(itemId: item.id, ifStill: queuedBefore)", ["Providers/ABSPodcastProvider.swift"],
                "and only the one it saw"),
            Row("id=\\(key, privacy: .public)", [], "no line names the whole key of a choice, which can be a search term"),
            Row("\"KNOWN servers not written", ["Models/KnownServers.swift"], "a list of servers that does not encode says so"),

            // The statistics page.
            Row("Self.topShows(of: stats)", ["Views/StatsView.swift"], "the page lists the shows by the rule"),
            Row("Self.topStations(of: stats)", ["Views/StatsView.swift"], "the page lists the stations by the rule"),
            Row("Self.stationName(entry.id)", ["Views/StatsView.swift"], "a station without a name shows no id"),
            Row("StatsRankedRow(name: name, duration: formatted(seconds))", ["Views/StatsView.swift"], "both lists draw the one row"),

            // One model per title, the start tab of a harness, the app's end.
            Row("await newViewModel.load(item: detail", ["ViewModels/PlayerCoordinator.swift"], "into a model made for it"),
            Row("let newViewModel = PlayerViewModel(provider: provider)", ["ViewModels/PlayerCoordinator.swift"],
                "each title gets a model of its own"),
            Row("args.contains(\"-uitest\")", [], "no view reads the start's arguments itself"),
        ]

        /// What drifts from a row: a file with the wording more or less often.
        static func drift(_ row: Row, in files: [TreeFile]) -> [String] {
            var counts: [String: Int] = [:]
            for file in files {
                let here = file.squeezed.components(separatedBy: row.wording).count - 1
                if here > 0 { counts[file.path] = here }
            }
            // A second row may hold the same wording in other files.
            let twins = Set(rows.filter { $0.wording == row.wording && $0.files != row.files }.flatMap(\.files))
            return Set(counts.keys).subtracting(twins).union(row.files).sorted().compactMap { path in
                let wanted = row.files.contains(path) ? row.times : 0
                let here = counts[path, default: 0]
                return here == wanted ? nil : "\(row.wording) \(here) times in \(path), \(wanted) in the table"
            }
        }

        @Test("each wording stands exactly where the table says, as often as it says", arguments: rows)
        func askedWhereTheTableSays(_ row: Row) throws {
            let files = try Tree.shared.sources()
            // One file more, and each named file without the wording and with
            // the wording once more.
            let offenders = [TreeFile(path: "Sources/Planted.swift", text: row.wording)] + (try row.files.flatMap { path in
                let text = try files.at(path).squeezed
                return [TreeFile(path: path, text: text.replacingOccurrences(of: row.wording, with: "gone")),
                        TreeFile(path: path, text: text + " " + row.wording)]
            })
            Fence.wholeSet(files, offenders: offenders) { Self.drift(row, in: $0) }
        }

        /// The automatic download asks twice, before the details of an
        /// episode and after them; either question without the records lets
        /// it take what a person paused, or what failed by hand.
        @Test("both questions of the automatic download read what was paused and what failed by hand")
        func bothQuestionsReadTheRecords() throws {
            let run = try Tree.shared.file("Sources/Views/Podcasts/PodcastHelpers.swift")
            let forms = ["paused", "failed"].map {
                Pattern($0 + #"ByHand: (?:place\.ids\()?DownloadManager\.\#($0)ByHand(?:Key\))?\.contains\(item\.id\)"#)
            }
            let once = forms.map { form in
                let found = form.matches(in: run.squeezed).first?[0] ?? ""
                let place = run.squeezed.range(of: found)
                return TreeFile(path: run.path, text: place.map { run.squeezed.replacingCharacters(in: $0, with: "false") } ?? "")
            }
            Fence.eachFile([run], offenders: once) { file in
                forms.compactMap { form in
                    let found = form.count(in: file.squeezed)
                    return found == 2 ? nil : "\(form.text) \(found) times, two questions ask it"
                }
            }
        }

        /// The queued stands of the user before are held until the new token
        /// holds: a wait between them lets another task send in between, and
        /// a step that throws after it leaves the server held.
        @Test("nothing waits between the hold of a switched user and the new token, and nothing throws from there to the release")
        func theHoldAndTheTokenAreOneStep() throws {
            let door = try Tree.shared.file("Sources/ViewModels/AuthViewModel.swift")
            let call = "apiClient.updateToken(token)"
            Fence.eachFile([door], offenders: [
                door.replacing("let stored = storeToken(token)", with: "await Task.yield()\nlet stored = storeToken(token)"),
                door.replacing("apiClient.updateBaseURL(url)", with: "apiClient.updateBaseURL(url)\nawait Task.yield()"),
                door.replacing("await queue.forgetPending(onServer: formerAddress)", with: "try await queue.forgetPending(onServer: formerAddress)"),
            ]) { file in
                guard let hold = file.squeezed.components(separatedBy: "queue.holdForSwitch(").dropFirst().first,
                      let holds = hold.range(of: call) else { return ["the hold or the token is gone"] }
                let before = hold[..<holds.lowerBound]
                guard let release = hold[holds.upperBound...].range(of: "queue.release(server: formerAddress)") else {
                    return ["the server is not let go after the token"]
                }
                let after = hold[holds.upperBound..<release.lowerBound]
                return (before.contains("await ") ? ["a wait stands between the hold and the token"] : [])
                    + (["try ", "try?", "throw "].contains { after.contains($0) } ? ["a step after the token may fail"] : [])
            }
        }
    }
}
