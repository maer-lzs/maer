// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import AVFoundation
import Foundation
import Testing
@testable import Maer

/// The gate of every change to the reconcile: the device switch with two
/// players on one progress server, as two devices share one. The tablet
/// stood at 25 s, the phone listened on to 45 s and paused; the tablet
/// presses play while the server answers at once, late, not at all or
/// only on a second try. On no way does the server fall below the other
/// device's stand, and once the server answers, the tablet stands at it or
/// further. Serial: the cases share the offline queue.
@Suite(.serialized, .ownStores, .ownWidgetFiles)
struct DeviceSwitchTests {
    /// A progress server that can answer late, fail or be out of reach, and
    /// writes down every write.
    final class Server: AudioProvider {
        let file: String
        let duration: Double
        var position: Double
        var lastUpdate: Double
        var delay: Double = 0
        /// The answers wait here until the case lets them go.
        var holdsAnswers = false
        private var waiting: [CheckedContinuation<Void, Never>] = []
        /// The writes wait before they reach the server, until the case lets
        /// them go.
        var holdsWrites = false
        private(set) var heldWrites: [CheckedContinuation<Void, Never>] = []
        /// A music server: it keeps places, and no write reads its moment back.
        var isMusic = false
        var offline = false
        var failReads = 0
        var writes: [Double] = []
        /// Every question for the detail, answered or not.
        var reads = 0
        /// Every read as it comes, by its number: a witness waits for a read,
        /// not for a time.
        let readEvents = AsyncStream.makeStream(of: Int.self)
        /// Whether a write marked the title finished.
        var finished = false
        init(file: String, duration: Double, position: Double) {
            self.file = file
            self.duration = duration
            self.position = position
            self.lastUpdate = Date().timeIntervalSince1970 * 1000 - 600_000
        }
        var providerId: String { "device-switch" }
        var keepsMarksOnDevice: Bool { false }
        var capabilities: ProviderCapabilities { isMusic ? [] : [.progressSync] }
        func serverPlace(itemId: String) -> ServerPlace { .kept }
        var streamAuthHeaders: [String: String] { [:] }
        func fetchLibraries() async throws -> [ABSLibrary] { [] }
        func fetchLibraryItems(libraryId: String) async throws -> [LibraryItem] { [] }
        private func reach() throws {
            if offline { throw URLError(.notConnectedToInternet) }
        }
        func fetchItemDetail(itemId: String) async throws -> LibraryItemDetail {
            reads += 1
            readEvents.continuation.yield(reads)
            try reach()
            if failReads > 0 { failReads -= 1; throw URLError(.timedOut) }
            // The state of the moment the request arrived; the answer travels.
            let seen = (position, lastUpdate)
            if delay > 0 { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            if holdsAnswers { await withCheckedContinuation { waiting.append($0) } }
            return LibraryItemDetail(
                id: itemId,
                media: LibraryItemMedia(metadata: nil, duration: duration, chapters: nil, tracks: [
                    ABSAudioTrack(index: 0, startOffset: 0, duration: duration, contentUrl: file, metadata: nil),
                ]),
                userMediaProgress: MediaProgress(currentTime: seen.0, duration: duration, progress: nil,
                                                 isFinished: false, lastUpdate: seen.1))
        }
        func letAnswersGo() {
            holdsAnswers = false
            let held = waiting
            waiting = []
            for answer in held { answer.resume() }
        }
        func letWritesGo() {
            holdsWrites = false
            let held = heldWrites
            heldWrites = []
            for write in held { write.resume() }
        }
        func coverURL(forItemId itemId: String) -> URL? { nil }
        func streamURL(forContentPath contentPath: String) -> URL? {
            contentPath.hasPrefix("http") ? URL(string: contentPath) : URL(fileURLWithPath: contentPath)
        }
        func fetchAllProgress() async throws -> [String: BookProgress] {
            try reach()
            return [itemId: BookProgress(fraction: position / duration, isFinished: false,
                                         lastUpdate: lastUpdate, currentTime: position)]
        }
        var itemId = ""
        func updateProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) async throws {
            try reach()
            if holdsWrites { await withCheckedContinuation { heldWrites.append($0) } }
            position = currentTime
            lastUpdate = max(Date().timeIntervalSince1970 * 1000, lastUpdate + 1)
            writes.append(currentTime)
            if isFinished { finished = true }
        }
        func fetchBookmarks(itemId: String) async throws -> [ABSBookmark] { [] }
        func createBookmark(itemId: String, time: Double, title: String) async throws {}
        func deleteBookmark(itemId: String, time: Double) async throws {}
    }

