// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Network
import os
import Testing
@testable import Maer

/// At a source with a progress server the backup of the device answers no
/// start: the server is asked before the backup is written, and then the
/// younger of the two stands is taken, forwards as well as backwards.
/// Serial: the cases share the offline queue.
@MainActor
@Suite(.serialized)
struct RestoreAsksFirstTests {
    /// A progress server that can be out of reach and writes down every
    /// write, with the finished flag it was given.
    final class Server: AudioProvider {
        let file: String
        var duration: Double = 60
        var position: Double
        var lastUpdate: Double
        var finished = false
        var offline = false
        var writes: [Double] = []
        /// The title comes, its progress does not read.
        var progressIsUnread = false
        /// What the player asked: the whole detail, or only the moment.
        private(set) var detailReads = 0
        private(set) var momentReads = 0
        let id: String
        init(file: String, id: String, position: Double, minutesAgo: Double) {
            self.file = file
            self.id = id
            self.position = position
            self.lastUpdate = RestoreAsksFirstTests.ago(minutesAgo)
        }
        var providerId: String { "restore-asks" }
        var keepsMarksOnDevice: Bool { false }
        var capabilities: ProviderCapabilities { [.progressSync] }
        var streamAuthHeaders: [String: String] { [:] }
        private func reach() throws { if offline { throw URLError(.notConnectedToInternet) } }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
        func detail(position: Double, lastUpdate: Double, finished: Bool = false) -> LibraryItemDetail {
            LibraryItemDetail(
                id: id,
                media: LibraryItemMedia(metadata: nil, duration: duration, chapters: nil, tracks: [
                    ABSAudioTrack(index: 0, startOffset: 0, duration: duration, contentUrl: file, metadata: nil),
                ]),
                userMediaProgress: MediaProgress(currentTime: position, duration: duration, progress: nil,
                                                 isFinished: finished, lastUpdate: lastUpdate))
        }
        /// The detail as it lay with the download: an old answer.
        var kept: LibraryItemDetail { detail(position: 2, lastUpdate: RestoreAsksFirstTests.ago(600)) }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
            try reach()
            detailReads += 1
            let known = detail(position: position, lastUpdate: lastUpdate, finished: finished)
            guard progressIsUnread else { return known }
            return LibraryItemDetail(id: id, media: known.media, userMediaProgress: nil, progressIsUnread: true)
        }
        func serverMoment(itemId: String) async throws -> Double? {
            try reach()
            momentReads += 1
            return lastUpdate
        }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? {
            contentPath.hasPrefix("http") ? URL(string: contentPath) : URL(fileURLWithPath: contentPath)
        }
        func fetchAllProgress() async throws -> [String: BookProgress] {
            try reach()
            return [id: BookProgress(fraction: position / duration, isFinished: finished, lastUpdate: lastUpdate, currentTime: position)]
        }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {
            try reach()
            position = currentTime
            finished = isFinished
            lastUpdate = max(Date().timeIntervalSince1970 * 1000, lastUpdate + 1)
            writes.append(currentTime)
        }
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    nonisolated static func ago(_ minutes: Double) -> Double { Date().timeIntervalSince1970 * 1000 - minutes * 60_000 }

