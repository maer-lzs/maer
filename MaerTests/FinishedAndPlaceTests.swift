// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// What Audiobookshelf holds after a place or a mark went out: it drops the
/// place that comes with "not finished" over a finished entry, and it sets
/// "finished" by itself in the last seconds.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles)
struct FinishedAndPlaceTests {
    typealias Shelf = BookshelfStandIn

    private final class Rows: SyncQueueStorage {
        var held: [String: SyncQueue.PendingUpdate] = [:]
        func load() -> [String: SyncQueue.PendingUpdate] { held }
        func save(_ pending: [String: SyncQueue.PendingUpdate]) { held = pending }
        func awaitPendingWrites() async {}
        let startReadFailed = false
    }

    private func queue() -> SyncQueue { SyncQueue(storage: Rows(), defaults: AppStorageKeys.store) }

    /// A player over the shelf's book, loaded and answered.
    private func with(_ entry: Shelf.Entry?, _ body: (Shelf, PlayerViewModel) async throws -> Void) async throws {
        let shelf = try await Shelf.start(entry)
        defer { shelf.server.stop() }
        let file = try TickWorkTests().tone(seconds: Shelf.length)
        defer { try? FileManager.default.removeItem(at: file) }
        let client = shelf.client
        let model = PlayerViewModel(provider: client, localTracks: { _ in [0: file] }, isOnline: { true }, stats: OwnStats.make())
        defer { model.stop() }
        model.syncQueue = queue()
        await model.load(item: try await client.fetchItemDetail(itemId: Shelf.id))
        await model.reconcileWithServer()
        try await body(shelf, model)
    }

    /// Heard on to `place`, then the occasion writes it.
    private func hears(to place: Double, _ model: PlayerViewModel, _ origin: SyncOrigin = .pause) async {
        model.eventSinceLoad = true
        model.currentTime = place
        // A silent player owes no stand.
        model.isPlaying = true
        await model.syncProgress(origin)
        model.isPlaying = false
    }

    // MARK: A place

    @Test("two places in the last ten seconds: the server keeps the later one and calls the book finished", .needsAudio)
    func twoPausesInTheCredits() async throws {
        try await with(.init(place: 40)) { shelf, model in
            await hears(to: 52, model)
            await hears(to: 54, model)
            #expect(shelf.entry?.place == 54 && shelf.entry?.finished == true, "\(String(describing: shelf.entry))")
            await model.reconcileWithServer()
            #expect(model.currentTime == 54, "the player went to \(model.currentTime)")
        }
    }

    @Test("a jump into the credits and one pause there are two writes: the place stays", .needsAudio)
    func aJumpIntoTheCredits() async throws {
        try await with(.init(place: 20)) { shelf, model in
            await model.seek(to: 52, userInitiated: true)
            await eventually("the jump went out") { shelf.writes.count == 1 && !model.syncInFlight }
            await hears(to: 53, model)
            #expect(shelf.entry?.place == 53 && shelf.entry?.finished == true, "\(String(describing: shelf.entry))")
        }
    }

    @Test("heard to the end, the server says finished at the end", .needsAudio)
    func heardToTheEnd() async throws {
        try await with(.init(place: 40)) { shelf, model in
            await hears(to: 55, model)
            await hears(to: 60, model)
            #expect(shelf.entry?.place == 60 && shelf.entry?.finished == true, "\(String(describing: shelf.entry))")
        }
    }

    @Test("a finished book begun again in the middle and left after one write stands there, not finished, for an episode too")
    func begunAgainInTheMiddle() async throws {
        let shelf = try await Shelf.start(.init(place: 60, finished: true))
        defer { shelf.server.stop() }
        try await shelf.client.updateProgress(itemId: Shelf.id, currentTime: 20, duration: 60, isFinished: false)
        #expect(shelf.entry?.place == 20 && shelf.entry?.finished == false, "\(String(describing: shelf.entry))")
        shelf.set(.init(place: 60, finished: true))
        try await shelf.client.updateEpisodeProgress(libraryItemId: "show", episodeId: "ep", currentTime: 20, duration: 60, isFinished: false)
        #expect(shelf.entry?.place == 20 && shelf.entry?.finished == false, "\(String(describing: shelf.entry))")
        #expect(shelf.writes.allSatisfy { $0.finished == nil }, "a place says nothing of the mark")
    }