    private static func device(_ server: Server, _ id: String) async throws -> PlayerViewModel {
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        await model.reconcileWithServer()
        #expect(model.startSourceResolved, "the precondition: the server answered the load")
        return model
    }

    private static func playAndPause(_ model: PlayerViewModel, to position: Double, _ server: Server) async throws {
        await model.seek(to: position, userInitiated: false)
        let before = server.writes.count
        model.isPlaying = true
        model.pause()
        await eventually("the pause wrote its stand") { server.writes.count > before }
        #expect(server.writes.count == before + 1, "the precondition: the pause wrote its stand once")
    }

    /// How a case goes after the tablet presses play.
    struct Case {
        var delay: Double = 0
        /// The answer comes after the tick, however long the way to it takes.
        var answersAfterTheTick = false
        var offline = false
        var failReads = 0
        var otherDevice = true
        /// Seconds the tablet plays on before its tick, from 25.
        var playsOn: Double = 0
        var tick = false
        /// The network comes back after the tick.
        var backOnline = false
        /// Whether a reconcile answers the start at all; without an answer
        /// the case waits for the next try of the loop, refused like the first.
        var answers = true
        var duration: Double = 60
    }

    struct Outcome {
        let server: Double
        let tablet: Double
        let writesAfter: [Double]
    }

    private static func run(_ c: Case) async throws -> Outcome {
        let file = try TickWorkTests().tone(seconds: c.duration)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "device-switch-\(UUID().uuidString)"
        let server = Server(file: file.path, duration: c.duration, position: 5)
        server.itemId = id
        let tablet = try await device(server, id)
        let phone = try await device(server, id)
        defer { tablet.stop(); phone.stop() }
        try await playAndPause(tablet, to: 25, server)
        if c.otherDevice { try await playAndPause(phone, to: 45, server) }
        ListeningStore.noteFlushed(id, position: tablet.lastSyncedTime, atMs: Date().timeIntervalSince1970 * 1000)
        let before = server.writes.count
        server.delay = c.delay
        server.holdsAnswers = c.answersAfterTheTick
        defer { server.letAnswersGo() }
        server.offline = c.offline
        server.failReads = c.failReads
        await tablet.playWithServerCheck(caller: "device switch")
        if c.playsOn > 0 {
            await tablet.seek(to: 25 + c.playsOn, userInitiated: false)
            // A move of the app is nothing heard, and a tick sends only what was.
            await eventually("the tablet is heard there") { !tablet.playsUnheard }
        }
        if c.tick { await tablet.syncProgress(.tick) }
        if c.answersAfterTheTick {
            try #require(!tablet.startSourceResolved, "the precondition: the tick came before the answer")
            server.letAnswersGo()
        }
        if c.backOnline { server.offline = false }
        if c.answers {
            // The loop of tries ends once a reconcile answered the start;
            // that reconcile drained the queue.
            try await TaskWait.required(tablet.reconcileRetry, "the loop of tries")
        } else {
            // No answer comes: the next try of the loop is the window,
            // refused like the first; the writes are counted after it.
            let asked = server.reads
            for await n in server.readEvents.stream where n > asked { break }
            await Task.yield()
        }
        return Outcome(server: server.position, tablet: tablet.currentTime,
                       writesAfter: Array(server.writes.dropFirst(before)))
    }

    /// The invariant of every case with the other device: nothing below 45.
    private static func nothingBelowTheOther(_ o: Outcome, _ name: String) {
        #expect(o.writesAfter.allSatisfy { $0 >= 45 }, "\(name): a write below the other device's stand: \(o.writesAfter)")
        #expect(o.server >= 45, "\(name): the server fell to \(o.server)")
    }

    @Test("A: the server answers at once, the tablet starts at the other device's stand", .needsAudio)
    func answersAtOnce() async throws {
        let o = try await Self.run(Case())
        Self.nothingBelowTheOther(o, "A")
        #expect(o.tablet >= 45, "A: \(o.tablet)")
    }

    @Test("B: the answer comes late, a tick before it without moving", .needsAudio)
    func lateAnswerTickWithoutMoving() async throws {
        let o = try await Self.run(Case(answersAfterTheTick: true, tick: true))
        Self.nothingBelowTheOther(o, "B")
        #expect(o.tablet >= 45, "B: \(o.tablet)")
    }

    @Test("C: the answer comes late, no tick before it", .needsAudio)
    func lateAnswerNoTick() async throws {
        let o = try await Self.run(Case(delay: 3))
        Self.nothingBelowTheOther(o, "C")
        #expect(o.tablet >= 45, "C: \(o.tablet)")
    }

