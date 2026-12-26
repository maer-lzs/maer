// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Podcast playlists become folders: a folder is a Mär playlist whose
/// entries are shows (`show:<feedKey>`). It stands in the Podcasts tab, a
/// show in a folder leaves the loose grid of subscriptions, the tile counts
/// the new episodes of all its shows and starts the newest unheard episode
/// of each, the page starts in order or shuffled. A podcast list of
/// episodes becomes the folder of their shows once, the same on every
/// device; its unheard episodes go to Up Next once per device.
struct PodcastFolderTests {
    @Test("a show entry names its feed, and a folder holds shows only")
    func entries() {
        #expect(PodcastFolder.entry(feedKey: "abc") == "show:abc")
        #expect(PodcastFolder.feedKey(of: "show:abc") == "abc")
        #expect(PodcastFolder.feedKey(of: "rss:abc:1") == nil)
        #expect(PodcastFolder.isFolder(["show:a", "show:b"]))
        #expect(!PodcastFolder.isFolder([]), "an empty list is no folder")
        #expect(!PodcastFolder.isFolder(["show:a", "rss:b:1"]))
    }

    @Test("a folder is podcasts and stands in the Podcasts tab")
    func home() {
        #expect(MediaFamily.kind(for: "show:abc") == .podcasts)
        #expect(PlaylistHome.of(itemIds: ["show:a", "show:b"], isRoutine: false, markedForm: { _ in nil }) == .podcasts)
    }

    @Test("a list of episodes becomes the folder of their shows: first appearance, no show twice; the unheard go to Up Next")
    func migration() {
        let ids = ["rss:a:1", "rss:b:1", "rss:a:2", "rss:c:1", "rss:d:1"]
        let migrated = PodcastFolder.migrated(ids,
                                              feedKeyOf: { $0.split(separator: ":")[1].description },
                                              isHeard: { $0 == "rss:a:1" || $0 == "rss:c:1" },
                                              inOtherFolders: ["x"])
        #expect(migrated.entries == ["show:a", "show:b", "show:c", "show:d"])
        #expect(migrated.toUpNext == ["rss:b:1", "rss:a:2", "rss:d:1"])
        let again = PodcastFolder.migrated(migrated.entries, feedKeyOf: { _ in nil }, isHeard: { _ in false }, inOtherFolders: [])
        #expect(again.entries == migrated.entries && again.toUpNext.isEmpty, "a second run changes nothing")
        #expect(!PodcastFolder.needsMigration(["show:a"]))
        #expect(PodcastFolder.needsMigration(["rss:a:1"]))
        #expect(!PodcastFolder.needsMigration(["rss:a:1", "sub:song:1"]), "a mixed list is no podcast list")
    }

    @Test("a list with a show that stands in another folder stays a list: no folder, nothing to Up Next", arguments: [["a"], ["b"], ["a", "b"]])
    func aShowOfAnotherFolderKeepsTheList(others: Set<String>) {
        let ids = ["rss:a:1", "rss:b:1", "rss:a:2"]
        let migrated = PodcastFolder.migrated(ids, feedKeyOf: { $0.split(separator: ":")[1].description },
                                              isHeard: { _ in false }, inOtherFolders: others)
        #expect(migrated.entries == ids)
        #expect(migrated.toUpNext.isEmpty)
    }

    @Test("a list with an episode whose show is not known stays a list: no folder, nothing to Up Next")
    func episodeWithoutShowStays() {
        let rssOnly: (String) -> String? = { PlayerCoordinator.showId(forEpisodeId: $0).map { String($0.dropFirst("feed:".count)) } }
        for ids in [["abspod:li_1:ep_1", "abspod:li_1:ep_2"], ["rss:a:1", "abspod:li_1:ep_1"]] {
            #expect(PodcastFolder.needsMigration(ids), "the precondition: a list of podcast episodes")
            #expect(!PodcastFolder.migrates(ids, feedKeyOf: rssOnly), "\(ids)")
            let migrated = PodcastFolder.migrated(ids, feedKeyOf: rssOnly, isHeard: { _ in false }, inOtherFolders: [])
            #expect(migrated.entries == ids, "\(ids)")
            #expect(migrated.toUpNext.isEmpty, "\(ids)")
        }
        #expect(PodcastFolder.migrates(["rss:a:1", "rss:b:2"], feedKeyOf: rssOnly))
    }

    @Test("a show in a folder leaves the loose grid; the tile counts the new episodes of all its shows")
    func gridAndCount() {
        let folded = PodcastFolder.foldedShows(in: [["show:a", "show:b"], ["rss:x:1"], ["show:c"]])
        #expect(folded == ["a", "b", "c"])
        #expect(PodcastFolder.loose(["a", "x", "c", "y"], folded: folded) == ["x", "y"])
        #expect(PodcastFolder.newCount(["show:a", "show:b"], new: { $0 == "a" ? 2 : 3 }) == 5)
    }