    @Test("the same from the queue, and a place after a mark taken back that waits is the one that counts")
    func fromTheQueue() async throws {
        for takesBackFirst in [false, true] {
            let shelf = try await Shelf.start(.init(place: 60, finished: true))
            defer { shelf.server.stop() }
            let (queue, client) = (queue(), shelf.client)
            if takesBackFirst {
                await queue.enqueue(itemId: Shelf.id, currentTime: 0, duration: 60, isFinished: false,
                                account: queue.stamp(of: Shelf.id), overFinished: true)
            }
            await queue.enqueue(itemId: Shelf.id, currentTime: 20, duration: 60, isFinished: false,
                                account: queue.stamp(of: Shelf.id), overFinished: true)
            await queue.flush(targetFor: { _ in ProgressTarget(key: client.providerId, client: client) })
            #expect(shelf.entry?.place == 20 && shelf.entry?.finished == false, "\(String(describing: shelf.entry))")
            #expect(queue.pendingUpdate(itemId: Shelf.id) == nil)
        }
    }

    // MARK: The mark taken back

    @Test("unheard is place 0 and not finished")
    func unheard() async throws {
        let shelf = try await Shelf.start(.init(place: 60, finished: true))
        defer { shelf.server.stop() }
        try await shelf.client.updateEpisodeProgress(libraryItemId: "show", episodeId: "ep", currentTime: 0, duration: 60, isFinished: false)
        #expect(shelf.entry?.place == 0 && shelf.entry?.finished == false)
        #expect(shelf.writes.last?.finished == false, "unheard is said, not guessed from the place")
    }

    @Test("finished at 30 from the web page, taken back in the player: the server stands a second earlier, not finished, and the player stays",
          .needsAudio)
    func takenBackInThePlayer() async throws {
        try await with(.init(place: 30, finished: true, updatedAt: RestoreAsksFirstTests.ago(5))) { shelf, model in
            model.currentTime = 30
            model.isFinished = true
            await model.toggleFinished()
            #expect(shelf.entry?.place == 29 && shelf.entry?.finished == false, "\(String(describing: shelf.entry))")
            #expect(model.currentTime == 30 && !model.isFinished)
            await model.reconcileWithServer()
            #expect(model.currentTime == 30, "the own second counts as a jump of another device: \(model.currentTime)")
            // Finished again on the web page, at the place that write left.
            shelf.set(.init(place: 29, finished: true, updatedAt: RestoreAsksFirstTests.ago(-1)))
            model.isFinished = true
            await model.toggleFinished()
            #expect(shelf.entry?.finished == false, "the same place again takes no mark back: \(String(describing: shelf.entry))")
        }
    }

    @Test("marked finished in the player and taken back at once: the book is unheard", .needsAudio)
    func markedAndTakenBack() async throws {
        try await with(.init(place: 30)) { shelf, model in
            await model.toggleFinished()
            #expect(shelf.entry?.place == 60 && shelf.entry?.finished == true, "the precondition: \(String(describing: shelf.entry))")
            await model.toggleFinished()
            #expect(shelf.entry?.place == 0 && shelf.entry?.finished == false, "\(String(describing: shelf.entry))")
        }
    }