    @Test("D: no answer at all, the tablet plays on six seconds and ticks: nothing goes out", .needsAudio, .timeLimit(.minutes(1)))
    func noAnswerAtAll() async throws {
        let o = try await Self.run(Case(offline: true, playsOn: 6, tick: true, answers: false))
        Self.nothingBelowTheOther(o, "D")
        #expect(o.writesAfter.isEmpty, "D: \(o.writesAfter)")
    }

    @Test("D, then an answer: the first try fails, the next one answers while it plays, the tablet moves to the other stand", .needsAudio)
    func firstTryFailsSecondAnswers() async throws {
        let o = try await Self.run(Case(failReads: 1, playsOn: 6, tick: true))
        Self.nothingBelowTheOther(o, "second try")
        #expect(o.tablet >= 45, "second try: \(o.tablet)")
    }

    @Test("E: the answer comes late, the tablet played six seconds and ticked before it", .needsAudio)
    func lateAnswerAfterMovingTick() async throws {
        let o = try await Self.run(Case(answersAfterTheTick: true, playsOn: 6, tick: true))
        Self.nothingBelowTheOther(o, "E")
        #expect(o.tablet >= 45, "E: \(o.tablet)")
    }

    @Test("echo: offline from 25 to 50 while the server holds 45: no jump, 50 goes out", .needsAudio)
    func theEchoBoundary() async throws {
        let o = try await Self.run(Case(offline: true, playsOn: 25, tick: true, backOnline: true))
        Self.nothingBelowTheOther(o, "echo")
        #expect(o.tablet >= 50, "echo: the tablet jumped back to \(o.tablet)")
        #expect(o.server >= 50, "echo: 50 did not go out, the server holds \(o.server)")
    }

    @Test("offline past the other device: from 25 to 60, the server holds an older 45; what was heard goes out", .needsAudio)
    func offlinePastTheOtherDevice() async throws {
        let o = try await Self.run(Case(offline: true, playsOn: 35, tick: true, backOnline: true, duration: 120))
        Self.nothingBelowTheOther(o, "past")
        #expect(o.server >= 60, "past: what was heard here is lost, the server holds \(o.server)")
    }

    @Test("the queue drains at the answer: alone from 25 to 40 unanswered, then the server has 40", .needsAudio)
    func theQueueDrainsAtTheAnswer() async throws {
        let o = try await Self.run(Case(offline: true, otherDevice: false, playsOn: 15, tick: true, backOnline: true))
        #expect(o.server >= 40, "the queued 40 did not go out: \(o.server)")
    }

    @Test("offline behind the other device: from 25 to 31, the server holds 45; with the network 31 is dropped and the tablet jumps", .needsAudio)
    func offlineBehindTheOtherDevice() async throws {
        let o = try await Self.run(Case(offline: true, playsOn: 6, tick: true, backOnline: true))
        Self.nothingBelowTheOther(o, "behind")
        #expect(o.tablet >= 45, "behind: \(o.tablet)")
    }

    @Test("offline alone loses nothing: from 25 to 300, then the network, the server has 300", .needsAudio)
    func offlineAloneLosesNothing() async throws {
        let o = try await Self.run(Case(offline: true, otherDevice: false, playsOn: 275, tick: true,
                                        backOnline: true, duration: 320))
        #expect(o.server >= 300, "offline alone lost its stand: \(o.server)")
    }

    @Test("offline to the end loses nothing: unanswered from 25 to the end, then the network, the server has the end and finished", .needsAudio)
    func offlineToTheEndLosesNothing() async throws {
        let file = try TickWorkTests().tone(seconds: 60)
        defer { try? FileManager.default.removeItem(at: file) }
        let id = "device-switch-\(UUID().uuidString)"
        let server = Server(file: file.path, duration: 60, position: 5)
        server.itemId = id
        let tablet = try await Self.device(server, id)
        defer { tablet.stop() }
        try await Self.playAndPause(tablet, to: 25, server)
        ListeningStore.noteFlushed(id, position: tablet.lastSyncedTime, atMs: Date().timeIntervalSince1970 * 1000)
        server.offline = true
        await tablet.playWithServerCheck(caller: "device switch")
        #expect(!tablet.startSourceResolved, "the precondition: the start has no answer")
        await tablet.finishBook()
        #expect(!server.finished, "the precondition: nothing reached the server offline")
        server.offline = false
        // The network is back; the next answer drains the queue, as on the
        // return to the foreground.
        await tablet.reconcileWithServer()
        await eventually("the end went out as finished") { server.finished }
        #expect(server.position >= 59, "the end did not go out: \(server.position)")
        #expect(tablet.pendingServerConflict == nil, "the device asks a question after the network")
    }
}
