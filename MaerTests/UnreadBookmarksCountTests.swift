// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization
import Testing
@testable import Maer

/// While the bookmarks of a Subsonic server do not read, the place of an
/// album waits. Its songs count all the same: a count goes over nothing.
@MainActor
@Suite(.ownStores)
struct UnreadBookmarksCountTests {
    private static let album = "sub:album:al-1"
    nonisolated private static let songs = #"""
        "album": {"id": "al-1", "name": "Album", "song": [
          {"id": "s1", "title": "One", "duration": 100}, {"id": "s2", "title": "Two", "duration": 200}]}
        """#

    private final class Rows: SyncQueueStorage {
        var held: [String: SyncQueue.PendingUpdate] = [:]
        func load() -> [String: SyncQueue.PendingUpdate] { held }
        func save(_ pending: [String: SyncQueue.PendingUpdate]) { held = pending }
        func awaitPendingWrites() async {}
        let startReadFailed = false
    }

    /// A server whose bookmarks do not read, and a player with its album.
    @MainActor
    private struct Rig {
        let stand: SubsonicStand
        let model: PlayerViewModel
        let queue: SyncQueue
        let file: URL

        /// `isKept`: the title comes from its download, and the server named
        /// its songs to nobody in this run.
        static func open(isKept: Bool, standsAt backup: Double? = nil) async throws -> Rig {
            let stand = try await SubsonicStand.start(["getAlbum": UnreadBookmarksCountTests.songs, "getBookmarks": #""bookmarks": {}"#,
                                                       "getPlaylists": #""playlists": {}"#])
            stand.block("getBookmarks")
            let file = try TickWorkTests().tone(seconds: 60)
            let model = PlayerViewModel(provider: stand.provider, localTracks: { _ in [0: file, 1: file] }, isOnline: { true },
                                        stats: OwnStats.make())
            let queue = SyncQueue(storage: Rows(), defaults: AppStorageKeys.store)
            model.syncQueue = queue
            if let backup { ListeningStore.record(UnreadBookmarksCountTests.album, position: backup, duration: 300, atMs: RestoreAsksFirstTests.ago(10)) }
            await model.load(item: isKept ? kept : try await stand.provider.fetchItemDetail(itemId: UnreadBookmarksCountTests.album),
                             isOfflineFallback: isKept)
            // The clock of the case moves the title, not the sound.
            model.player = nil
            return Rig(stand: stand, model: model, queue: queue, file: file)
        }

        private static var kept: LibraryItemDetail {
            let tracks = [(0.0, 100.0, "s1"), (100, 200, "s2")].enumerated().map { index, song in
                ABSAudioTrack(index: index, startOffset: song.0, duration: song.1, contentUrl: song.2, metadata: nil)
            }
            return LibraryItemDetail(id: UnreadBookmarksCountTests.album,
                                     media: LibraryItemMedia(metadata: nil, duration: 300, chapters: nil, tracks: tracks),
                                     userMediaProgress: nil)
        }

        /// The title sounded up to each of these places when the clock wrote.
        func hears(_ places: Double...) async {
            model.isPlaying = true
            model.eventSinceLoad = true
            for place in places {
                model.currentTime = place
                await model.syncProgress(.tick)
            }
        }

        /// In the order they arrived: two sent in one moment can change places.
        var counted: [String] { stand.asked("scrobble").compactMap { $0.query("id") } }
        var places: [String] { stand.asked("createBookmark").compactMap { $0.query("position") } }

        /// Until everything a count asks has gone out: an answered question
        /// of its own leaves later than a count begun before it.
        func settles() async {
            for _ in 0..<200 { await Task.yield() }
            _ = try? await stand.provider.fetchItemDetail(itemId: UnreadBookmarksCountTests.album)
        }

        func close() async {
            model.stop()
            await model.stopRound?.value // may be nil: a stop of a silent player keeps its round, nothing is asked of it here
            stand.stop()
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// The two ways the waiting place goes out.
    nonisolated enum Recovery: CaseIterable, Sendable {
        case thePlayerAsks, theQueueGoesOut
    }

    @Test("two songs heard while the bookmarks do not read count twice and write no place; once they read, the place goes out and counts nothing",
          .needsAudio, arguments: [false, true], Recovery.allCases)
    func theSongsCountWhileThePlaceWaits(isKept: Bool, recovery: Recovery) async throws {
        let rig = try await Rig.open(isKept: isKept)
        await rig.hears(10, 60, 130, 160)
        let both = await eventually("both songs count") { rig.counted.count == 2 }
        #expect(rig.counted.sorted() == ["s1", "s2"])
        #expect(rig.places.isEmpty, "a place went over bookmarks nobody read")
        #expect(rig.queue.pendingUpdate(itemId: Self.album)?.currentTime == 160, "the place does not wait")
        guard both else { await rig.close(); return }

        rig.stand.block("getBookmarks", false)
        switch recovery {
        case .thePlayerAsks: await rig.model.reconcileWithServer()
        case .theQueueGoesOut:
            let provider = rig.stand.provider
            await rig.queue.flush { _ in ProgressTarget(key: "source", client: provider) }
        }
        #expect(rig.places == ["60000"], "the place that waited did not go out: \(rig.places)")
        #expect(rig.counted.sorted() == ["s1", "s2"], "the place out of the queue counted a song again")
        if recovery == .theQueueGoesOut { await rig.model.reconcileWithServer() }
        await rig.hears(200)
        #expect(rig.places.last == "100000", "the player does not write on: \(rig.places)")
        #expect(rig.counted.sorted() == ["s1", "s2"], "the song that runs on counted again")
        await rig.close()
    }

    /// The first answer about the songs comes last, as from a slow server.
    @Test("a downloaded album whose songs the server names late asks once and counts each song once, also when its place goes out before the answer",
          .needsAudio, arguments: [false, true])
    func aLateAnswerCountsInTheOrderHeard(thePlaceGoesFirst: Bool) async throws {
        let rig = try await Rig.open(isKept: true)
        let songsAsked = Mutex(0), bookmarksRead = Mutex(false), gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        rig.stand.server.reply { request in
            func ok(_ inner: String) -> LoopbackServer.Reply {
                .answer(.json(#"{"subsonic-response": {"status": "ok", "version": "1.16.1", \#(inner)}}"#))
            }
            switch SubsonicStand.endpoint(request) {
            case "getAlbum":
                if songsAsked.withLock({ $0 += 1; return $0 }) == 1 {
                    gate.wait()
                    gate.signal()
                }
                return ok(Self.songs)
            case "getBookmarks": return bookmarksRead.withLock { $0 } ? ok(#""bookmarks": {}"#) : .answer(.status(403))
            default: return ok(#""none": {}"#)
            }
        }
        await rig.hears(10, 60, 130, 160)
        guard await eventually("the songs are asked for", { songsAsked.withLock { $0 } > 0 }) else { await rig.close(); return }
        let provider = rig.stand.provider
        // Time for a second question, whose answer would come first.
        for _ in 0..<3 { _ = try? await provider.fetchAllProgress() }
        #expect(songsAsked.withLock { $0 } == 1, "every tick asks for the songs")
        #expect(rig.counted.isEmpty, "\(rig.counted)")
        if thePlaceGoesFirst {
            bookmarksRead.withLock { $0 = true }
            await rig.queue.flush { _ in ProgressTarget(key: "source", client: provider) }
            #expect(rig.places == ["60000"], "the precondition: the place went out before the answer")
        }
        gate.signal()
        await eventually("both songs count") { rig.counted.count >= 2 }
        await rig.settles()
        await rig.hears(200)
        await rig.settles()
        #expect(rig.counted.sorted() == ["s1", "s2"], "\(rig.counted)")
        await rig.close()
    }

    @Test("counts the server does not take are not lost: the place out of the queue counts nothing again, and each goes out once", .needsAudio)
    func aRefusedCountComesWithThePlace() async throws {
        let rig = try await Rig.open(isKept: false)
        rig.stand.block("scrobble")
        await rig.hears(10, 130)
        await eventually("both counts are refused") { rig.counted.count == 2 }
        await rig.settles()
        rig.stand.block("scrobble", false)
        rig.stand.block("getBookmarks", false)
        let provider = rig.stand.provider
        for _ in 0..<2 { await rig.queue.flush { _ in ProgressTarget(key: "source", client: provider) } }
        await rig.settles()
        #expect(rig.places == ["30000"])
        #expect(rig.counted.count == 2, "the place counted again: \(rig.counted)")
        for _ in 0..<2 { await provider.sendHeldPlays() }
        #expect(rig.counted.dropFirst(2).sorted() == ["s1", "s2"], "\(rig.counted)")
        await rig.close()
    }

    @Test("a jump in a title that plays counts its song at once; a restored place and a jump in a paused title count nothing", .needsAudio)
    func onlyWhatIsHeardCounts() async throws {
        let rig = try await Rig.open(isKept: false, standsAt: 130)
        #expect(rig.queue.pendingUpdate(itemId: Self.album)?.currentTime == 130, "the precondition: the restored place waits")
        rig.model.currentTime = 20
        await rig.model.holdJumpUntilAnswered()
        await rig.settles()
        #expect(rig.counted.isEmpty, "nobody heard it: \(rig.counted)")
        rig.model.isPlaying = true
        rig.model.currentTime = 140
        await rig.model.holdJumpUntilAnswered()
        await eventually("the song of the jump counts") { rig.counted == ["s2"] }
        await rig.close()
    }

    @Test("a title whose account was replaced counts nothing for the next one", .needsAudio)
    func anotherAccountGetsNothing() async throws {
        let rig = try await Rig.open(isKept: false)
        // Far above the counts of the app, which other cases raise.
        rig.model.musicAccount = { _ in MusicAccountSwitch.Account(turn: 1_000_000) }
        await rig.hears(10, 130)
        await rig.settles()
        #expect(rig.counted.isEmpty, "\(rig.counted)")
        #expect(rig.places.isEmpty)
        await rig.close()
    }

    @Test("both servers behind one tab: the count goes to the server of the song's title", .needsAudio)
    func theUnionHandsItOn() async throws {
        let rig = try await Rig.open(isKept: false)
        MusicUnion(sources: [rig.stand.provider]).countPlay(itemId: Self.album, currentTime: 130, duration: 300)
        await eventually("the song counts") { rig.counted == ["s2"] }
        await rig.close()
    }
}
#endif
