// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The waits of the tests, counted per file. A wait is a call that lets
/// time pass (`Task.sleep(`, `usleep(`, `Thread.sleep(`). The reading of
/// row 32 sorted each into justified ones (bounded polling P, a delay a
/// stand-in plants L, real time the code measures T) and fixed waits F that
/// are to go, or F? (a negative window without an event). The stock holds
/// each file at its count with that split; it only falls, a package at a
/// time, and the fence locks both directions.
struct WaitStockFenceTests {
    /// What lets time pass.
    static let waits = ["Task.sleep(", "usleep(", "Thread.sleep("]

    /// Each file with its count and its split from the reading of row 32.
    nonisolated static let stock: [String: (count: Int, reason: String)] = [
        "AbsCoverFormsTests.swift": (1, "begruendet 1"),
        "AccessFollowersTests.swift": (1, "begruendet 1"),
        "ArtworkVerdictTests.swift": (3, "begruendet 3"),
        "BackgroundRefreshHandlerTests.swift": (1, "begruendet 1"),
        "BottomBarStateTests.swift": (2, "begruendet 2"),
        "BrowseTests.swift": (1, "begruendet 1"),
        "BulkImportTests.swift": (9, "begruendet 8, F? 1 mit Grund im Code (settledCount: kein Ereignis fuer eine Anfrage, die nicht kommt)"),
        "CarPlayCostTests.swift": (1, "begruendet 1 (T: die Abtastung der Messung)"),
        "CatalogAreaShuffleTests.swift": (1, "begruendet 1 (L: die gepflanzte Verzoegerung der Ziehung)"),
        "CatalogCoverAddressTests.swift": (3, "begruendet 2, F? 1 mit Grund im Code (das Cover laedt in zwei Tasks, die der Player nicht zurueckgibt)"),
        "CatalogDatabaseTests.swift": (2, "begruendet 2"),
        "CatalogIndexTests.swift": (1, "begruendet 1"),
        "CatalogLoaderWitnessTests.swift": (1, "begruendet 1 (L: die gepflanzte Antwort, die nie kommt)"),
        "ChapterEntryTests.swift": (2, "P 2"),
        "ContinueBySourceTests.swift": (2, "begruendet 2"),
        "ContinueFollowsListeningTests.swift": (3, "P 3 (eines davon fragt mit Grenze, bis das Modell das fruehe Ereignis behielt)"),
        "CoverFetchLeaveTests.swift": (1, "L 1 (der gepflanzte Abruf)"),
        "CoverMemoryTests.swift": (1, "begruendet 1"),
        "CoverPeakMeasureTests.swift": (1, "begruendet 1"),
        "DeviceSwitchTests.swift": (3, "begruendet 3"),
        "DownloadSilenceTests.swift": (2, "begruendet 2"),
        "EmptyStateViewTests.swift": (1, "F 1 bleibt mit Grund im Code (SwiftUI meldet nicht, wann die erste Zeile einer Liste gezeichnet ist)"),
        "FailedLoadTests.swift": (4, "begruendet 2, F? 2 mit Grund im Code (kein Ereignis fuer eine Bewegung oder einen Neubau, die nicht kommen; nicht jede spaetere Quelle ist gelesen)"),
        "FeedAdoptionPendingTests.swift": (3, "P 3"),
        "FreeCatalogTests.swift": (2, "begruendet 2"),
        "GlobalSearchTests.swift": (4, "begruendet 4 (L 3, P 1)"),
        "GutenbergFirstSoundTests.swift": (2, "begruendet 2"),
        "GutenbergPlaceTests.swift": (3, "begruendet 3"),
        "HaltStandTests.swift": (3, "P 3"),
        "HomeSectionsTests.swift": (3, "begruendet 3"),
        "HostCourtesyTests.swift": (1, "P 1 (isOwn mit Grenze abgefragt)"),
        "InOrderLoadsTests.swift": (3, "begruendet 3"),
        "LeftAccountStandTests.swift": (1, "P 1 (waitFor)"),
        "LocalSubscribeDoorTests.swift": (1, "begruendet 1"),
        "MaerSyncAnswerTests.swift": (2, "begruendet 2"),
        "MaerSyncCarrierTests.swift": (1, "begruendet 1 (P: settle)"),
        "MaerUITests.swift": (3, "begruendet 3"),
        "MusicViewModelTests.swift": (1, "begruendet 1"),
        "MusopenPrefetchTests.swift": (1, "begruendet 1"),
        "NoticeExpiryOwnTests.swift": (1, "begruendet 1"),
        "NoticeTimerTests.swift": (1, "begruendet 1"),
        "OpenGenerationTests.swift": (1, "begruendet 1"),
        "OrdersWaitForProgressTests.swift": (2, "begruendet 2"),
        "OutwardItemRefTests.swift": (1, "begruendet 1"),
        "PlannedQueueTests.swift": (1, "P 1 (waitFor)"),
        "PlaybackNoticesTests.swift": (1, "begruendet 1"),
        "PlaylistOwnerTests.swift": (1, "begruendet 1"),
        "PodcastNotesTests.swift": (1, "begruendet 1"),
        "PodcastsRecomputeScopeTests.swift": (2, "P 2 (settle, das Abfragen nach dem Schub)"),
        "ResumeStandTests.swift": (2, "P 2"),
        "RowKeeperTests.swift": (1, "begruendet 1"),
        "RenewalOutcomeTests.swift": (2, "P 1 (waitFor), T 1 (die zweite Anfrage geht nach der ersten)"),
        "SecondarySourcesParallelTests.swift": (1, "begruendet 1"),
        "ServerConflictWordsTests.swift": (1, "begruendet 1"),
        "ServerHeadersTests.swift": (9, "begruendet 9"),
        "ShownAndReportedTests.swift": (1, "begruendet 1"),
        "SignInStreamTests.swift": (2, "P 1 (waitFor), F? 1 mit Grund im Code (ein gestoppter AVPlayer meldet nicht, dass nichts mehr kommt)"),
        "SizingGateTests.swift": (2, "P 2 (until, das Abfragen der Freigabe)"),
        "SourceBudgetTests.swift": (3, "begruendet 3"),
        "StallHintTests.swift": (1, "begruendet 1"),
        "StandCarrierTests.swift": (1, "begruendet 1"),
        "StatsFirstStandTests.swift": (2, "begruendet 2"),
        "StoppedStaysStoppedTests.swift": (1, "begruendet 1"),
        "StreamAccessTests.swift": (8, "P 1 (waitFor), L 1 (die gehaltene Antwort der Quelle), T 2 (die Abtastung der gezeigten Stelle), F? 4 mit Grund im Code (kein Ereignis fuer einen Neubau, eine Anfrage oder eine Bewegung, die nicht kommen)"),
        "SubscriptionFamilyServerTests.swift": (1, "begruendet 1"),
        "SubscriptionOwnerTests.swift": (5, "P 5 (follow mit Grenze abgefragt)"),
        "TaskWaitTests.swift": (1, "P 1 (TaskWait.ends: die eine Grenze eines Wartens auf eine Aufgabe, die nie enden kann; die Zeugen warten auf Ereignisse und begrenzen nur hier)"),
        "TickWorkTests.swift": (2, "begruendet 2"),
        "TileDwellTests.swift": (3, "T 3 (die Kachel geht mitten in ihrem Verweilen)"),
        "TokenRenewalTests.swift": (1, "begruendet 1"),
        "TrackEndPublishTests.swift": (1, "begruendet 1"),
        "TrackFileSizeTests.swift": (2, "begruendet 2"),
        "TrackGapTests.swift": (1, "begruendet 1"),
        "TwoTilesAskOnceTests.swift": (1, "begruendet 1"),
        "WidgetLineTests.swift": (1, "begruendet 1"),
    ]

