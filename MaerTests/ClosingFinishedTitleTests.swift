// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Closing a finished title that nobody moved says nothing of it: the list
/// keeps the moment it ended and that it is finished, and nothing goes to the
/// server or waits for it.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles, .timeLimit(.minutes(3)))
struct ClosingFinishedTitleTests {
    nonisolated enum Closed: CaseIterable, Sendable {
        /// It played to its end and lies open there.
        case endedHere
        /// Finished before, opened and not played.
        case openedAtItsEnd
        /// Marked as finished in the middle, opened and not played.
        case openedWhereItWasMarked
        /// It ended here, and the person went back in it.
        case movedBack
        /// Not finished, opened and not played.
        case unfinished

        var saysNothing: Bool {
            switch self {
            case .endedHere, .openedAtItsEnd, .openedWhereItWasMarked: true
            case .movedBack, .unfinished: false
            }
        }
    }

    @Test("a finished title nobody moved is closed without a word to the list, the server or the queue; one that was moved, and one not finished, names its place",
          .heldTrack, arguments: Closed.allCases)
    func aClosedFinishedTitleSaysNothing(closed: Closed) async throws {
        let id = "li_closed-\(UUID().uuidString)"
        let server = RestoreAsksFirstTests.Server(file: try HeldTrack.address(), id: id,
                                                  position: closed == .openedAtItsEnd ? 60 : 30, minutesAgo: 60)
        server.finished = closed == .openedAtItsEnd || closed == .openedWhereItWasMarked
        // Another place than any the player stands at, so a word on it shows.
        let known = BookProgress(fraction: 1, isFinished: true, lastUpdate: RestoreAsksFirstTests.ago(60), currentTime: 5.5)
        let library = LibraryViewModel(provider: server, database: OwnDatabase.make())
        library._seedForUITest([LibraryEntry(item: LibraryItem(id: id, media: nil, addedAt: nil), progress: known)])
        let queue = SyncQueue(storage: SyncQueueRowStorage(database: OwnDatabase.make()))
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { if !model.isStopped { model.stop() } }
        model.syncQueue = queue
        model.listenHistory = ListenHistory(database: OwnDatabase.make(), identity: { nil })
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        // The place without its engine: nothing here ever plays.
        model.player = nil
        if closed == .endedHere || closed == .movedBack { await model.finishBook() }
        if closed == .movedBack {
            // As a jump leaves it.
            model.currentTime = 20
            model.eventSinceLoad = true
        }
        try #require(!model.isPlaying && !model.awaitsPlace && model.isFinished == (closed != .unfinished),
                     "the precondition: it lies open, finished or not as asked")
        // From here on, so the word of the end itself is not in it.
        model.bookLibrary = library
        let place = model.currentTime, writes = server.writes
        try #require(place != 5.5, "the precondition: it stands at another place than the list says")
        model.stop()
        try await TaskWait.required(model.stopRound, "the stop's round")
        let told = library.knownStand(of: id)
        #expect(told == (closed.saysNothing ? 5.5 : place), "the list was told a place: \(String(describing: told))")
        #expect(server.writes == writes, "the closing wrote at the server: \(server.writes)")
        #expect(queue.pendingUpdate(itemId: id) == nil, "the closing left something waiting")
        ListeningStore.clearBackup(id)
    }
}
#endif