    @Test("a folder starts the newest episode of each show, through the rule of a routine")
    func start() {
        #expect(PodcastFolder.ruleIds(["show:a", "show:b"]) == ["rule:newest:a", "rule:newest:b"])
    }

    @Test("a folder starts through the rules of its shows, any other list through its own entries")
    func theStartAsksTheRules() {
        #expect(RoutinePlayback.startIds(["show:a", "show:b"]) == ["rule:newest:a", "rule:newest:b"])
        for ids in [["rss:a:1", "show:b"], ["rule:next:a"], ["sub:song:1"], []] {
            #expect(RoutinePlayback.startIds(ids) == ids)
        }
    }

    @Test("the grid of the Podcasts tab leaves out the shows of a folder and keeps the others in their order")
    @MainActor func theGridHidesFoldedShows() {
        let infos = ["https://a.test/feed", "https://b.test/feed", "https://c.test/feed"].map {
            RecentShowInfo(show: PodcastShow(id: $0, title: $0, author: nil, artworkURL: nil, description: nil, feedURL: $0, episodes: []),
                           lastUpdated: 0, newCount: 1)
        }
        let folder = [PodcastFolder.entry(feedKey: infos[1].feedKey)]
        #expect(RecentShowInfo.loose(infos, lists: [folder, ["rss:x:1"]]).map(\.show.id) == ["https://a.test/feed", "https://c.test/feed"])
        #expect(RecentShowInfo.loose(infos, lists: []).count == 3)
        #expect(RecentShowInfo.inFolder(infos, entries: folder).map(\.show.id) == ["https://b.test/feed"])
    }
}

/// The move of the lists on devices that share a carrier: each folds its
/// own lists at start and a list that arrives by a merge after it; the
/// same input gives the same folder, so the devices settle and stop
/// writing, and each puts the unheard episodes in its own Up Next once.
@MainActor
struct PodcastFolderSyncTests {
    private final class RecordingCarrier: PlaylistCarrier {
        var name: String { "recording" }
        var snapshot = MaerPlaylistMerge.Snapshot()
        var stores = 0
        func held() -> MaerPlaylistMerge.Snapshot { snapshot }
        func store(_ snapshot: MaerPlaylistMerge.Snapshot) {
            self.snapshot = snapshot
            stores += 1
        }
        func start(onChange: @escaping @MainActor () -> Void) {}
        func stop() {}
        func refresh(by caller: String) async {}
    }

    private final class Device {
        let store: MaerPlaylists
        var runner: MaerPlaylistCloudSync!
        var upNext: [String] = []
        var enqueuedBefore: Set<String> = []
        /// Without `folds` the sync is built without the hook that folds.
        init(_ name: String, on carrier: RecordingCarrier, in folder: OwnFolder, settings: OwnDefaults, folds: Bool) {
            store = MaerPlaylists(database: folder.database("\(name).sqlite"), defaults: settings.defaults)
            runner = folds
                ? MaerPlaylistCloudSync(carrier: carrier, playlists: store, itemIdMap: { $0 }, deviceName: { name },
                                        identity: { nil }, idFormSettled: { true }, syncEnabled: { true },
                                        afterMerge: { [weak self] _ in self?.fold() })
                : MaerPlaylistCloudSync(carrier: carrier, playlists: store, itemIdMap: { $0 }, deviceName: { name },
                                        identity: { nil }, idFormSettled: { true }, syncEnabled: { true })
        }
        func fold() {
            store.foldPodcastLists(isHeard: { $0.hasSuffix(":heard") }, enqueue: { self.upNext += $0 },
                                   enqueuedBefore: &enqueuedBefore)
        }
    }

    /// A carrier and as many devices on it as asked for, each with rows and
    /// settings of its own, gone after `body`.
    private func withDevices(_ names: [String], folds: Bool = true,
                             _ body: (RecordingCarrier, [Device]) throws -> Void) throws {
        let folder = try OwnFolder()
        let settings = names.map { _ in OwnDefaults() }
        defer {
            folder.remove()
            settings.forEach { $0.remove() }
        }
        let carrier = RecordingCarrier()
        try body(carrier, zip(names, settings).map { Device($0, on: carrier, in: folder, settings: $1, folds: folds) })
    }

