// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import UIKit
@testable import Maer

/// What the requests from outside start, what the lock screen and the
/// widget show, and what a silent push answers.
struct SourcesWidgetsShowTests {
    private func code(_ path: String) throws -> String {
        try FetchAnswerTests.squeezedSource(path)
    }

    // MARK: Continue and a named title

    @Test("a later continue replaces a named title that still waits")
    @MainActor
    func aLaterContinueReplacesTheNamedTitle() {
        let kept = (ResumeRequest.pending, ResumeRequest.pendingItemId, ResumeRequest.askedAt)
        defer {
            ResumeRequest.pending = kept.0
            ResumeRequest.pendingItemId = kept.1
            ResumeRequest.askedAt = kept.2
        }
        ResumeRequest.pending = false
        ResumeRequest.pendingItemId = "li_named_earlier"
        ResumeRequest.askContinue()
        #expect(ResumeRequest.pendingItemId == nil, "the title named earlier starts instead of the one heard last")
        #expect(ResumeRequest.pending)
    }

    @Test("every continue goes through the one door", .needsTheSources)
    func everyContinueGoesThroughTheDoor() throws {
        var setters: [String: Int] = [:]
        for file in ProjectFileIntegrityTests.sourceTexts(in: ["Sources"]) {
            let n = FetchAnswerTests.squeezed(file.text).components(separatedBy: "ResumeRequest.pending = true").count - 1
            if n > 0 { setters[file.name] = n }
        }
        #expect(setters.isEmpty, "a continue set beside the door leaves a named title waiting: \(setters)")
    }

    // MARK: A tap on a new episode at a cold start