    /// The waits in a text: lines outside comments that call one, a name in
    /// a string literal left out (the fences name them as text).
    static func count(in text: String) -> Int {
        text.components(separatedBy: "\n").filter { line in
            guard !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") else { return false }
            guard let hit = Self.waits.compactMap({ line.range(of: $0) }).min(by: { $0.lowerBound < $1.lowerBound }) else {
                return false
            }
            return line[line.startIndex..<hit.lowerBound].filter { $0 == "\"" }.count % 2 == 0
        }.count
    }

    @Test("the counter counts a call and leaves a comment and a string alone")
    func theCounterIsCalibrated() {
        // Built from parts, so this file's own lines name no wait as a call.
        let wait = "Task." + "sleep("
        #expect(Self.count(in: "        try await \(wait)for: .milliseconds(100))") == 1)
        #expect(Self.count(in: "    // try await \(wait)for: .seconds(1))") == 0)
        #expect(Self.count(in: "        #expect(code.contains(\"\(wait)\"))") == 0)
        #expect(Self.count(in: "u" + "sleep(1000)\nThread." + "sleep(forTimeInterval: 1)") == 2)
    }

    /// The tasks the witnesses waited for with a time are handed back; the
    /// app calls as before and lets them run.
    @Test("the three tasks a witness waits for are handed back, and the app calls as before", .needsTheSources)
    func theTasksAreHandedBack() throws {
        let subs = FetchAnswerTests.squeezed(try SourceTree.text(
            SourceTree.root.appendingPathComponent("Sources/Providers/PodcastSubscriptions.swift")))
        let downloads = FetchAnswerTests.squeezed(try SourceTree.text(
            SourceTree.root.appendingPathComponent("Sources/Networking/DownloadManager.swift")))
        #expect(subs.contains("@discardableResult func adoptCloudSubscriptions(added: [(feedURL: String, t: Double)], removed: [String]) -> Task<Void, Never> {"))
        #expect(subs.contains("@discardableResult func retryAdoption(feedKey: String) -> Task<Void, Never>? {"))
        #expect(downloads.contains("@discardableResult func resumeDownload(itemId: String) -> Task<Void, Never>? {"))
        #expect(subs.contains("self?.adoptCloudSubscriptions(added: added, removed: removed)"), "the app's adoption is called otherwise")
        #expect(subs.contains("for key in keys { retryAdoption(feedKey: key) }"), "the app's retry is called otherwise")
    }