    @Test("a list of episodes from the carrier becomes a folder after the merge; both devices settle on it without a rescue copy and stop writing; Up Next once per device")
    func aMergedListFoldsAndSettles() throws {
        try withDevices(["Geraet-A", "Geraet-B", "Geraet-C"]) { carrier, devices in
            let a = devices[0], b = devices[1]

            let list = a.store.create(name: "Morgens")
            _ = a.store.add(itemId: "rss:f:e1", to: list.id)
            _ = a.store.add(itemId: "rss:g:e2:heard", to: list.id)
            a.runner.reconcile()
            #expect(carrier.snapshot.lists[list.id]?.itemIds == ["rss:f:e1", "rss:g:e2:heard"], "the precondition: the list of episodes travels")
            // B receives the list of episodes and folds it after the merge; A
            // folds its own at its next start.
            b.runner.reconcile()
            a.fold()
            for _ in 0..<3 {
                a.runner.reconcile()
                b.runner.reconcile()
            }
            let folder = ["show:f", "show:g"]
            #expect(a.store.playlist(id: list.id)?.itemIds == folder)
            #expect(b.store.playlist(id: list.id)?.itemIds == folder, "the list that came by the merge is a folder")
            #expect(carrier.snapshot.lists[list.id]?.itemIds == folder)
            #expect(a.store.playlists.filter(\.isRescue).isEmpty && b.store.playlists.filter(\.isRescue).isEmpty, "a rescue copy")
            #expect(a.upNext == ["rss:f:e1"] && b.upNext == ["rss:f:e1"], "Up Next once on each device, the unheard only")

            let settled = carrier.stores
            for _ in 0..<5 {
                a.runner.reconcile()
                b.runner.reconcile()
            }
            #expect(carrier.stores == settled, "the devices write the folder back and forth")
            #expect(a.upNext == ["rss:f:e1"] && b.upNext == ["rss:f:e1"])

            // A device that joins later never held the episodes: it gets the
            // folder and nothing in its Up Next.
            let c = devices[2]
            c.runner.reconcile()
            c.fold()
            #expect(c.store.playlist(id: list.id)?.itemIds == folder)
            #expect(c.upNext.isEmpty, "a device that never held the list fills its Up Next")
        }
    }

    /// Beside them a list without such a show, which becomes a folder.
    @Test("a list with one show in another folder, or with all of them, stays a list on both devices, at every start: no removal mark, nothing in Up Next")
    func aListWithAShowOfAnotherFolderStays() throws {
        try withDevices(["Geraet-A", "Geraet-B"]) { carrier, devices in
            let a = devices[0], b = devices[1]
            let folder = a.store.create(name: "Ordner", itemIds: ["show:f", "show:g"])
            let episodes = ["rss:f:e1", "rss:g:e2", "rss:f:e3:heard"]
            let list = a.store.create(name: "Morgens", itemIds: episodes)
            let mixedEpisodes = ["rss:f:e4", "rss:h:e5", "rss:h:e6:heard"]
            let partly = a.store.create(name: "Abends", itemIds: mixedEpisodes)
            let free = a.store.create(name: "Nachts", itemIds: ["rss:k:e7:heard"])
            a.runner.reconcile()
            for _ in 0..<3 {
                a.fold()
                a.runner.reconcile()
                b.runner.reconcile()
            }
            for store in [a.store, b.store] {
                #expect(store.playlist(id: list.id)?.itemIds == episodes, "the list became an empty folder")
                #expect(store.playlist(id: list.id)?.removed.isEmpty == true, "a removal mark for an episode that lands in no folder")
                #expect(store.playlist(id: folder.id)?.itemIds == ["show:f", "show:g"])
                #expect(store.playlist(id: partly.id)?.itemIds == mixedEpisodes, "episodes of a show in another folder left the list")
                #expect(store.playlist(id: partly.id)?.removed.isEmpty == true)
                #expect(store.playlist(id: free.id)?.itemIds == ["show:k"], "a list with no such show no longer becomes a folder")
            }
            #expect(carrier.snapshot.lists[list.id]?.itemIds == episodes)
            #expect(carrier.snapshot.lists[partly.id]?.itemIds == mixedEpisodes)
            #expect(a.upNext.isEmpty && b.upNext.isEmpty, "a list that stays sends nothing to Up Next")
        }
    }

    /// What an app writes that folds a list whose shows all stand in other
    /// folders: nothing left, a mark per episode at the clock, the clock kept.
    private static func emptiedByAnOlderApp(_ list: MaerPlaylistMerge.Entry) -> MaerPlaylistMerge.Entry {
        var emptied = list
        emptied.itemIds = []
        emptied.removed = Dictionary(uniqueKeysWithValues: list.itemIds.map { ($0, list.updatedAt) })
        emptied.added = [:]
        emptied.titles = [:]
        emptied.snapshots = [:]
        return emptied
    }