    /// Runs a case with a server, a player and a clean store afterwards.
    private static func with(position: Double, minutesAgo: Double, backup: Double?, backupMinutesAgo: Double = 10,
                             _ body: (Server, PlayerViewModel) async throws -> Void) async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "restore-asks-\(UUID().uuidString)"
        let server = Server(file: file.path, id: id, position: position, minutesAgo: minutesAgo)
        if let backup { ListeningStore.record(id, position: backup, duration: 60, atMs: ago(backupMinutesAgo)) }
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        try await body(server, model)
        model.stop()
        await model.stopRound?.value // may be nil: a stop of a silent player keeps its round, nothing is asked of it here
        await SyncQueue.shared.remove(itemId: id, ifStill: SyncQueue.shared.pendingUpdate(itemId: id))
        ListeningStore.clearBackup(id)
        ListeningStore.forgetUserDeleted(id)
    }

    @Test("a backup over a kept detail is not written before the server is asked; the server's younger stand is taken", .needsAudio)
    func theServerIsAskedFirst() async throws {
        try await Self.with(position: 45, minutesAgo: 1, backup: 25) { server, model in
            await model.load(item: server.kept, isOfflineFallback: true)
            #expect(model.currentTime == 25, "the precondition: the start stands on the backup")
            #expect(server.writes.isEmpty, "the backup went out before the server was asked: \(server.writes)")
            await model.reconcileWithServer()
            #expect(model.currentTime == 45, "the player stands at \(model.currentTime)")
            #expect(server.position == 45 && server.writes.isEmpty, "the server's younger stand was written over: \(server.writes)")
            #expect(SyncQueue.shared.pendingUpdate(itemId: server.id) == nil, "the older stand still waits to go out")
        }
    }

    @Test("while nobody knows who signed in, the answer their access gets moves and removes nothing; once it is the same person it counts", .needsAudio)
    func anAnswerForAnotherAccountIsNotTaken() async throws {
        try await Self.with(position: 45, minutesAgo: 1, backup: 25) { server, model in
            var turn = 0
            model.musicAccount = { _ in MusicAccountSwitch.Account(turn: turn) }
            await model.load(item: server.kept, isOfflineFallback: true)
            await SyncQueue.shared.enqueue(itemId: server.id, currentTime: 25, duration: 60, isFinished: false, atMs: Self.ago(10))
            // Far above the counts of the app, which other cases raise.
            turn = 1_000_000
            await model.reconcileWithServer()
            #expect(model.currentTime == 25, "the title went to the place of whoever signed in: \(model.currentTime)")
            #expect(SyncQueue.shared.pendingUpdate(itemId: server.id)?.currentTime == 25, "the stand that waits is gone")
            #expect(ListeningStore.backup(server.id)?.first == 25, "the stand kept here is gone")
            #expect(server.writes.isEmpty)
            turn = 0
            await model.reconcileWithServer()
            #expect(model.currentTime == 45, "the start stays unanswered for the same person")
            #expect(SyncQueue.shared.pendingUpdate(itemId: server.id) == nil)
        }
    }

    @Test("the younger stand of the server is taken backwards too", .needsAudio)
    func backwardsToTheServer() async throws {
        try await Self.with(position: 10, minutesAgo: 1, backup: 25) { server, model in
            await model.load(item: server.kept, isOfflineFallback: true)
            await model.reconcileWithServer()
            #expect(model.currentTime == 10, "the player stands at \(model.currentTime)")
            #expect(server.position == 10 && server.writes.isEmpty, "\(server.writes)")
        }
    }

    @Test("through the play: the server's younger stand is where the sound starts", .needsAudio)
    func thePlayAsksFirst() async throws {
        try await Self.with(position: 45, minutesAgo: 1, backup: 25) { server, model in
            await model.load(item: server.kept, isOfflineFallback: true)
            await model.playWithServerCheck(caller: "restore asks")
            try await TaskWait.required(model.reconcileRetry, "the loop of tries")
            #expect(model.currentTime >= 45, "the player stands at \(model.currentTime)")
            #expect(server.writes.allSatisfy { $0 >= 45 }, "\(server.writes)")
        }
    }

    @Test("the device's younger stand goes out after the answer, forwards and backwards", .needsAudio, arguments: [40.0, 12.0])
    func theDeviceIsYounger(backup: Double) async throws {
        try await Self.with(position: 25, minutesAgo: 60, backup: backup) { server, model in
            await model.load(item: server.kept, isOfflineFallback: true)
            await model.reconcileWithServer()
            #expect(model.currentTime == backup, "the player stands at \(model.currentTime)")
            #expect(server.position == backup, "the device's younger stand did not go out: \(server.position)")
            #expect(SyncQueue.shared.pendingUpdate(itemId: server.id) == nil)
            #expect(model.pendingServerConflict == nil, "a stand from before the app ended asks a question")
        }
    }

    @Test("without network the title starts from the device at once and waits with its own moment; with network it goes out", .needsAudio)
    func withoutNetwork() async throws {
        try await Self.with(position: 25, minutesAgo: 60, backup: 40) { server, model in
            server.offline = true
            await model.load(item: server.kept, isOfflineFallback: true)
            await model.playWithServerCheck(caller: "restore asks")
            #expect(model.isPlaying && model.currentTime >= 40, "without network it stands at \(model.currentTime)")
            model.pause()
            #expect(server.writes.isEmpty)
            server.offline = false
            await model.pauseRound?.value // may be nil: the pause above set it
            await model.reconcileWithServer()
            #expect(server.position >= 40, "what the device heard did not go out: \(server.position)")
        }
    }

    @Test("a restored stand waits in the queue at its own moment, and a newer one there stays", .needsAudio)
    func theQueueKeepsTheMoment() async throws {
        try await Self.with(position: 25, minutesAgo: 60, backup: 40, backupMinutesAgo: 10) { server, model in
            server.offline = true
            await model.load(item: server.kept, isOfflineFallback: true)
            let waiting = try #require(SyncQueue.shared.pendingUpdate(itemId: server.id), "nothing waits")
            #expect(waiting.currentTime == 40)
            #expect((waiting.queuedAt ?? .infinity) < Self.ago(9), "the restored stand was stamped anew")
        }
        try await Self.with(position: 25, minutesAgo: 60, backup: 40, backupMinutesAgo: 10) { server, model in
            await SyncQueue.shared.enqueue(itemId: server.id, currentTime: 44, duration: 60, isFinished: false)
            server.offline = true
            await model.load(item: server.kept, isOfflineFallback: true)
            #expect(SyncQueue.shared.pendingUpdate(itemId: server.id)?.currentTime == 44, "the older stand took the newer one's place")
        }
    }

    @Test("from the beginning writes at once, also over a kept detail and a backup", .needsAudio)
    func aRestartWritesAtOnce() async throws {
        try await Self.with(position: 45, minutesAgo: 1, backup: 25) { server, model in
            let kept = server.kept
            // An episode's detail carries no stand.
            await model.load(item: LibraryItemDetail(id: kept.id, media: kept.media, userMediaProgress: nil),
                             isOfflineFallback: true, restart: true)
            #expect(server.writes == [0], "the start over did not go out at once: \(server.writes)")
            await model.reconcileWithServer()
            #expect(model.currentTime == 0, "the answer took the start over back: \(model.currentTime)")
        }
    }

    /// What the server holds while a finished title plays again unanswered.
    nonisolated enum Held: CaseIterable, Sendable {
        /// Another device went on since, to 45.
        case anotherWentOn
        /// An entry from before this device heard the title to its end.
        case older
        /// This device's own end, dated by its arrival a moment later.
        case theEnd
        var position: Double { self == .theEnd ? 60 : 45 }
        var minutesAgo: Double {
            switch self {
            case .anotherWentOn: 1
            case .older: 60
            case .theEnd: 9.9
            }
        }
    }

    @Test("a finished title played again while its progress does not read writes nothing; the late answer decides whose place goes on",
          .needsAudio, arguments: Held.allCases)
    func aConcludedStartOverWaitsForTheAnswer(_ held: Held) async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "restore-concluded-\(UUID().uuidString)"
        let server = Server(file: file.path, id: id, position: held.position, minutesAgo: held.minutesAgo)
        server.finished = held == .theEnd
        server.progressIsUnread = true
        ListeningStore.record(id, position: 60, duration: 60, atMs: Self.ago(10))
        let coordinator = CoordinatorRig.make(provider: server)
        coordinator.route = { _ in server }
        let item = LibraryItem(id: id, media: LibraryItemMedia(metadata: nil, duration: 60, chapters: nil, tracks: nil), addedAt: nil)
        await Reachability.$assumed.withValue(true) { await coordinator.open(item: item, autoplay: true) }
        let model = try #require(coordinator.viewModel, "nothing opened")
        #expect(model.isPlaying && model.currentTime < 20, "the precondition: it starts over, it stands at \(model.currentTime)")
        #expect(model.eventSinceLoad, "the precondition: it plays before the answer")
        #expect(server.writes.isEmpty, "the beginning went over a stand nobody read: \(server.writes)")
        server.progressIsUnread = false
        await model.reconcileWithServer()
        if held == .anotherWentOn {
            #expect(model.currentTime >= 44, "the other device's place is not taken: \(model.currentTime)")
            #expect(server.writes.allSatisfy { $0 >= 44 }, "the start over went over it: \(server.writes)")
        } else {
            #expect(model.currentTime < 20, "the old place took the start over back: \(model.currentTime)")
            #expect(server.position < 20 && !server.finished, "the start over did not go out: \(server.position)")
        }
        model.stop()
        await model.stopRound?.value // may be nil: a stop of a silent player keeps its round, nothing is asked of it here
        await SyncQueue.shared.remove(itemId: id, ifStill: SyncQueue.shared.pendingUpdate(itemId: id))
        ListeningStore.clearBackup(id)
        ListeningStore.forgetUserDeleted(id)
    }

    @Test("a downloaded title the player starts over by itself asks the server before it writes", .needsAudio)
    func aConcludedStartOverOfADownload() async throws {
        try await Self.with(position: 45, minutesAgo: 1, backup: 60) { server, model in
            await model.load(item: server.kept, isOfflineFallback: true, restart: true, restartIsConcluded: true)
            #expect(model.currentTime == 0, "the precondition: it starts over, it stands at \(model.currentTime)")
            #expect(server.writes.isEmpty, "the beginning went out before the server was asked: \(server.writes)")
            #expect(SyncQueue.shared.pendingUpdate(itemId: server.id) == nil, "a beginning nobody asked for waits to go out")
            await model.reconcileWithServer()
            #expect(model.currentTime == 45, "the player stands at \(model.currentTime)")
            #expect(server.position == 45 && server.writes.isEmpty, "the other device's place was written over: \(server.writes)")
        }
    }

    @Test("a title the server calls finished now starts over at once", .needsAudio)
    func aConcludedStartOverTheServerAnswered() async throws {
        try await Self.with(position: 60, minutesAgo: 60, backup: nil) { server, model in
            server.finished = true
            await model.load(item: try await server.fetchItemDetail(itemId: server.id), restart: true, restartIsConcluded: true)
            #expect(server.writes == [0] && !server.finished, "\(server.writes)")
        }
    }

    @Test("a start over without network stands against the server's older answer", .needsAudio)
    func aRestartWithoutNetwork() async throws {
        try await Self.with(position: 45, minutesAgo: 30, backup: 25) { server, model in
            server.offline = true
            await model.load(item: server.kept, isOfflineFallback: true, restart: true)
            await model.playWithServerCheck(caller: "restore asks")
            model.pause()
            await model.pauseRound?.value // may be nil: the pause above set it
            server.offline = false
            await model.reconcileWithServer()
            #expect(model.currentTime < 20, "the answer took the start over back: \(model.currentTime)")
            #expect(server.position < 20, "the start over did not go out: \(server.position)")
        }
    }

    @Test("a title finished on the server meanwhile stays finished, though its place is the device's", .needsAudio)
    func finishedElsewhereStays() async throws {
        try await Self.with(position: 25, minutesAgo: 1, backup: 25) { server, model in
            server.finished = true
            // The device's kept answer is from before the mark.
            await model.load(item: server.kept, isOfflineFallback: true)
            await model.askAboutHeldStart()
            #expect(server.finished && server.writes.isEmpty, "the finished title was made unheard: \(server.writes)")
            #expect(model.isFinished, "the player does not know the mark")
        }
    }

    @Test("the queue does not send a stand queued before the server's finished mark")
    func theQueueKeepsTheMark() {
        let server = BookProgress(fraction: 0.5, isFinished: true, lastUpdate: 2_000, currentTime: 25)
        func fate(_ queuedAt: Double?, _ server: BookProgress) -> SyncRules.QueuedFate {
            SyncRules.queuedFate(queuedTime: 25, queuedIsFinished: false, duration: 60, server: server, queuedAtMs: queuedAt)
        }
        #expect(fate(1_000, server) == .drop)
        #expect(fate(3_000, server) == .send, "heard again after the mark: it goes out")
        #expect(fate(nil, server) == .send, "an entry without its moment goes as before")
        #expect(fate(1_000, BookProgress(fraction: 0.4, isFinished: false, lastUpdate: 2_000, currentTime: 25)) == .send)
    }

    @Test("a jump of the person while the start waits for its answer stays, and goes out with it", .needsAudio)
    func aJumpWhileItWaits() async throws {
        try await Self.with(position: 45, minutesAgo: 1, backup: 25) { server, model in
            server.offline = true
            await model.load(item: server.kept, isOfflineFallback: true)
            await model.seek(to: 15)
            #expect(SyncQueue.shared.pendingUpdate(itemId: server.id)?.currentTime == 15, "the jump would be lost with the app")
            #expect(ListeningStore.backup(server.id)?.first == 15)
            server.offline = false
            await model.reconcileWithServer()
            #expect(model.currentTime == 15 && server.position == 15, "player \(model.currentTime), server \(server.position)")
        }
    }

    @Test("a fresh detail is the server's answer: the younger backup goes out in the load", .needsAudio)
    func aFreshDetailAnswers() async throws {
        try await Self.with(position: 25, minutesAgo: 60, backup: 40) { server, model in
            await model.load(item: try await server.fetchItemDetail(itemId: server.id))
            #expect(server.writes == [40], "\(server.writes)")
        }
    }

    @Test("a start at the server's younger stand is not moved back by the older one in the store", .needsAudio)
    func theOldBackupDoesNotMoveThePlayer() async throws {
        try await Self.with(position: 45, minutesAgo: 1, backup: 25) { server, model in
            await model.load(item: try await server.fetchItemDetail(itemId: server.id))
            #expect(model.currentTime == 45, "the precondition: the start took the server's stand")
            #expect(model.storedStandTarget() == nil, "the older stand of the device moves the player back")
        }
    }

    @Test("the rule: who answers a start, and whose stand it takes")
    func theRules() {
        func answered(_ progressSync: Bool, restart: Bool = false, detail: Bool, kept: Bool = false,
                      backup: Bool = false, flushed: Bool = false) -> Bool {
            SyncRules.startAnswered(progressSync: progressSync, restart: restart, detailHasProgress: detail, detailIsKept: kept,
                                    fromBackup: backup, fromFlushed: flushed)
        }
        #expect(!answered(true, detail: false, backup: true), "an episode without the server's stand")
        #expect(!answered(true, detail: true, kept: true, backup: true), "a kept detail")
        #expect(answered(true, detail: true, backup: true), "the server gave the detail now")
        #expect(answered(true, restart: true, detail: false, backup: true))
        #expect(!answered(true, detail: false) && !answered(true, detail: true, kept: true) && !answered(true, detail: false, flushed: true),
                "a start answered itself")
        #expect(answered(true, detail: true) && answered(true, detail: true, flushed: true))
        for detail in [true, false] { for backup in [true, false] { for flushed in [true, false] { for restart in [true, false] {
            #expect(answered(false, restart: restart, detail: detail, kept: true, backup: backup, flushed: flushed)
                    == (detail || backup || flushed), "a source without a progress server changed")
        } } } }
        #expect(SyncRules.openStart(standMs: nil, serverUpdateMs: 5, playedOn: false) == .usual)
        #expect(SyncRules.openStart(standMs: 9, serverUpdateMs: 0, playedOn: false) == .usual, "an answer without a moment")
        #expect(SyncRules.openStart(standMs: 9, serverUpdateMs: 5, playedOn: true) == .own)
        #expect(SyncRules.openStart(standMs: 5, serverUpdateMs: 9, playedOn: false) == .server)
        #expect(SyncRules.openStart(standMs: 5, serverUpdateMs: 9, playedOn: true) == .usual)
        for playedOn in [true, false] {
            for moment in [0.0, 9] {
                #expect(SyncRules.openStart(standMs: 5, serverUpdateMs: moment, playedOn: playedOn, kind: .concluded, serverAtItsEnd: true) == .own,
                        "an end is a place to go on to")
            }
            #expect(SyncRules.openStart(standMs: 5, serverUpdateMs: 9, playedOn: playedOn, kind: .concluded) != .own, "another device is in the middle")
            #expect(SyncRules.openStart(standMs: 5, serverUpdateMs: 9, playedOn: playedOn, serverAtItsEnd: true) != .own, "a kept stand meets a later end")
        }
    }

    @Test("whether an opened title is finished is asked of the younger stand")
    func finishedAtOpenAsksTheYounger() {
        let server = MediaProgress(currentTime: 10, duration: 60, progress: nil, isFinished: false, lastUpdate: 1_000)
        #expect(PlayerCoordinator.serverWord(server, backup: [60, 2_000, 60], progressSync: true) == nil)
        #expect(PlayerCoordinator.serverWord(server, backup: [60, 500, 60], progressSync: true) == false)
        #expect(PlayerCoordinator.serverWord(server, backup: nil, progressSync: true) == false)
        #expect(PlayerCoordinator.serverWord(server, backup: [60, 2_000, 60], progressSync: false) == false, "other sources as before")
        #expect(PlayerCoordinator.serverWord(nil, backup: nil, progressSync: true) == nil)
    }

    @Test("a title opened silently asks the server about the stand it holds back", .needsAudio)
    func theSilentOpenAsks() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "restore-silent-\(UUID().uuidString)"
        let server = Server(file: file.path, id: id, position: 25, minutesAgo: 60)
        ListeningStore.record(id, position: 40, duration: 60, atMs: Self.ago(10))
        // Its first answer names no stand, as an episode's detail did.
        let source = FirstWithoutStand(server)
        let coordinator = CoordinatorRig.make(provider: source)
        coordinator.route = { _ in source }
        let item = LibraryItem(id: id, media: LibraryItemMedia(metadata: nil, duration: 60, chapters: nil, tracks: nil), addedAt: nil)
        await Reachability.$assumed.withValue(true) {
            await coordinator.open(item: item, autoplay: false, origin: .restore)
        }
        await GateHeader.until({ server.position == 40 }, seconds: 5)
        #expect(server.position == 40, "nobody asked the server: \(server.position)")
        #expect(source.writesBeforeAsked == 0, "the backup went out before the server was asked")
        coordinator.viewModel?.stop()
        ListeningStore.clearBackup(id)
    }

    /// The server behind a detail whose first answer names no stand.
    final class FirstWithoutStand: AudioProvider {
        let server: Server
        private var reads = 0
        private(set) var writesBeforeAsked = 0
        init(_ server: Server) { self.server = server }
        var providerId: String { server.providerId }
        var keepsMarksOnDevice: Bool { false }
        var capabilities: ProviderCapabilities { [.progressSync] }
        var streamAuthHeaders: [String: String] { [:] }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
            reads += 1
            let detail = try await server.fetchItemDetail(itemId: itemId)
            return reads == 1 ? LibraryItemDetail(id: detail.id, media: detail.media, userMediaProgress: nil) : detail
        }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? { server.streamURL(forContentPath: contentPath) }
        func fetchAllProgress() async throws -> [String: BookProgress] { try await server.fetchAllProgress() }
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {
            if reads < 2 { writesBeforeAsked += 1 }
            try await server.updateProgress(itemId: itemId, currentTime: currentTime, duration: duration, isFinished: isFinished)
        }
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    // MARK: An episode of Audiobookshelf

    /// Answers the two reads of an episode's detail; `progress` nil answers
    /// the user's progress 500. Unchecked because the port is set once, before
    /// a request goes out, and everything else is constant.
    nonisolated final class ShowHost: @unchecked Sendable {
        private let listener: NWListener
        private let taken = OpenConnections()
        private let progress: String?
        private(set) var port: UInt16 = 0
        init(progress: String?) throws {
            self.progress = progress
            listener = try LoopbackListener.make()
        }
        func stop() {
            listener.cancel()
            taken.end()
        }
        func start() async throws {
            listener.newConnectionHandler = { [self] connection in
                taken.hold(connection)
                connection.start(queue: .global())
                connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [self] data, _, _, _ in
                    let path = String(decoding: data ?? Data(), as: UTF8.self).split(separator: " ").dropFirst().first.map(String.init) ?? ""
                    let show = #"{"id":"show","media":{"metadata":{"title":"Show"},"episodes":[{"id":"ep","title":"One","audioTrack":{"index":1,"duration":60,"contentUrl":"/e.mp3"}}]}}"#
                    let body: String? = path.hasPrefix("/api/items/show") ? show : progress
                    let status = body == nil ? "500 Internal Server Error" : "200 OK"
                    let text = body ?? "{}"
                    let answer = "HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nContent-Length: \(text.utf8.count)\r\nConnection: close\r\n\r\n\(text)"
                    connection.send(content: Data(answer.utf8), completion: .contentProcessed { _ in connection.cancel() })
                }
            }
            port = try await withCheckedThrowingContinuation { continuation in
                let once = OSAllocatedUnfairLock(initialState: false)
                listener.stateUpdateHandler = { [listener] state in
                    let first = once.withLock { done in
                        let was = done
                        if case .ready = state { done = true } else if case .failed = state { done = true }
                        return !was && done
                    }
                    if first, case .ready = state { continuation.resume(returning: listener.port?.rawValue ?? 0) }
                    if first, case .failed(let error) = state { continuation.resume(throwing: error) }
                }
                listener.start(queue: .global())
            }
        }
    }

    private static func episode(_ progress: String?) async throws -> LibraryItemDetail {
        let host = try ShowHost(progress: progress)
        try await host.start()
        defer { host.stop() }
        let client = APIClient(baseURL: try #require(URL(string: "http://127.0.0.1:\(host.port)")), token: "t")
        return try await ABSPodcastProvider.fetchEpisodeDetail(itemId: "abspod:show:ep", showId: "show", episodeId: "ep", client: client)
    }

    @Test("an episode's detail carries the stand its server holds; without one it says none")
    func anEpisodeCarriesItsStand() async throws {
        let held = try await Self.episode(#"{"mediaProgress":[{"libraryItemId":"show","episodeId":"other","currentTime":9,"lastUpdate":1},{"libraryItemId":"show","episodeId":"ep","currentTime":45,"duration":60,"progress":0.75,"isFinished":true,"lastUpdate":7000}]}"#)
        #expect(held.userMediaProgress?.currentTime == 45)
        #expect(held.userMediaProgress?.lastUpdate == 7_000)
        #expect(held.userMediaProgress?.isFinished == true)
        let none = try await Self.episode(#"{"mediaProgress":[]}"#)
        #expect(none.userMediaProgress == nil && none.media.tracks?.count == 1)
    }

    @Test("an episode whose progress did not read still comes with its sound, and says that its stand is not known")
    func anUnreadProgressIsNoAnswer() async throws {
        let unread = try await Self.episode(nil)
        #expect(unread.media.tracks?.count == 1, "the episode cannot start")
        #expect(unread.userMediaProgress == nil && unread.progressIsUnread, "it says the server holds none")
        #expect(try await Self.episode(#"{"mediaProgress":[]}"#).progressIsUnread == false, "an answer without the episode is one")
        let kept = try JSONDecoder().decode(LibraryItemDetail.self, from: JSONEncoder().encode(unread))
        #expect(!kept.progressIsUnread, "what one answer did not say is kept with a download")
    }

    @Test("a title whose progress did not read starts from the device, writes nothing over the server and takes its stand once it reads",
          .needsAudio, arguments: [25.0, nil] as [Double?])
    func anUnknownStandIsNotWrittenOver(backup: Double?) async throws {
        try await Self.with(position: 45, minutesAgo: 1, backup: backup) { server, model in
            server.progressIsUnread = true
            await model.load(item: try await server.fetchItemDetail(itemId: server.id))
            #expect(model.currentTime == backup ?? 0, "the player stands at \(model.currentTime)")
            await model.reconcileWithServer()
            model.isPlaying = true
            model.currentTime = 35
            await model.syncProgress(.tick)
            #expect(server.writes.isEmpty, "a stand went over one nobody knows: \(server.writes)")
            model.isPlaying = false
            server.progressIsUnread = false
            await model.reconcileWithServer()
            #expect(model.currentTime == 45, "the player stands at \(model.currentTime)")
            #expect(server.position == 45 && server.writes.isEmpty, "the server's further stand was written over: \(server.writes)")
        }
    }

    @Test("for a downloaded title an answer without its progress is none: the kept detail stands", arguments: [true, false])
    func anUnreadAnswerDoesNotReplaceTheKeptOne(unread: Bool) async {
        let server = Server(file: "/none.m4a", id: "restore-unread", position: 45, minutesAgo: 1)
        server.progressIsUnread = unread
        let answer = await PlayerCoordinator.boundedDetail(provider: server, itemId: server.id, limit: 60)
        #expect((answer == nil) == unread)
    }

    @Test("after a write the player asks for the moment alone, not for the whole detail", .needsAudio)
    func aWriteAsksForTheMoment() async throws {
        try await Self.with(position: 25, minutesAgo: 60, backup: nil) { server, model in
            await model.load(item: try await server.fetchItemDetail(itemId: server.id))
            let reads = server.detailReads
            model.isPlaying = true
            model.currentTime = 40
            await model.syncProgress(.pause)
            model.isPlaying = false
            #expect(server.writes == [40], "the precondition: a stand went out: \(server.writes)")
            #expect(server.detailReads == reads, "the detail was read again")
            #expect(server.momentReads > 0)
        }
    }

    @Test("the moment of an episode is one question about this episode; without progress there it is none", .ownStores)
    func theMomentOfOneEpisode() async throws {
        let server = try await LoopbackServer.start { request in
            switch request.path {
            case "/api/me/progress/show/ep":
                return .answer(.json(#"{"id":"x","libraryItemId":"show","episodeId":"ep","currentTime":45,"isFinished":false,"lastUpdate":7000}"#))
            case "/api/me/progress/show/broken": return .answer(.status(500))
            default: return .answer(.status(404))
            }
        }
        defer { server.stop() }
        let provider = ABSPodcastProvider(upNext: nil, known: ABSKnownEpisodes(database: nil),
                                          heldUnfinished: HeldUnfinished(database: nil, kind: .absEpisodes),
                                          server: APIClient(baseURL: server.url(), token: "token-1"))
        #expect(try await provider.serverMoment(itemId: "abspod:show:ep") == 7_000)
        #expect(server.requests.map(\.path) == ["/api/me/progress/show/ep"], "more than the one episode was asked: \(server.requests.map(\.path))")
        #expect(try await provider.serverMoment(itemId: "abspod:show:new") == nil)
        await #expect(throws: (any Error).self, "an answer that failed says there is none") {
            _ = try await provider.serverMoment(itemId: "abspod:show:broken")
        }
    }
}
#endif
