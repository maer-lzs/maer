// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Where a book begins: the server's entry, the stand this device saved
/// every few seconds, and the stand it last sent. The start and the
/// diagnosis a person hands over judge these by the same rules, and each
/// way that keeps one of the stands writes it.
@MainActor
struct StartStandTests {
    /// A stand of this device, its moment in seconds after the server's entry.
    nonisolated struct Stand: Sendable {
        let position: Double
        let after: Double
    }

    /// The stands before a start, and what has to come of them.
    nonisolated struct Start: Sendable, CustomTestStringConvertible {
        let testDescription: String
        /// Nil where the server has no entry.
        let server: Double?
        var saved: Stand?
        var sent: Stand?
        /// The server's entry is the one kept with a download.
        var kept = false
        let begins: Double
        /// What the diagnosis says of the same stands.
        let verdict: String
    }

    nonisolated static let fromSaved = "Start würde beim LOKALEN Stand beginnen"
    nonisolated static let fromServer = "Start würde beim SERVER-Stand beginnen"
    nonisolated static let fromSent = "Start würde bei UNSEREM letzten Push beginnen"
    nonisolated static let fromWhatIsThere = "der Start nimmt, was da ist"

    nonisolated static let starts: [Start] = [
        Start(testDescription: "only the server knows it", server: 20, begins: 20, verdict: fromWhatIsThere),
        Start(testDescription: "a newer saved stand ahead", server: 5, saved: Stand(position: 40, after: 60), begins: 40, verdict: fromSaved),
        Start(testDescription: "a newer saved stand behind, a rewind", server: 30, saved: Stand(position: 10, after: 60), begins: 10, verdict: fromSaved),
        Start(testDescription: "an older saved stand", server: 5, saved: Stand(position: 40, after: -60), begins: 5, verdict: fromServer),
        Start(testDescription: "a newer saved stand five seconds away", server: 5, saved: Stand(position: 10, after: 60), begins: 10, verdict: fromSaved),
        Start(testDescription: "a newer saved stand just past five seconds", server: 5, saved: Stand(position: 10.5, after: 60), begins: 10.5, verdict: fromSaved),
        Start(testDescription: "a newer sent stand ahead", server: 5, sent: Stand(position: 40, after: 60), begins: 40, verdict: fromSent),
        Start(testDescription: "a newer sent stand behind", server: 30, sent: Stand(position: 10, after: 60), begins: 30, verdict: fromWhatIsThere),
        Start(testDescription: "a newer sent stand behind an old kept entry", server: 30, sent: Stand(position: 10, after: 60), kept: true,
              begins: 10, verdict: fromSent),
        Start(testDescription: "an older sent stand behind a kept entry", server: 30, sent: Stand(position: 10, after: -60), kept: true,
              begins: 30, verdict: fromWhatIsThere),
        Start(testDescription: "a jump to the very beginning the server took, over an old kept entry", server: 30,
              sent: Stand(position: 0, after: 60), kept: true, begins: 0, verdict: fromSent),
        Start(testDescription: "a stand heard after the sent one, before the server dated that one", server: 40,
              saved: Stand(position: 8, after: -30), sent: Stand(position: 40, after: -60), begins: 8, verdict: fromSaved),
        Start(testDescription: "a stand heard after the sent one, and another device wrote since", server: 50,
              saved: Stand(position: 8, after: -30), sent: Stand(position: 40, after: -60), begins: 50, verdict: fromServer),
        Start(testDescription: "an older sent stand", server: 5, sent: Stand(position: 40, after: -60), begins: 5, verdict: fromWhatIsThere),
        Start(testDescription: "a newer sent stand five seconds ahead", server: 5, sent: Stand(position: 10, after: 60), begins: 10, verdict: fromSent),
        Start(testDescription: "a sent stand and no entry of the server", server: nil, sent: Stand(position: 40, after: 60), begins: 40, verdict: fromSent),
        Start(testDescription: "a newer saved and a newer sent stand", server: 5, saved: Stand(position: 30, after: 60),
              sent: Stand(position: 40, after: 30), begins: 30, verdict: fromSaved),
        Start(testDescription: "a newer saved stand beside the entry and an older sent one ahead", server: 5, saved: Stand(position: 8, after: 60),
              sent: Stand(position: 40, after: 30), begins: 8, verdict: fromSaved),
        Start(testDescription: "a saved stand and no entry of the server", server: nil, saved: Stand(position: 40, after: 60),
              begins: 40, verdict: fromSaved),
        Start(testDescription: "a saved stand and a later sent one", server: 5, saved: Stand(position: 30, after: 30),
              sent: Stand(position: 40, after: 60), begins: 40, verdict: fromSent),
    ]