    @Test("the cold start of the library carries out a tap that came before it", .needsTheSources)
    func theColdStartCarriesTheTap() throws {
        let library = try code("Sources/Views/LibraryView.swift")
        #expect(library.contains("await handlePendingResumeRequest() await handlePendingPodcastRequest()"),
                "a tap on a new episode before the library listens is never read")
    }

    // MARK: The lock screen after a change of server

    @Test("a found entity holds only under the register it was found under")
    @available(iOS 27, *)
    func aFoundEntityHoldsUnderItsRegister() {
        let at = Date(timeIntervalSince1970: 1_000)
        #expect(!NowPlayingEntities.holds(itemId: "a", identifiers: 1, generation: 1, at: at,
                                          for: "a", generation: 2, now: at),
                "after a sign out or a change of server the old outward id stays on the lock screen")
        #expect(NowPlayingEntities.holds(itemId: "a", identifiers: 1, generation: 1, at: at,
                                         for: "a", generation: 1, now: at.addingTimeInterval(3_600)),
                "a found entity holds for its title under the same register")
        #expect(!NowPlayingEntities.holds(itemId: "a", identifiers: 1, generation: 1, at: at,
                                          for: "b", generation: 1, now: at))
    }

    // MARK: The widget after the app ended

    @Test("a playback that ended with the app leaves a paused snapshot at the step it reached")
    func anEndedPlaybackPauses() throws {
        let now = 10_000.0
        let playing = try #require(WidgetSnapshot.of(itemId: "li_a", title: "A", author: nil, kindSymbol: "book",
                                                     isLive: false, position: 0, duration: 600, rate: 1,
                                                     isPlaying: true, now: now, minutesAhead: 5, remaining: { _ in nil }))
        let at = Date(timeIntervalSince1970: now + 125)
        let stopped = playing.stopped(at: at)
        #expect(!stopped.isPlaying, "the widget runs on for an hour after the app was swiped away")
        #expect(stopped.steps == nil)
        #expect(stopped.fraction == playing.shown(at: at).fraction, "the paused widget shows another place than reached")
        #expect(stopped.itemId == "li_a")
    }

    @Test("the end of the app writes the paused snapshot", .needsTheSources)
    func theEndWritesThePause() throws {
        let app = try code("Sources/MaerApp.swift")
        let end = app.components(separatedBy: "publisher(for: UIApplication.willTerminateNotification)) { _ in").dropFirst().first?
            .components(separatedBy: "}").first ?? ""
        #expect(end.contains("stopWidgetPlayback()"), "the end of the app leaves the widget playing")
        #expect(app.contains(".stopped(at:"), "the end does not pause the snapshot")
    }

    /// An end without the notice (the system ends the app, a crash, an app
    /// already suspended swiped away) leaves the snapshot playing, measured
    /// in the simulator with `simctl terminate`, in front and behind, and the
    /// next start left it so. A process that starts has no player running.
    @Test("the start of the app pauses a snapshot left playing", .needsTheSources)
    func theStartWritesThePause() throws {
        let app = try String(contentsOf: SourceTree.root.appendingPathComponent("Sources/MaerApp.swift"), encoding: .utf8)
        let start = app.components(separatedBy: "\n    init() {").dropFirst().first ?? ""
        #expect(!start.isEmpty, "the precondition: the app has its start")
        let body = start.components(separatedBy: "\n    }\n").first ?? ""
        #expect(body.contains("Self.stopWidgetPlayback()"), "a start leaves a widget playing that no player plays")
    }

    // MARK: The answer to a silent push

    @Test("a silent push that asked no carrier answers no data")
    func aPushWithoutCarrierAnswersNoData() {
        #expect(AppDelegate.pushResult(asked: 0) == .noData, "a push that fetched nothing claims new data")
        #expect(AppDelegate.pushResult(asked: 2) == .newData)
    }

    @Test("the push answers by the carriers it asked", .needsTheSources)
    func thePushAnswersByItsCarriers() throws {
        let app = try code("Sources/MaerApp.swift")
        #expect(app.contains("return Self.pushResult(asked: await CarrierRefreshers.refresh(zone: zone, by: \"push\"))"),
                "the push answers new data whatever it fetched")
    }

    // MARK: The rows a query of Siri or the search reads

    @Test("a kept reading holds while nothing was written on its connection")
    func aKeptReadingHolds() {
        // Both objects live to the end, so their identities differ.
        let first = NSObject()
        let second = NSObject()
        let connection = ObjectIdentifier(first)
        let key = LibraryRowStore.ReadKey(connection: connection, changes: 7)
        #expect(BookQuery.memoHolds(cached: key, now: key), "every query reads the whole library from the disk")
        #expect(!BookQuery.memoHolds(cached: key, now: LibraryRowStore.ReadKey(connection: connection, changes: 8)))
        #expect(!BookQuery.memoHolds(cached: key, now: LibraryRowStore.ReadKey(connection: ObjectIdentifier(second), changes: 7)))
        #expect(!BookQuery.memoHolds(cached: nil, now: key))
        withExtendedLifetime((first, second)) {}
    }

    @Test("two queries read the rows once, a write reads them again")
    func twoQueriesReadOnce() async throws {
        let store = try await LibraryRowStore(connection: try SQLiteConnection(path: ":memory:"))
        _ = try await store.replaceAll(LibraryDiskCache(items: [Self.item("a"), Self.item("b")], progress: [:]))
        _ = await BookQuery.read(rows: store)
        let second = await BookQuery.read(rows: store)
        #expect(second?.map(\.id) == ["a", "b"])
        #expect(await BookQuery.diskReads(of: store) == 1, "the second query read the whole library again")
        _ = try await store.replaceAll(LibraryDiskCache(items: [Self.item("a"), Self.item("b"), Self.item("c")], progress: [:]))
        let after = await BookQuery.read(rows: store)
        #expect(after?.map(\.id) == ["a", "b", "c"], "a kept reading hides a write")
        #expect(await BookQuery.diskReads(of: store) == 2)
    }

    /// The kept reading is keyed by the change count of its own connection,
    /// which counts only that connection's writes. It holds because the
    /// library file has one writer and the queries run in the app on it:
    /// the database opens one connection of its own and the catalog one on
    /// its own file, and the widget does not compile the queries.
    @Test("the library has one writing connection and the queries run beside it", .needsTheSources, .needsTheProjectFile)
    func theQueriesShareTheWriter() throws {
        var opened: [String: Int] = [:]
        for file in ProjectFileIntegrityTests.sourceTexts(in: ["Sources"]) {
            let n = FetchAnswerTests.squeezed(file.text).components(separatedBy: "SQLiteConnection(path:").count - 1
            if n > 0 { opened[file.name] = n }
        }
        #expect(opened == ["MaerDatabase.swift": 1, "CatalogRowStore.swift": 1],
                "another connection writes beside the one the queries key on: \(opened)")
        let project = try SourceTree.text(SourceTree.root.appendingPathComponent("Maer.xcodeproj/project.pbxproj"))
        let widget = project.components(separatedBy: "Exceptions for \"Sources\" folder in \"MaerWidgetsExtension\" target").dropFirst().first?
            .components(separatedBy: "};").first ?? ""
        #expect(!widget.isEmpty, "the widget's list of sources was not found")
        #expect(!widget.contains("AppShortcuts.swift") && !widget.contains("Storage/"),
                "the widget runs the queries or the rows in a process of its own")
    }

    private static func item(_ id: String) -> Maer.LibraryItem {
        Maer.LibraryItem(id: id,
                    media: LibraryItemMedia(metadata: LibraryItemMetadata(title: id, authorName: "A", narratorName: nil,
                                                                          seriesName: nil, genres: nil, publishedYear: nil,
                                                                          description: nil),
                                            duration: 10, chapters: nil, tracks: nil),
                    addedAt: 1)
    }
}
#endif
