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
        /// The detail is answered only once a witness opens this.
        var gate: BulkImportTests.Gate?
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
        var capabilities: ProviderCapabilities = [.progressSync]
        /// What it says of places; nil follows the capability.
        var place: ServerPlace?
        func serverPlace(itemId: String) -> ServerPlace { place ?? (capabilities.contains(.progressSync) ? .kept : .notKept) }
        /// A source without the reconcile of Audiobookshelf.
        func isMusic(_ place: ServerPlace) {
            capabilities = [.downloadable]
            self.place = place
        }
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
            await gate?.pass() // may be nil: most cases answer at once
            let known = detail(position: position, lastUpdate: lastUpdate, finished: finished)
            guard progressIsUnread else { return known }
            return LibraryItemDetail(id: id, media: known.media, userMediaProgress: nil, progressIsUnread: true)
        }
        func serverProgress(itemId: String) async throws -> MediaProgress? {
            try reach()
            momentReads += 1
            return detail(position: position, lastUpdate: lastUpdate, finished: finished).userMediaProgress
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
                             episode: Bool = false,
                             _ body: (Server, PlayerViewModel) async throws -> Void) async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = (episode ? "abspod:restore-asks:" : "restore-asks-") + UUID().uuidString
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

    // MARK: A music server

    @Test("a music server that keeps a stand is asked first too: a downloaded title does not write its old place over a younger one",
          .needsAudio, arguments: [ServerPlace.kept, .unknown])
    func aMusicServerIsAskedFirst(_ place: ServerPlace) async throws {
        try await Self.with(position: 45, minutesAgo: 1, backup: 25) { server, model in
            server.isMusic(place)
            await model.load(item: server.kept, isOfflineFallback: true)
            #expect(model.currentTime == 25, "the precondition: the start stands on the backup")
            #expect(server.writes.isEmpty, "the backup went out before the server was asked: \(server.writes)")
            await model.reconcileWithServer()
            #expect(model.currentTime == 45, "the player stands at \(model.currentTime)")
            #expect(server.position == 45 && server.writes.isEmpty, "the server's younger stand was written over: \(server.writes)")
            #expect(SyncQueue.shared.pendingUpdate(itemId: server.id) == nil, "the older stand still waits to go out")
        }
    }

    @Test("a music server out of reach, or one whose place does not read: the stand waits with its own moment and goes out with the answer",
          .needsAudio, arguments: [true, false])
    func aMusicServerOutOfReach(offline: Bool) async throws {
        try await Self.with(position: 25, minutesAgo: 60, backup: 40) { server, model in
            server.isMusic(.kept)
            server.offline = offline
            server.progressIsUnread = !offline
            await model.load(item: server.kept, isOfflineFallback: true)
            await model.reconcileWithServer()
            #expect(model.currentTime == 40 && server.writes.isEmpty, "\(model.currentTime) \(server.writes)")
            let waiting = try #require(SyncQueue.shared.pendingUpdate(itemId: server.id), "nothing waits")
            #expect(waiting.currentTime == 40 && (waiting.queuedAt ?? .infinity) < Self.ago(9), "the stand was stamped anew")
            server.offline = false
            server.progressIsUnread = false
            await model.reconcileWithServer()
            #expect(server.position == 40, "what the device heard did not go out: \(server.position)")
            #expect(SyncQueue.shared.pendingUpdate(itemId: server.id) == nil)
        }
    }

    @Test("a source whose server keeps no places writes the stand of the device in the load, and nothing waits", .needsAudio)
    func aSourceWithoutPlacesWritesAtOnce() async throws {
        try await Self.with(position: 45, minutesAgo: 1, backup: 25) { server, model in
            server.isMusic(.notKept)
            await model.load(item: server.kept, isOfflineFallback: true)
            #expect(server.writes == [25], "what was heard waits for an answer nobody gives: \(server.writes)")
            #expect(model.startSourceResolved)
            #expect(SyncQueue.shared.pendingUpdate(itemId: server.id) == nil)
        }
    }

    @Test("a title of a music server that is not downloaded: its detail is the answer, the younger stand goes out in the load", .needsAudio)
    func aFreshMusicDetailAnswers() async throws {
        try await Self.with(position: 25, minutesAgo: 60, backup: 40) { server, model in
            server.isMusic(.kept)
            await model.load(item: try await server.fetchItemDetail(itemId: server.id))
            #expect(server.writes == [40], "\(server.writes)")
        }
    }

    @Test("a stand the music server took is noted as sent and stays on the device, for its rows and for a server clock that runs ahead", .needsAudio)
    func aStandTheMusicServerTookIsNoted() async throws {
        try await Self.with(position: 25, minutesAgo: 60, backup: 25) { server, model in
            server.isMusic(.kept)
            await model.load(item: try await server.fetchItemDetail(itemId: server.id))
            model.player = nil
            model.isPlaying = true
            model.eventSinceLoad = true
            model.currentTime = 40
            await model.syncProgress(.pause)
            #expect(server.writes == [40], "the precondition: the stand landed")
            #expect(ListeningStore.flushed(server.id)?.first == 40, "nobody knows that the server's entry is this device's own")
            #expect(ListeningStore.backup(server.id)?.first == 40, "the rows of what was heard lost it")
            #expect(server.momentReads == 0, "every write costs a whole detail")
        }
    }

    @Test("the queue dropped a place behind another device's at a music server: the player asks and goes there, and does not note that entry as known",
          .needsAudio)
    func theStatusLineAsksAMusicServer() async throws {
        try await Self.with(position: 25, minutesAgo: 60, backup: nil) { server, model in
            server.isMusic(.kept)
            await model.load(item: try await server.fetchItemDetail(itemId: server.id))
            server.offline = true
            await model.seek(to: 40)
            try #require(await eventually("the place waits") { Self.waiting(server)?.currentTime == 40 })
            server.position = 55
            server.lastUpdate = Self.ago(-1)
            await Self.sendsTheQueue(server)
            try #require(Self.waiting(server) == nil && server.writes.isEmpty, "the precondition: the queue dropped the place: \(server.writes)")
            await model.updateSyncStatusFromQueue()
            #expect(model.currentTime == 55, "the player stands at \(model.currentTime), and its next write goes over the other device's place")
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

    @Test("from the beginning writes with the first heard second, also over a kept detail and a backup", .needsAudio)
    func aRestartWritesOnceItIsHeard() async throws {
        try await Self.with(position: 45, minutesAgo: 1, backup: 25) { server, model in
            let kept = server.kept
            // An episode's detail carries no stand.
            await model.load(item: LibraryItemDetail(id: kept.id, media: kept.media, userMediaProgress: nil),
                             isOfflineFallback: true, restart: true)
            #expect(server.writes.isEmpty, "the start over went out before anything was heard: \(server.writes)")
            await model.reconcileWithServer()
            #expect(model.currentTime == 0, "the answer took the start over back: \(model.currentTime)")
            #expect(server.writes.isEmpty && server.position == 45, "the answer sent it: \(server.writes)")
            StartOverUnheardTests.hears(1, model)
            await eventually("the start over goes out") { server.position == 1 }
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
            // It goes out with its first heard second, whatever the clock counted by now.
            StartOverUnheardTests.hears(1, model)
            await eventually("the start over goes out") { server.position < 20 && !server.finished }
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
            #expect(model.startSourceResolved, "the server answered, and it would be asked again before the start over goes out")
            #expect(server.writes.isEmpty && server.finished, "the start over went out before anything was heard: \(server.writes)")
            StartOverUnheardTests.hears(1, model)
            await eventually("the start over goes out") { server.writes == [1] && !server.finished }
        }
    }

    @Test("a start over without network stands against the server's older answer", .needsAudio)
    func aRestartWithoutNetwork() async throws {
        try await Self.with(position: 45, minutesAgo: 30, backup: 25) { server, model in
            server.offline = true
            await model.load(item: server.kept, isOfflineFallback: true, restart: true)
            await model.playWithServerCheck(caller: "restore asks")
            await eventually("a second of it was heard") { !model.startsOverUnheard && model.currentTime > 0.9 }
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

    // MARK: A finished title at the server, and a later word of this device

    private static func waiting(_ server: Server) -> SyncQueue.PendingUpdate? { SyncQueue.shared.pendingUpdate(itemId: server.id) }

    /// The network is back, and the queue goes out.
    private static func sendsTheQueue(_ server: Server) async {
        server.offline = false
        await SyncQueue.shared.flush(targetFor: { $0 == server.id ? ProgressTarget(key: server.providerId, client: server) : nil })
    }

    @Test("a title this device knew as finished and that is heard anew without a network goes out", .needsAudio, arguments: [true, false])
    func heardAnewOverAKnownFinish(episode: Bool) async throws {
        try await Self.with(position: 60, minutesAgo: 30, backup: nil, episode: episode) { server, model in
            server.finished = true
            server.offline = true
            await model.load(item: server.detail(position: 60, lastUpdate: server.lastUpdate, finished: true),
                             isOfflineFallback: true, restart: true, restartIsConcluded: true)
            model.isPlaying = true
            model.currentTime = 25
            model.startOverSounds(to: 25)
            await eventually("the place waits") { Self.waiting(server)?.currentTime == 25 }
            model.isPlaying = false
            await Self.sendsTheQueue(server)
            #expect(server.writes == [25] && !server.finished, "what was heard anew is lost: \(server.writes)")
            #expect(Self.waiting(server) == nil)
        }
    }

    @Test("a title another device finished stays finished when this one did not know, and when it was finished after it was heard here",
          .needsAudio, arguments: [5.0, -1], [true, false])
    func finishedElsewhereIsNotTakenBack(minutesAgo: Double, episode: Bool) async throws {
        try await Self.with(position: 60, minutesAgo: minutesAgo, backup: nil, episode: episode) { server, model in
            server.finished = true
            server.offline = true
            await model.load(item: server.kept, isOfflineFallback: true)
            model.eventSinceLoad = true
            model.isPlaying = true
            model.currentTime = 25
            await model.syncProgress(.tick)
            model.isPlaying = false
            try #require(Self.waiting(server) != nil, "the precondition: the place waits")
            await Self.sendsTheQueue(server)
            #expect(server.finished && server.writes.isEmpty, "the finished title was made unheard: \(server.writes)")
        }
    }

    @Test("a title heard to the end without a network and begun anew on another device after that keeps the place of that one", .needsAudio,
          arguments: [true, false], [true, false])
    func aFinishGivesWayToALaterPlace(episode: Bool, isLater: Bool) async throws {
        try await Self.with(position: 30, minutesAgo: 30, backup: nil, episode: episode) { server, model in
            server.offline = true
            await model.load(item: server.kept, isOfflineFallback: true)
            await model.finishBook()
            try #require(Self.waiting(server)?.isFinished == true, "the precondition: the end waits")
            if isLater {
                server.position = 20
                server.lastUpdate = Self.ago(-2)
            }
            await Self.sendsTheQueue(server)
            #expect(server.finished == !isLater, "the later of the two did not win: \(server.writes)")
            #expect(!isLater || server.position == 20)
            #expect(Self.waiting(server) == nil)
        }
    }

    /// Who meets the server first once the network is back.
    nonisolated enum Back: CaseIterable, Sendable { case theQueue, theOpenPlayer }

    @Test("the player left open at the end goes to the place another device began anew at, whoever meets the server first", .needsAudio,
          arguments: Back.allCases, [true, false])
    func theOpenPlayerGoesToTheLaterPlace(first: Back, episode: Bool) async throws {
        try await Self.with(position: 30, minutesAgo: 30, backup: nil, episode: episode) { server, model in
            await model.load(item: server.detail(position: 30, lastUpdate: server.lastUpdate))
            try #require(model.startSourceResolved, "the precondition: the start is answered")
            server.offline = true
            await model.finishBook()
            try #require(Self.waiting(server)?.isFinished == true, "the precondition: the end waits")
            server.position = 20
            server.lastUpdate = Self.ago(-2)
            server.offline = false
            if first == .theOpenPlayer { await model.reconcileWithServer() }
            await Self.sendsTheQueue(server)
            await model.reconcileWithServer()
            #expect(model.currentTime == 20 && !model.isFinished, "the title stands at \(model.currentTime)")
            #expect(server.position == 20 && !server.finished && server.writes.isEmpty, "written over the later place: \(server.writes)")
            #expect(Self.waiting(server) == nil)
        }
    }

    @Test("a finish from another device takes the open player to no earlier place: it stays where it is and shows finished", .needsAudio,
          arguments: [true, false])
    func aFinishMovesNobodyBack(episode: Bool) async throws {
        try await Self.with(position: 20, minutesAgo: 30, backup: nil, episode: episode) { server, model in
            await model.load(item: server.detail(position: 20, lastUpdate: server.lastUpdate))
            try #require(model.startSourceResolved, "the precondition: the start is answered")
            server.offline = true
            await model.seek(to: 25)
            try #require(Self.waiting(server)?.isFinished == false, "the precondition: the place waits")
            server.position = 10
            server.finished = true
            server.lastUpdate = Self.ago(-2)
            server.offline = false
            await model.reconcileWithServer()
            #expect(model.currentTime == 25 && model.isFinished, "the title stands at \(model.currentTime)")
            await Self.sendsTheQueue(server)
            #expect(server.finished && server.writes.isEmpty, "written over the finish: \(server.writes)")
            #expect(Self.waiting(server) == nil)
        }
    }

    @Test("a finished mark taken back without a network goes out, though the end lies ahead", .needsAudio, arguments: Back.allCases, [true, false])
    func aMarkTakenBackGoesOut(first: Back, episode: Bool) async throws {
        try await Self.with(position: 60, minutesAgo: 30, backup: nil, episode: episode) { server, model in
            server.finished = true
            server.offline = true
            // The kept answer is older than the server's: the mark landed since.
            await model.load(item: server.detail(position: 60, lastUpdate: Self.ago(60), finished: true), isOfflineFallback: true)
            await model.seek(to: 10)
            try #require(model.isFinished, "the precondition: the title shows as finished")
            await model.toggleFinished()
            try #require(Self.waiting(server)?.isFinished == false, "the precondition: the wish waits")
            server.offline = false
            if first == .theOpenPlayer { await model.reconcileWithServer() }
            await Self.sendsTheQueue(server)
            #expect(!server.finished && server.position < 20, "the wish is lost behind the mark: \(server.writes)")
            #expect(!model.isFinished && model.currentTime < 20, "the player went back to the end: \(model.currentTime)")
            #expect(Self.waiting(server) == nil)
        }
    }

    @Test("a place sent over a known finish is this device's own: the next answer does not take the title back to it", .needsAudio,
          arguments: [true, false])
    func thePlaceSentOverAFinishIsOurs(episode: Bool) async throws {
        try await Self.with(position: 60, minutesAgo: 30, backup: nil, episode: episode) { server, model in
            server.finished = true
            server.offline = true
            // The kept answer is older than the server's: the mark landed since.
            await model.load(item: server.detail(position: 60, lastUpdate: Self.ago(60), finished: true), isOfflineFallback: true)
            await model.seek(to: 10)
            server.offline = false
            await model.reconcileWithServer()
            try #require(server.position == 10 && !server.finished, "the precondition: the place went over the finish: \(server.writes)")
            // It plays on, and the next answer comes before a tick writes.
            await model.seek(to: 40, userInitiated: false)
            await model.reconcileWithServer()
            #expect(model.currentTime == 40, "the title went back to its own sent place: \(model.currentTime)")
        }
    }

    @Test("a finish another device set after our place was sent is not known here, whoever sent that place", .needsAudio,
          arguments: Back.allCases, [true, false])
    func aFinishAfterOurSentPlaceIsNotKnown(first: Back, episode: Bool) async throws {
        try await Self.with(position: 60, minutesAgo: 30, backup: nil, episode: episode) { server, model in
            server.finished = true
            server.offline = true
            await model.load(item: server.detail(position: 60, lastUpdate: Self.ago(60), finished: true), isOfflineFallback: true)
            await model.seek(to: 10)
            if first == .theOpenPlayer {
                server.offline = false
                await model.reconcileWithServer()
            } else {
                await Self.sendsTheQueue(server)
                await model.updateSyncStatusFromQueue()
            }
            try #require(server.position == 10 && !server.finished, "the precondition: the place went over the finish: \(server.writes)")
            let before = server.writes
            // Another device finishes the title, and the network goes before
            // this one asks again.
            server.finished = true
            server.position = 60
            server.offline = true
            model.eventSinceLoad = true
            model.isPlaying = true
            model.currentTime = 25
            await model.syncProgress(.tick)
            model.isPlaying = false
            let waits = try #require(Self.waiting(server), "the precondition: the place waits")
            try #require(waits.currentTime == 25 && (waits.queuedAt ?? 0) > server.lastUpdate, "the precondition: it is the later one")
            await Self.sendsTheQueue(server)
            #expect(server.finished && server.writes == before, "the finished title was made unheard: \(server.writes)")
        }
    }

    @Test("a finished mark that landed after the queue sent a place stays known, and a place heard over it without a network goes out",
          .needsAudio, arguments: [true, false])
    func aMarkIsLaterThanTheWordOfTheQueue(episode: Bool) async throws {
        try await Self.with(position: 30, minutesAgo: 30, backup: nil, episode: episode) { server, model in
            server.offline = true
            let detail = server.detail(position: 30, lastUpdate: server.lastUpdate)
            await model.load(item: detail, isOfflineFallback: true)
            await model.seek(to: 40)
            await Self.sendsTheQueue(server)
            try #require(server.writes == [40] && Self.waiting(server) == nil, "the precondition: the queue alone sent the place: \(server.writes)")
            // The player has not heard of it when the mark lands.
            if episode {
                await model.toggleFinished()
            } else {
                _ = await model.markWithTheBookDoor(LibraryItem(id: server.id, media: detail.media, addedAt: nil),
                                                    coordinator: CoordinatorRig.make(provider: server), libraryViewModel: nil)
            }
            try #require(server.finished && model.isFinished, "the precondition: the mark landed")
            await model.updateSyncStatusFromQueue()
            #expect(model.knewFinished, "a word from before the mark undid it")
            server.offline = true
            await model.seek(to: 10)
            try #require(await eventually("the place waits") { Self.waiting(server)?.currentTime == 10 })
            await Self.sendsTheQueue(server)
            #expect(server.position == 10 && !server.finished, "the place was dropped behind the known mark: \(server.writes)")
        }
    }

    @Test("a title marked finished without a network over a place seen here stays finished, also where the device's clock is behind the server's",
          .needsAudio, arguments: TakesBack.allCases)
    func aMarkOverASeenPlace(by way: TakesBack) async throws {
        try await Self.with(position: 30, minutesAgo: -2, backup: nil, episode: way == .episode) { server, model in
            let detail = server.detail(position: 30, lastUpdate: server.lastUpdate)
            await model.load(item: detail)
            server.offline = true
            if way == .bookDoor {
                _ = await model.markWithTheBookDoor(LibraryItem(id: server.id, media: detail.media, addedAt: nil),
                                                    coordinator: CoordinatorRig.make(provider: server), libraryViewModel: nil)
            } else {
                await model.toggleFinished()
            }
            try #require(Self.waiting(server)?.isFinished == true, "the precondition: the mark waits")
            await Self.sendsTheQueue(server)
            #expect(server.finished, "the mark is lost behind the place it was set over: \(server.writes)")
            #expect(Self.waiting(server) == nil)
        }
    }

    /// The way a finished mark is set or taken back.
    nonisolated enum TakesBack: CaseIterable, Sendable { case book, episode, bookDoor }

    @Test("a finished mark taken back at a kept place goes out by itself, also where the device's clock is behind the server's",
          .needsAudio, arguments: TakesBack.allCases, [30.0, -5])
    func aMarkTakenBackAtAKeptPlace(by way: TakesBack, minutesAgo: Double) async throws {
        try await Self.with(position: 60, minutesAgo: minutesAgo, backup: 10, backupMinutesAgo: minutesAgo - 1,
                            episode: way == .episode) { server, model in
            server.finished = true
            server.offline = true
            let detail = server.detail(position: 60, lastUpdate: server.lastUpdate, finished: true)
            await model.load(item: detail, isOfflineFallback: true)
            try #require(model.isFinished && model.currentTime == 10, "the precondition: it shows as finished at \(model.currentTime)")
            // What waits says nothing of the mark, so the wish has to.
            let before = String(decoding: try JSONEncoder().encode(try #require(Self.waiting(server))), as: UTF8.self)
            try #require(!before.contains("overFinished"), "the precondition: \(before)")
            if way == .bookDoor {
                _ = await model.markWithTheBookDoor(LibraryItem(id: server.id, media: detail.media, addedAt: nil),
                                                    coordinator: CoordinatorRig.make(provider: server), libraryViewModel: nil)
            } else {
                await model.toggleFinished()
            }
            try #require(!model.isFinished, "the precondition: the mark is taken back")
            await Self.sendsTheQueue(server)
            #expect(!server.finished && server.position < 20, "the wish is lost behind the mark: \(server.writes)")
            #expect(Self.waiting(server) == nil)
        }
    }

    /// A word of this device or its server that a later one is past.
    nonisolated enum Outdated: CaseIterable, Sendable { case keptDetail, ownEnd }

    @Test("an outdated finished counts as known no more: heard on without a network, the title another device finished stays finished",
          .needsAudio, arguments: Outdated.allCases)
    func anOutdatedFinishIsNotKnown(_ outdated: Outdated) async throws {
        try await Self.with(position: 60, minutesAgo: 5, backup: outdated == .ownEnd ? 60 : nil, backupMinutesAgo: 60) { server, model in
            server.finished = true
            server.offline = true
            let detail: LibraryItemDetail
            switch outdated {
            case .keptDetail:
                // Begun anew since, and the server took the place.
                ListeningStore.noteFlushed(server.id, position: 25, atMs: Self.ago(30), epoch: nil)
                detail = server.detail(position: 60, lastUpdate: Self.ago(60), finished: true)
            case .ownEnd:
                // Another device began it anew since.
                detail = server.detail(position: 25, lastUpdate: Self.ago(30))
            }
            await model.load(item: detail, isOfflineFallback: true)
            try #require(model.currentTime == 25, "the precondition: it begins at the later place, not at \(model.currentTime)")
            model.eventSinceLoad = true
            model.isPlaying = true
            model.currentTime = 35
            await model.syncProgress(.tick)
            model.isPlaying = false
            try #require(Self.waiting(server)?.currentTime == 35, "the precondition: the place waits")
            await Self.sendsTheQueue(server)
            #expect(server.finished && server.writes.isEmpty, "the finished title was made unheard: \(server.writes)")
        }
    }

    @Test("a kept place that waits while nothing plays keeps its moment, and another device's later mark stays", .needsAudio)
    func aStillPlayerDoesNotRenewTheMoment() async throws {
        try await Self.with(position: 2, minutesAgo: 600, backup: 25, backupMinutesAgo: 10) { server, model in
            server.offline = true
            await model.load(item: server.kept, isOfflineFallback: true)
            let moment = try #require(ListeningStore.mark(server.id)?.updatedAtMs)
            try #require(Self.waiting(server)?.queuedAt == moment, "the precondition: the kept place waits at its own moment")
            await model.syncProgress(.tick)
            #expect(Self.waiting(server)?.queuedAt == moment, "nobody heard anything, and the place looks new")
            server.finished = true
            server.position = 60
            server.lastUpdate = Self.ago(5)
            await Self.sendsTheQueue(server)
            #expect(server.finished && server.writes.isEmpty, "the finished title was made unheard: \(server.writes)")
        }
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

    @Test("a start at the server's stand with nothing kept here: an older place that comes back later does not move the player, a later one does",
          .needsAudio, arguments: [true, false])
    func aPlaceThatComesBackLater(episode: Bool) async throws {
        try await Self.with(position: 45, minutesAgo: 4, backup: nil, episode: episode) { server, model in
            await model.load(item: try await server.fetchItemDetail(itemId: server.id))
            try #require(model.currentTime == 45 && ListeningStore.mark(server.id) == nil, "the precondition: only the server named a place")
            // As the places of a person who is back do (`HeldStands.settle`).
            ListeningStore.record(server.id, position: 25, duration: 60, atMs: Self.ago(5))
            #expect(model.storedStandTarget() == nil, "the older place moves the player back at play")
            model.followStoredStand()
            await Task.yield()
            #expect(model.currentTime == 45, "the older place moves the silent player back to \(model.currentTime)")
            ListeningStore.record(server.id, position: 55, duration: 60, atMs: Self.ago(1))
            #expect(model.storedStandTarget() == 55, "a later place of another device is not taken")
        }
    }

    @Test("a start at the place of a kept answer, heard for seconds without a network: the pause has its own moment, not the server's",
          .needsAudio)
    func aPauseAfterItIsNew() async throws {
        try await Self.with(position: 45, minutesAgo: 4, backup: nil) { server, model in
            server.offline = true
            await model.load(item: server.kept, isOfflineFallback: true)
            try #require(model.currentTime == 2 && ListeningStore.mark(server.id) == nil, "the precondition: the kept answer names the place")
            let before = Date().timeIntervalSince1970 * 1000
            model.play(caller: "witness")
            model.pause()
            await model.pauseRound?.value // may be nil: the pause above set it
            let kept = try #require(ListeningStore.mark(server.id), "the pause kept nothing")
            #expect(kept.updatedAtMs >= before - 1, "the pause has the moment of the server's old place")
        }
    }

    @Test("a start with no word of anybody takes the place that comes later", .needsAudio)
    func nobodyNamedAPlace() async throws {
        try await Self.with(position: 0, minutesAgo: 0, backup: nil) { server, model in
            await model.load(item: LibraryItemDetail(id: server.id, media: server.kept.media, userMediaProgress: nil))
            ListeningStore.record(server.id, position: 25, duration: 60, atMs: Self.ago(5))
            #expect(model.storedStandTarget() == 25)
        }
    }

    @Test("a title another device finished after a jump over a kept stand is finished: the jump does not take that back", .needsAudio)
    func aLaterEndWinsOverAJump() async throws {
        try await Self.with(position: 60, minutesAgo: -1, backup: 25) { server, model in
            server.finished = true
            server.offline = true
            await model.load(item: server.kept, isOfflineFallback: true)
            await model.seek(to: 30)
            try #require(model.currentTime == 30 && !model.startSourceResolved, "the precondition: the jump waits for the answer")
            server.offline = false
            await model.reconcileWithServer()
            #expect(server.finished && server.writes.isEmpty, "the jump took the later end back: \(server.writes)")
            #expect(model.currentTime >= 59, "the title stands at \(model.currentTime)")
        }
    }

    @Test("the rule: who answers a start, and whose stand it takes")
    func theRules() {
        func answered(_ asked: Bool, restart: Bool = false, detail: Bool, kept: Bool = false,
                      backup: Bool = false, flushed: Bool = false) -> Bool {
            SyncRules.startAnswered(serverPlace: asked ? .kept : .notKept, restart: restart, detailHasProgress: detail, detailIsKept: kept,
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
                    == (detail || backup || flushed), "a source whose server keeps no places changed")
        } } } }
        #expect(!SyncRules.startAnswered(serverPlace: .unknown, restart: false, detailHasProgress: true, detailIsKept: true,
                                         fromBackup: true, fromFlushed: true), "a place nobody can speak for is written over")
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
        #expect(PlayerCoordinator.serverWord(server, backup: [60, 2_000, 60], serverPlace: .kept) == nil)
        #expect(PlayerCoordinator.serverWord(server, backup: [60, 500, 60], serverPlace: .kept) == false)
        #expect(PlayerCoordinator.serverWord(server, backup: nil, serverPlace: .kept) == false)
        #expect(PlayerCoordinator.serverWord(server, backup: [60, 2_000, 60], serverPlace: .notKept) == false, "other sources as before")
        #expect(PlayerCoordinator.serverWord(nil, backup: nil, serverPlace: .kept) == nil)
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

    @Test("a downloaded music title without a place that plays at once asks once, with its play, not before it opens too")
    func musicAsksWithItsPlay() {
        let asks = PlayerCoordinator.asksBeforeItOpens
        #expect(!asks("sub:album:a", true, .kept) && !asks("sub:playlist:p", true, .unknown), "two waits stand one behind the other")
        #expect(asks("sub:album:a", false, .kept), "a paused title shows 00:00")
        for book in ["li_book", "abspod:show:ep", "jf:book:b1"] {
            #expect(asks(book, true, .kept) && asks(book, false, .kept), "\(book)")
        }
        #expect(!asks("rss:feed:e1", false, .notKept))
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
        #expect(try await provider.serverProgress(itemId: "abspod:show:ep")?.lastUpdate == 7_000)
        #expect(server.requests.map(\.path) == ["/api/me/progress/show/ep"], "more than the one episode was asked: \(server.requests.map(\.path))")
        #expect(try await provider.serverProgress(itemId: "abspod:show:new") == nil)
        await #expect(throws: (any Error).self, "an answer that failed says there is none") {
            _ = try await provider.serverProgress(itemId: "abspod:show:broken")
        }
    }
}
#endif