    private static func model(_ server: CutOffServer, downloads: DownloadManager = .shared) -> PlayerViewModel {
        PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true },
                        downloads: downloads, stats: OwnStats.make())
    }

    @Test("a start takes the newest stand the device knows", .heldTrack, .ownStores, arguments: starts)
    func aStartTakesTheRightStand(_ start: Start) async throws {
        let id = "start-\(UUID().uuidString)"
        let server = CutOffServer(file: try HeldTrack.address(), position: start.server ?? 0)
        let entry = server.lastUpdate
        if start.server == nil { server.lastUpdate = 0 }
        if let saved = start.saved {
            ListeningStore.record(id, position: saved.position, duration: 60, atMs: entry + saved.after * 1000)
        }
        if let sent = start.sent {
            ListeningStore.noteFlushed(id, position: sent.position, atMs: entry + sent.after * 1000)
        }
        let item = try await server.fetchItemDetail(itemId: id)
        let model = Self.model(server)
        defer { model.stop() }
        await model.load(item: item, isOfflineFallback: start.kept)
        #expect(model.currentTime == start.begins)
    }

    /// A downloaded title whose kept detail names no stand opens over the
    /// server's answer of now, on the way of the download all the same.
    @Test("a detail fetched now is no kept one, whatever way opens it: a sent stand behind it does not begin", .heldTrack, .ownStores)
    func aFetchedDetailIsNotKept() async throws {
        let id = "fetched-\(UUID().uuidString)"
        let server = CutOffServer(file: try HeldTrack.address(), position: 30)
        ListeningStore.noteFlushed(id, position: 10, atMs: server.lastUpdate + 60_000)
        let model = Self.model(server)
        defer { model.stop() }
        await model.load(item: try await server.fetchItemDetail(itemId: id), isOfflineFallback: true, detailIsKept: false)
        #expect(model.currentTime == 30)
    }

    @Test("a saved stand beside the server's entry begins the title and says nothing", .heldTrack, .ownStores)
    func aStandBesideTheEntrySaysNothing() async throws {
        let id = "beside-\(UUID().uuidString)"
        let server = CutOffServer(file: try HeldTrack.address(), position: 5)
        ListeningStore.record(id, position: 8, duration: 60, atMs: server.lastUpdate + 60_000)
        let model = Self.model(server)
        defer { model.stop() }
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        #expect(model.currentTime == 8, "the precondition: the saved stand begins")
        #expect(model.sourceHint == nil, "it says \(String(describing: model.sourceHint))")
    }

    @Test("the diagnosis names the stand a start would take", arguments: starts)
    func theDiagnosisJudgesLikeTheStart(_ start: Start) {
        let entry: Double = 1_700_000_000_000
        let sources = ProgressDiagnosis.BookSources(
            serverPosition: start.kept ? 50 : start.server, serverUpdatedAtMs: start.server == nil ? nil : entry + (start.kept ? 3_600_000 : 0),
            localPosition: start.saved?.position, localSavedAtMs: start.saved.map { entry + $0.after * 1000 },
            cachedPosition: start.kept ? start.server : nil, cachedUpdatedAtMs: start.kept ? entry : nil,
            flushedPosition: start.sent?.position, flushedAtMs: start.sent.map { entry + $0.after * 1000 },
            duration: 60, isDownloaded: start.kept, pendingSyncOperations: 0)
        let report = ProgressDiagnosis.bookReport(title: "Book", sources: sources, now: entry / 1000,
                                                  format: { "\($0)" }, formatTime: { "\($0)" })
        let said = [Self.fromSaved, Self.fromServer, Self.fromSent, Self.fromWhatIsThere].filter { report.contains($0) }
        #expect(said == [start.verdict])
        #expect((report + "\n").contains("Startstelle: \(start.begins)\n"), "the report names another place: \(report)")
    }

    /// The server's answer to the pause makes the saved stand needless. A
    /// downloaded book then has the sent stand alone: its cached detail is
    /// the one of the day it was downloaded.
    @Test("a pause the server took leaves the sent stand, and a start without the server begins there", .heldTrack, .needsAudio, .ownStores)
    func aSyncLeavesTheSentStand() async throws {
        let id = "sent-\(UUID().uuidString)"
        // Held: a tick of a real file writes its own place over the one set here.
        let server = CutOffServer(file: try HeldTrack.address(), position: 5)
        let old = try await server.fetchItemDetail(itemId: id)
        let first = Self.model(server)
        defer { first.stop() }
        await first.load(item: old)
        await first.reconcileWithServer()
        first.isPlaying = true
        first.currentTime = 40
        first.pause()
        try #require(ListeningStore.backup(id)?.first == 40, "the precondition: the pause saved its stand")
        try await TaskWait.required(first.pauseRound, "the pause's round")
        #expect(server.position == 40, "the precondition: the server took the pause")
        #expect(ListeningStore.flushed(id)?.first == 40)
        #expect(ListeningStore.backup(id) == nil)
        first.stop()
        try await TaskWait.required(first.stopRound, "the stop's round")

        let later = Self.model(server)
        defer { later.stop() }
        await later.load(item: old)
        #expect(later.currentTime == 40)
    }

    /// The cached detail is where a downloaded book begins without a server.
    @Test("the server's answer goes into the cached detail of a downloaded book", .heldTrack, .ownStores)
    func theAnswerReachesTheCachedDetail() async throws {
        let own = try OwnFolder()
        defer { own.remove() }
        let id = "cached-\(UUID().uuidString)"
        let server = CutOffServer(file: try HeldTrack.address(), position: 5)
        let old = try await server.fetchItemDetail(itemId: id)
        try own.write(Data(repeating: 7, count: 64), to: "Downloads/\(id)/0.m4b")
        let rows = try await KeyedRowStore<LibraryItemDetail>(connection: try own.database().connection(), table: .downloadMeta)
        _ = try await rows.apply(previous: [:], current: [id: old])
        let downloads = DownloadManager(documents: own.url, database: own.database())
        await downloads.ensureScanned()
        try #require(downloads.isDownloaded(itemId: id), "the precondition: the book is downloaded")

        let model = Self.model(server, downloads: downloads)
        defer { model.stop() }
        await model.load(item: old)
        // Another device listened on; near enough that nothing jumps here.
        server.position = 9
        server.lastUpdate += 60_000
        await model.reconcileWithServer()
        #expect(downloads.loadCachedDetail(forItemId: id)?.userMediaProgress?.currentTime == 9)
    }

    /// The clock of the player answers outside the case's task, so the
    /// stands are the simulator's, under ids of their own.
    @Test("playback saves its stand on the device, whatever the title comes from", .needsAudio,
          arguments: ["", "local:", "rss:", "abspod:", "sub:", "jf:"])
    func playbackSavesItsStand(_ namespace: String) async throws {
        let file = try TickWorkTests().tone(seconds: 10)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "\(namespace)tick-\(UUID().uuidString)"
        defer { ListeningStore.forgetUserDeleted(id) }
        let server = CutOffServer(file: file.path, position: 0)
        let model = Self.model(server)
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        try #require(ListeningStore.backup(id) == nil, "the precondition: nothing is saved yet")
        model.play()
        await eventually("the running playback saved its stand") { (ListeningStore.backup(id)?.first ?? 0) > 0 }
        #expect(model.isPlaying, "the stand came from the playback, not from a halt")
        model.stop()
        try await TaskWait.required(model.stopRound, "the stop's round")
    }
}
#endif
