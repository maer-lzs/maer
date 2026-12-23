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
}
#endif