    /// The seam of the stop's round: the stop keeps the task it started,
    /// only readable from outside, and the app calls `stop` as before.
    @Test("the stop keeps its sync round for a witness, and the app stops as before", .needsTheSources)
    func theStopKeepsItsRound() throws {
        let player = FetchAnswerTests.squeezed(try SourceTree.text(
            SourceTree.root.appendingPathComponent("Sources/ViewModels/PlayerViewModel.swift")))
        #expect(player.contains("private(set) var stopRound: Task<Void, Never>?"))
        #expect(player.contains("stopRound = Task { await syncProgress(.stop) }"), "the stop's round is not the one kept")
        #expect(player.contains("func stop(caller: String = #function) {"), "the stop's signature changed for the app's callers")
        #expect(player.contains("private(set) var pauseRound: Task<Void, Never>?"))
        #expect(player.contains("pauseRound = Task { await syncProgress(.pause) }"), "the pause's round is not the one kept")
    }

    /// The seam of the planner's stop: the tasks a stop lets go are kept
    /// only in DEBUG, for `_testSettled`; the app's stop is as before.
    @Test("the planner keeps the tasks its stop lets go only in DEBUG, for a witness", .needsTheSources)
    func theStoppedTasksAreDebugOnly() throws {
        let (named, outside) = try Self.debugOnly("stoppedTasks", in: "Sources/ViewModels/StreamPlanner.swift")
        #expect(named >= 3, "the seam is not where it was read: \(named) lines name it")
        #expect(outside.isEmpty, "the stopped tasks are named outside DEBUG at lines \(outside)")
    }

    /// The seam of the cover flight: how many tiles wait on it is told only
    /// in DEBUG, to a witness.
    @Test("the cover flight tells how many tiles wait on it only in DEBUG, for a witness", .needsTheSources)
    func theCoverFlightCountIsDebugOnly() throws {
        let (named, outside) = try Self.debugOnly("func waiting(for url: URL)", in: "Sources/Networking/Artwork.swift")
        #expect(named == 1, "the seam is not where it was read: \(named) lines name it")
        #expect(outside.isEmpty, "the count of the cover flight is told outside DEBUG at lines \(outside)")
    }

    /// The seam of the flights: their waiters and whether one flies are told
    /// only in DEBUG, to a witness.
    @Test("the flights tell their waiters and whether one flies only in DEBUG, for a witness", .needsTheSources)
    func theFlightCountsAreDebugOnly() throws {
        for token in ["func waiterCount(for key: String)", "func isFlying(_ key: String)"] {
            let (named, outside) = try Self.debugOnly(token, in: "Sources/Networking/CoalescedFlights.swift")
            #expect(named == 1, "\(token) is not where it was read: \(named) lines")
            #expect(outside.isEmpty, "\(token) stands outside DEBUG at lines \(outside)")
        }
    }

    /// The seam of the search: its run is readable, set only by the model,
    /// and no app code beside the model reads it; only witnesses wait for it.
    @Test("the search's run is readable for a witness, and no app code beside the model reads it", .needsTheSources)
    func theSearchRunIsReadOnlyForWitnesses() throws {
        let model = FetchAnswerTests.squeezed(try SourceTree.text(
            SourceTree.root.appendingPathComponent("Sources/ViewModels/GlobalSearchModel.swift")))
        #expect(model.contains("private(set) var runTask: Task<Void, Never>?"))
        var readers: [String] = []
        for file in SourceTree.files(under: SourceTree.root.appendingPathComponent("Sources"))
        where file.pathExtension == "swift" && file.lastPathComponent != "GlobalSearchModel.swift" {
            if SyncContractFenceTests.stripped(try SourceTree.text(file)).contains(".runTask") { readers.append(file.lastPathComponent) }
        }
        #expect(readers.isEmpty, "app code reads the search's run: \(readers)")
    }

    /// The seam of the stands hand-over: the last one is kept only in DEBUG,
    /// for `settleStands`; the app hands over as before.
    @Test("the session keeps its last stands hand-over only in DEBUG, for a witness", .needsTheSources)
    func theStandsHandOverIsDebugOnly() throws {
        let (named, outside) = try Self.debugOnly("lastStandsHandOver", in: "Sources/Networking/MaerSyncCarriers.swift")
        #expect(named >= 3, "the seam is not where it was read: \(named) lines name it")
        #expect(outside.isEmpty, "the last hand-over is named outside DEBUG at lines \(outside)")
    }