    @Test("a list an older app empties is kept as one copy on each device that held it, at every start; the copy does not travel and the devices stop writing")
    func anOlderAppLeavesACopy() throws {
        try withDevices(["Geraet-A", "Geraet-B"]) { carrier, devices in
            let a = devices[0], b = devices[1]
            _ = a.store.create(name: "Ordner", itemIds: ["show:f", "show:g"])
            let episodes = ["rss:f:e1", "rss:g:e2", "rss:f:e3:heard"]
            let list = a.store.create(name: "Morgens", itemIds: episodes)
            a.runner.reconcile()
            b.runner.reconcile()
            let held = try #require(carrier.snapshot.lists[list.id])
            #expect(held.itemIds == episodes, "the precondition: the full list travels")
            carrier.snapshot.lists[list.id] = Self.emptiedByAnOlderApp(held)
            var settled = 0
            for round in 0..<4 {
                for device in devices {
                    device.runner.reconcile()
                    device.fold()
                }
                if round == 1 { settled = carrier.stores }
            }
            #expect(carrier.stores == settled, "the devices write against each other")
            for device in devices {
                #expect(device.store.playlist(id: list.id)?.itemIds == [], "the older app would empty it again after every round")
                #expect(device.store.playlists.filter(\.isRescue).map(\.itemIds) == [episodes], "the episodes are gone, or came twice")
                #expect(device.upNext.isEmpty)
            }
            #expect(carrier.snapshot.lists.count == 2, "a copy travels")
        }
    }

    @Test("a list of such shows a person empties stays empty on both devices, without a copy")
    func aListEmptiedByHandStaysEmpty() throws {
        try withDevices(["Geraet-A", "Geraet-B"]) { _, devices in
            let a = devices[0], b = devices[1]
            _ = a.store.create(name: "Ordner", itemIds: ["show:f", "show:g"])
            let list = a.store.create(name: "Morgens", itemIds: ["rss:f:e1", "rss:g:e2"])
            a.runner.reconcile()
            b.runner.reconcile()
            for id in ["rss:f:e1", "rss:g:e2"] { b.store.remove(itemId: id, from: list.id) }
            for _ in 0..<3 {
                for device in [b, a] {
                    device.runner.reconcile()
                    device.fold()
                }
            }
            for device in devices {
                #expect(device.store.playlist(id: list.id)?.itemIds == [])
                #expect(device.store.playlists.filter(\.isRescue).isEmpty, "what a person removed came back")
            }
        }
    }

    @Test("a list of Audiobookshelf episodes and a mixed one stay as they are on both devices: no removal mark travels, nothing goes to Up Next")
    func episodesWithoutShowStayOnEveryDevice() throws {
        try withDevices(["Geraet-A", "Geraet-B"]) { carrier, devices in
            let a = devices[0], b = devices[1]
            let server = a.store.create(name: "Server")
            _ = a.store.add(itemId: "abspod:li_1:ep_1", to: server.id)
            _ = a.store.add(itemId: "abspod:li_1:ep_2", to: server.id)
            let mixed = a.store.create(name: "Gemischt")
            _ = a.store.add(itemId: "rss:f:e1", to: mixed.id)
            _ = a.store.add(itemId: "abspod:li_1:ep_3", to: mixed.id)
            a.runner.reconcile()
            a.fold()
            b.runner.reconcile()
            for _ in 0..<3 {
                a.runner.reconcile()
                b.runner.reconcile()
            }
            for store in [a.store, b.store] {
                #expect(store.playlist(id: server.id)?.itemIds == ["abspod:li_1:ep_1", "abspod:li_1:ep_2"])
                #expect(store.playlist(id: mixed.id)?.itemIds == ["rss:f:e1", "abspod:li_1:ep_3"])
                #expect(store.playlist(id: server.id)?.removed.isEmpty == true, "a removal mark for an episode that lands in no folder")
                #expect(store.playlist(id: mixed.id)?.removed.isEmpty == true, "a removal mark for an episode that lands in no folder")
            }
            #expect(carrier.snapshot.lists[server.id]?.itemIds == ["abspod:li_1:ep_1", "abspod:li_1:ep_2"])
            #expect(carrier.snapshot.lists[mixed.id]?.removed.isEmpty == true)
            #expect(a.upNext.isEmpty && b.upNext.isEmpty, "a list that stays sends nothing to Up Next")
        }
    }

    @Test("a sync without the hook leaves a list of episodes as it is: a witness's own store never folds")
    func withoutTheHookNothingFolds() throws {
        try withDevices(["Geraet-A", "Geraet-B"], folds: false) { _, devices in
            let a = devices[0], b = devices[1]
            let list = a.store.create(name: "Morgens")
            _ = a.store.add(itemId: "rss:f:e1", to: list.id)
            a.runner.reconcile()
            b.runner.reconcile()
            #expect(b.store.playlist(id: list.id)?.itemIds == ["rss:f:e1"])
        }
    }
}
#endif
