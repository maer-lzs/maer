// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import OSLog
@testable import Maer

/// A reconcile asks the server and waits. On Android a title change kept
/// the model and the late answer moved the new title. On iOS a title change
/// builds a new model and stops the old one, so the late answer meets a
/// stopped model; these witnesses hold both: one model per title, and an
/// answer after the stop changes nothing.
@Suite(.serialized)
struct ReconcileStaleTests {
    /// A model of one title whose start the server has not answered yet:
    /// loaded from a detail without the server's entry, as from a
    /// downloaded book, since a detail with one resolves the start in load.
    private static func unanswered(_ server: DeviceSwitchTests.Server, _ id: String) async throws -> PlayerViewModel {
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        let detail = try await server.fetchItemDetail(itemId: id)
        await model.load(item: LibraryItemDetail(id: detail.id, media: detail.media, userMediaProgress: nil))
        #expect(!model.startSourceResolved, "the precondition: the start is open")
        return model
    }

    @Test("an answer that comes after the stop moves nothing and says nothing on the stopped model", .heldTrack, .timeLimit(.minutes(1)))
    func anAnswerAfterTheStopChangesNothing() async throws {
        let server = DeviceSwitchTests.Server(file: try HeldTrack.address(), duration: 3_600, position: 100)
        server.itemId = "stale-\(UUID().uuidString)"
        let model = try await Self.unanswered(server, server.itemId)
        defer { model.stop() }
        let before = model.currentTime
        // Another device wrote further on; the answer travels for a while.
        server.position = 900
        server.lastUpdate = Date().timeIntervalSince1970 * 1000
        server.delay = 0.5
        // The stop comes once the question reached the server, while its
        // answer travels: the read says so, not a time.
        let asked = server.reads
        let since = Date()
        let reconcile = Task { await model.reconcileWithServer() }
        for await n in server.readEvents.stream where n > asked { break }
        model.stop()
        await reconcile.value
        #expect(model.currentTime == before, "the late answer moved the stopped model")
        #expect(model.sourceHint != .serverAdopted, "the late answer left its hint on the stopped model")
        #expect(!model.startSourceResolved, "the late answer closed the start of a stopped model")
        #expect(try !Self.playerLines(since: since, prefix: "RECONCILE stale answer dropped").isEmpty,
                "the dropped answer leaves no line in the log")
    }

    /// The app's lines of the category `player` since `moment` that begin
    /// with `prefix`; the store sorts them itself.
    private static func playerLines(since moment: Date, prefix: String) throws -> [String] {
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        let ofThePlayer = NSPredicate(format: "subsystem == %@ AND category == %@ AND composedMessage BEGINSWITH %@",
                                      AppLogSubsystem.value, "player", prefix)
        return try store.getEntries(at: store.position(date: moment), matching: ofThePlayer)
            .compactMap { ($0 as? OSLogEntryLog)?.composedMessage }
            .filter { $0.hasPrefix(prefix) }
    }

    /// The wait between two tries in the witness's hand: it says that a try
    /// waits and ends the wait when told, whatever the clock says.
    @MainActor
    private final class HeldPause {
        private(set) var waits: [Double] = []
        private var waiting: CheckedContinuation<Void, Never>?

        func pause(_ seconds: Double) async {
            waits.append(seconds)
            await withCheckedContinuation { waiting = $0 }
        }

        var holds: Bool { waiting != nil }

        func letGo() {
            waiting?.resume()
            waiting = nil
        }
    }

    /// The model stops while the next try waits, and the server is back by
    /// then. Without the stop that same wait ends in a new question, so the
    /// silence after a stop is the stop's own.
    @Test("a start without an answer is asked again after the wait, and never after a stop", .heldTrack,
          .timeLimit(.minutes(1)), arguments: [true, false])
    func theRetryEndsAtTheStop(stops: Bool) async throws {
        let server = DeviceSwitchTests.Server(file: try HeldTrack.address(), duration: 3_600, position: 100)
        server.itemId = "stale-retry-\(UUID().uuidString)"
        let model = try await Self.unanswered(server, server.itemId)
        defer { model.stop() }
        // The answer moves the place, and a jump in the held track would wait
        // for it; without an engine it builds a queue and goes on.
        model.player = nil
        let held = HeldPause()
        model.reconcilePause = { await held.pause($0) }
        server.offline = true
        model.isPlaying = true
        let first = Task { await model.reconcileWithServer() }
        model.keepAskingUntilAnswered(after: first)
        try #require(await eventually("the next try waits") { held.holds })
        let tries = model.reconcileRetry
        #expect(held.waits == [SyncRules.reconcileRetryDelay(attempt: 0)], "the first wait is not the rule's")
        if stops { model.stop() }
        server.offline = false
        let asked = server.reads
        held.letGo()
        try await TaskWait.required(tries, "the loop of tries")
        if stops {
            #expect(server.reads == asked, "the start was asked again after the stop")
            #expect(!model.startSourceResolved)
        } else {
            #expect(server.reads > asked, "the start was not asked again")
            #expect(model.startSourceResolved, "the answer did not close the start")
            model.stop()
        }
        #expect(held.waits.count == 1, "a further try waited")
    }
}
#endif