    /// The seam of the early listening event: whether the model kept it is
    /// told only in DEBUG, to a witness.
    @Test("the library model tells that it kept an early listening event only in DEBUG, for a witness", .needsTheSources)
    func theKeptRevisionIsDebugOnly() throws {
        let (named, outside) = try Self.debugOnly("var keepsRevision: Bool", in: "Sources/ViewModels/LibraryViewModel.swift")
        #expect(named == 1, "the seam is not where it was read: \(named) lines")
        #expect(outside.isEmpty, "the kept event is told outside DEBUG at lines \(outside)")
    }

    /// The seam of the playlist send: the send of a local change is kept,
    /// only readable from outside, and the app notes its changes as before.
    @Test("the playlist sync keeps the send of a local change for a witness, and the app notes changes as before", .needsTheSources)
    func thePlaylistSendIsKept() throws {
        let sync = FetchAnswerTests.squeezed(try SourceTree.text(
            SourceTree.root.appendingPathComponent("Sources/Networking/MaerPlaylistCloudSync.swift")))
        #expect(sync.contains("private(set) var sendTask: Task<Void, Never>?"))
        #expect(sync.contains("sendTask = Task { [weak self] in"), "the send kept is not the one started")
        #expect(sync.contains("func noteLocalChange() {"), "noting a change has another form for the app's callers")
    }

    /// The seam of the line of turns: whether an ask waits for its turn is
    /// told only in DEBUG, to a witness, in the line, the planner and the player.
    @Test("whether an ask waits for its turn is told only in DEBUG, for a witness", .needsTheSources)
    func theWaitForATurnIsDebugOnly() throws {
        let places = [("func isWaiting(_ key: Key)", "Sources/Models/TurnLine.swift"),
                      ("func _testWaitsForTurn(_ url: URL)", "Sources/ViewModels/StreamPlanner.swift"),
                      ("func _testWaitsForTurn(track index: Int)", "Sources/ViewModels/PlayerViewModel.swift")]
        for (token, path) in places {
            let (named, outside) = try Self.debugOnly(token, in: path)
            #expect(named == 1, "\(token) is not where it was read: \(named) lines")
            #expect(outside.isEmpty, "\(token) stands outside DEBUG at lines \(outside)")
        }
    }

    /// The seam of the podcasts' recompute scope: its recomputes are counted
    /// only in DEBUG, for a witness, and its token rule is readable.
    @Test("the recompute scope counts its recomputes only in DEBUG, and its token rule is readable for a witness", .needsTheSources)
    func theRecomputeCountIsDebugOnly() throws {
        let (named, outside) = try Self.debugOnly("recomputes", in: "Sources/Views/PodcastsView.swift")
        #expect(named == 2, "the seam is not where it was read: \(named) lines name it")
        #expect(outside.isEmpty, "the recomputes are counted outside DEBUG at lines \(outside)")
        let view = FetchAnswerTests.squeezed(try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Views/PodcastsView.swift")))
        #expect(view.contains("static func compute() -> String {") && !view.contains("private static func compute() -> String {"))
    }

    /// The lines outside comments that name `token`, and those of them that
    /// stand outside an `#if DEBUG` block.
    private static func debugOnly(_ token: String, in path: String) throws -> (named: Int, outside: [Int]) {
        let lines = try SourceTree.text(SourceTree.root.appendingPathComponent(path)).components(separatedBy: "\n")
        var inDebug = false
        var outside: [Int] = []
        var named = 0
        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "#if DEBUG" { inDebug = true }
            if trimmed == "#endif" { inDebug = false }
            guard !trimmed.hasPrefix("//"), line.contains(token) else { continue }
            named += 1
            if !inDebug { outside.append(index + 1) }
        }
        return (named, outside)
    }

    @Test("Fence: the waits of the tests stand at their stock, file by file, and only fall", .needsTheSources)
    func theWaitsStandAtTheirStock() throws {
        var counts: [String: Int] = [:]
        for folder in ["MaerTests", "MaerUITests"] {
            for file in SourceTree.files(under: SourceTree.root.appendingPathComponent(folder)) where file.pathExtension == "swift" {
                let found = Self.count(in: try SourceTree.text(file))
                if found > 0 { counts[file.lastPathComponent, default: 0] += found }
            }
        }
        let drift = StockDrift.findings(counts: counts, stock: Self.stock.mapValues(\.count))
        #expect(drift.isEmpty, "waits past the stock, or a stock above the count: \(drift)")
        #expect(Self.stock.values.allSatisfy { !$0.reason.isEmpty })
    }
}
#endif