    @Test("a book taken back in the list: heard out it is unheard, in the middle it keeps its place, with and without network",
          arguments: [60, 30] as [Double], [true, false])
    func takenBackInTheList(place: Double, online: Bool) async throws {
        let shelf = try await Shelf.start(.init(place: place, finished: true))
        defer { shelf.server.stop() }
        let (queue, client) = (queue(), shelf.client)
        let known = BookProgress(fraction: place / 60, isFinished: true, lastUpdate: 1_000, currentTime: place)
        let entry = LibraryEntry(item: LibraryItem(id: Shelf.id, media: LibraryItemMedia(metadata: nil, duration: 60, chapters: nil, tracks: nil),
                                                   addedAt: nil), progress: known)
        let database = OwnDatabase.make()
        if online {
            _ = await BookFinishMark.apply(entry, target: false, progress: known, provider: client,
                                           coordinator: CoordinatorRig.make(provider: client), libraryViewModel: nil,
                                           history: ListenHistory(database: database, identity: { nil }), sync: queue,
                                           upNext: PlayQueue(isPlayable: { _ in true }))
        } else {
            guard case .queue(let at, let length) = BookFinishMark.step(keptHere: false, target: false, fetch: .offline,
                                                                        knownDuration: 60, knownFraction: place / 60) else {
                Issue.record("nothing waits")
                return
            }
            await queue.enqueue(itemId: Shelf.id, currentTime: at, duration: length, isFinished: false,
                                account: queue.stamp(of: Shelf.id), overFinished: true)
            await queue.flush(targetFor: { _ in ProgressTarget(key: client.providerId, client: client) })
        }
        #expect(shelf.entry?.finished == false, "the button does nothing: \(String(describing: shelf.entry))")
        #expect(shelf.entry?.place == (place == 60 ? 0 : 29), "\(String(describing: shelf.entry))")
    }

    @Test("the same at Jellyfin: a book heard out is unheard at 0, not at its end, one in the middle keeps its place")
    func takenBackAtJellyfin() async throws {
        for (place, left) in [(100.0, 0.0), (30, 29)] {
            let book = ##"{"Id": "b1", "Name": "Book", "Type": "AudioBook", "RunTimeTicks": 1000000000, "UserData": {"PlaybackPositionTicks": \##(Int(place * 10_000_000)), "Played": true}}"##
            let jf = try await JellyfinStand.start(["/Users/u/Items/b1": book])
            defer { jf.stop() }
            let known = BookProgress(fraction: place / 100, isFinished: true, lastUpdate: 1_000, currentTime: place)
            let entry = LibraryEntry(item: LibraryItem(id: "jf:book:b1", media: LibraryItemMedia(metadata: nil, duration: 100, chapters: nil, tracks: nil),
                                                       addedAt: nil), progress: known)
            _ = await BookFinishMark.apply(entry, target: false, progress: known, provider: jf.provider,
                                           coordinator: CoordinatorRig.make(provider: jf.provider), libraryViewModel: nil,
                                           history: ListenHistory(database: OwnDatabase.make(), identity: { nil }), sync: queue(),
                                           upNext: PlayQueue(isPlayable: { _ in true }))
            let written = jf.written()
            #expect(written.count == 1 && written.first?.seconds == left && written.first?.played == false, "from \(place): \(written)")
        }
    }

    // MARK: Whose moment it is

    @Test("another device writes between the own write and the question after it: its entry is taken with the next answer",
          .needsAudio, arguments: [Shelf.Entry(place: 60, finished: true), Shelf.Entry(place: 45)])
    func writtenOverMeanwhile(_ other: Shelf.Entry) async throws {
        try await with(.init(place: 20)) { shelf, model in
            var other = other
            other.updatedAt = RestoreAsksFirstTests.ago(-1)
            shelf.writesOverTheNext(other)
            await hears(to: 25, model)
            #expect(model.lastKnownServerUpdate < other.updatedAt, "the other device's entry counts as the own echo")
            await model.reconcileWithServer()
            #expect(model.isFinished == other.finished && model.currentTime == other.place,
                    "the player stands at \(model.currentTime), finished \(model.isFinished)")
        }
    }

    @Test("nobody writes in between: the moment is the own one, no jump, one read per write", .needsAudio, arguments: [25, 55] as [Double])
    func theOwnMoment(place: Double) async throws {
        try await with(.init(place: 20)) { shelf, model in
            let before = shelf.reads
            await hears(to: place, model)
            #expect(shelf.reads == before + 1 && shelf.writes.count == 1)
            #expect(model.lastKnownServerUpdate == shelf.entry?.updatedAt)
            await model.reconcileWithServer()
            #expect(model.currentTime == place)
        }
    }
}
#endif
