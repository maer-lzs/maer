// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A music server that keeps an older place of this device because it
/// refuses the newer one: the next play goes on where the person is.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles)
struct RefusedPlaceTests {
    enum Service: CaseIterable { case subsonic, jellyfin }

    private final class Rows: SyncQueueStorage {
        var held: [String: SyncQueue.PendingUpdate] = [:]
        func load() -> [String: SyncQueue.PendingUpdate] { held }
        func save(_ pending: [String: SyncQueue.PendingUpdate]) { held = pending }
        func awaitPendingWrites() async {}
        let startReadFailed = false
    }

    /// The server's own clock against the one of this device, in seconds.
    @Test("a place the server refuses is not taken back by the older one it still names: after a jump in the same song, a pause and play go on there",
          .needsAudio, arguments: Service.allCases, [0, 3_600] as [Double])
    func theOldPlaceDoesNotComeBack(service: Service, serverRunsAhead: Double) async throws {
        let subsonicSongs = #""album": {"id": "a", "name": "Book", "song": [{"id": "s1", "title": "One", "duration": 100}, {"id": "s2", "title": "Two", "duration": 200}]}"#
        let moment = Date().addingTimeInterval(serverRunsAhead).ISO8601Format(.init(includingFractionalSeconds: true))
        let bookmark = ##""bookmarks": {"bookmark": [{"position": 20000, "comment": "sub:album:a", "changed": "\##(moment)", "entry": {"id": "s1", "title": "One"}}]}"##
        let book = ##"{"Id": "b1", "Name": "Book", "Type": "AudioBook", "RunTimeTicks": 1000000000, "UserData": {"PlaybackPositionTicks": 200000000, "Played": false, "LastPlayedDate": "\##(moment)"}}"##
        let sub = try await SubsonicStand.start(["getAlbum": subsonicSongs, "getPlaylists": #""playlists": {}"#])
        let jf = try await JellyfinStand.start(["/Users/u/Items/b1": book])
        defer { sub.stop(); jf.stop() }
        let id = service == .subsonic ? "sub:album:a" : "jf:book:b1"
        let provider: any AudioProvider = service == .subsonic ? sub.provider : jf.provider
        func asked() -> Int { service == .subsonic ? sub.asked("createBookmark").count : jf.written().count }

        let file = try TickWorkTests().tone(seconds: 100)
        defer { try? FileManager.default.removeItem(at: file) }
        let model = PlayerViewModel(provider: provider, localTracks: { _ in [0: file, 1: file] }, isOnline: { true }, stats: OwnStats.make())
        defer { model.stop() }
        model.syncQueue = SyncQueue(storage: Rows(), defaults: AppStorageKeys.store)
        await model.load(item: try await provider.fetchItemDetail(itemId: id))
        await model.playWithServerCheck(caller: "refused place")
        await model.seek(to: 20, userInitiated: false)
        model.pause()
        await eventually("the place at 20 went out") { asked() >= 1 }
        // The server holds it, and takes no other from here on.
        sub.answer("getBookmarks", bookmark)
        await eventually("the write at 20 ended") { !model.syncInFlight }
        sub.block("createBookmark")
        jf.block("/UserItems/b1/UserData")
        let before = asked()
        // No answer in between: the server's entry looks newer than all this device knows.
        #expect(model.currentTime == 20, "the precondition: it stands at \(model.currentTime)")
        await model.seek(to: 80, userInitiated: true)
        await eventually("the place at 80 was refused") { asked() > before }
        await eventually("the refused write ended") { !model.syncInFlight }
        #expect(model.syncQueue.pendingUpdate(itemId: id)?.currentTime == 80, "the refused place waits nowhere")
        await model.playWithServerCheck(caller: "refused place")
        await model.reconcileWithServer()
        #expect(model.currentTime >= 79, "the older place of the server took the player back to \(model.currentTime)")
    }
}
#endif
