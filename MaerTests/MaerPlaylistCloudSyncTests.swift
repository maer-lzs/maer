// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The runner sends a local playlist change by itself: a list made without
/// a restart and without the far side moving stands at the carrier after
/// the send delay, and the reconcile's own apply does not send again.
@MainActor
struct MaerPlaylistCloudSyncTests {
    private final class RecordingCarrier: PlaylistCarrier {
        var name: String { "recording" }
        var snapshot = MaerPlaylistMerge.Snapshot()
        var stores: [MaerPlaylistMerge.Snapshot] = []
        func held() -> MaerPlaylistMerge.Snapshot { snapshot }
        func store(_ snapshot: MaerPlaylistMerge.Snapshot) {
            self.snapshot = snapshot
            stores.append(snapshot)
        }
        func start(onChange: @escaping @MainActor () -> Void) {}
        func stop() {}
        func refresh(by caller: String) async {}
    }

    @Test("a local change reaches the carrier without a restart and without the far side", .ownStores)
    func aLocalChangeReachesTheCarrierByItself() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("playlist-send-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        AppStorageKeys.set(true, for: AppStorageKeys.podcastICloudSync)

        let store = MaerPlaylists(database: MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path))
        let carrier = RecordingCarrier()
        let runner = MaerPlaylistCloudSync(carrier: carrier, playlists: store, idFormSettled: { true })
        runner.start()
        let sentAtStart = carrier.stores.count

        let list = store.create(name: "Unterwegs")
        _ = store.add(itemId: "rss:a", to: list.id)
        _ = store.add(itemId: "rss:b", to: list.id)
        #expect(carrier.stores.count == sentAtStart, "the send runs on the next turn, three edits become one")
        // may be nil: the count after it asks for the send.
        await runner.sendTask?.value
        #expect(carrier.stores.count == sentAtStart + 1, "the change travelled without a restart, once")
        #expect(carrier.snapshot.lists[list.id]?.itemIds == ["rss:a", "rss:b"])

        // The reconcile's own apply of the far side is not a local change:
        // the far side renames, nothing is sent back for it.
        var far = carrier.snapshot
        var renamed = try #require(far.lists[list.id])
        renamed.name = "Unterwegs (iPad)"
        renamed.nameUpdatedAt = (renamed.nameUpdatedAt ?? 0) + 60
        renamed.updatedAt += 60
        far.lists[list.id] = renamed
        carrier.snapshot = far
        let sentBefore = carrier.stores.count
        let sendBefore = runner.sendTask
        runner.reconcile()
        #expect(store.playlist(id: list.id)?.name == "Unterwegs (iPad)", "the far side's name was applied")
        // No send was scheduled by the apply, and the last one has ended
        // before the stores are counted.
        #expect(runner.sendTask == sendBefore, "applying the far side scheduled a send")
        // may be nil: the expectation above holds the task to the one before.
        await runner.sendTask?.value
        #expect(carrier.stores.count == sentBefore, "applying the far side sends nothing back")
        withExtendedLifetime(runner) {}
    }

    private func place() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("playlist-round-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// Rows the start could not read are unknown, not empty.
    @Test("over lists the start could not read no round runs, and once they are read the newer list of this device wins", .ownStores)
    func noRoundOverUnreadLists() async throws {
        let directory = try place()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("maer.sqlite").path
        let before = MaerPlaylists(database: MaerDatabase(path: file))
        let list = before.create(name: "Unterwegs")
        _ = before.add(itemId: "rss:a", to: list.id)
        await before.awaitPendingWrites()
        let mine = try #require(before.playlist(id: list.id))

        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file)
        let store = MaerPlaylists(database: MaerDatabase(path: file))
        #expect(store.playlists.isEmpty && store.startIncomplete, "the precondition: the start read nothing")
        let carrier = RecordingCarrier()
        carrier.snapshot.lists[list.id] = .init(name: "Alt", updatedAt: mine.updatedAt - 500, itemIds: [])
        let runner = MaerPlaylistCloudSync(carrier: carrier, playlists: store, identity: { nil }, idFormSettled: { true },
                                           syncEnabled: { true })
        runner.reconcile()
        #expect(store.playlists.isEmpty, "the carrier's older list stands for the one nobody read")

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file)
        runner.reconcile()
        #expect(store.playlist(id: list.id)?.name == "Unterwegs")
        #expect(store.playlist(id: list.id)?.itemIds == ["rss:a"])
        #expect(carrier.snapshot.lists[list.id]?.name == "Unterwegs", "the newer list did not reach the carrier")
        await store.awaitPendingWrites()
        #expect(MaerPlaylists(database: MaerDatabase(path: file)).playlist(id: list.id)?.name == "Unterwegs")
    }

    @Test("what the store makes of a merged list reaches the carrier in the same round", .ownStores)
    func whatFollowsAMergeTravelsWithIt() async throws {
        let directory = try place()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = MaerPlaylists(database: MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path))
        let carrier = RecordingCarrier()
        var far = MaerPlaylistMerge.Entry(name: "Folgen", updatedAt: 1_000, itemIds: ["rss:a"])
        far.passedFields = PassedFields(["later": "x"])
        carrier.snapshot.lists["l"] = far
        let runner = MaerPlaylistCloudSync(carrier: carrier, playlists: store, identity: { nil }, idFormSettled: { true },
                                           syncEnabled: { true }, afterMerge: { $0.rename(playlistId: "l", to: "Ordner") })
        store.changed = { [weak runner] in runner?.noteLocalChange() }
        runner.reconcile()
        #expect(store.playlist(id: "l")?.name == "Ordner", "the precondition: the store changed the merged list")
        #expect(carrier.snapshot.lists["l"]?.name == "Ordner", "the change waits for the next round")
        #expect(carrier.snapshot.lists["l"]?.passedFields == far.passedFields, "a later build's fields left the list")
        #expect(carrier.stores.count == 1)
    }

    @Test("a show stays in its folder when the folder it should go to is gone", .ownStores)
    func aMissingFolderTakesNoShow() async throws {
        let directory = try place()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = MaerPlaylists(database: MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path))
        let folder = store.createFolder(name: "Morgens", show: "feed-a")
        store.file(show: "feed-a", into: "gone")
        #expect(store.playlist(id: folder.id)?.itemIds == [PodcastFolder.entry(feedKey: "feed-a")], "the show left its folder for none")
        let next = store.create(name: "Abends")
        store.file(show: "feed-a", into: next.id)
        #expect(store.playlist(id: folder.id) == nil, "a folder without a show goes")
        #expect(store.playlist(id: next.id)?.itemIds == [PodcastFolder.entry(feedKey: "feed-a")])
    }
}
#endif
