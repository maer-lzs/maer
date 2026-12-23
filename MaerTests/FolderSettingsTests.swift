// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Each podcast folder carries three settings of its own (what its start
/// plays, whether its tile counts the new episodes, the order of its
/// shows), travelling as choices of that folder; the folders among
/// themselves follow one sort, on their page and in their row, travelling
/// as the books' sort does.
@MainActor
struct FolderSettingsTests {
    static func suite() -> (UserDefaults, String) {
        let name = "folder-settings-\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    // MARK: The settings of one folder

    @Test("a folder without settings plays as today, counts, and keeps its own order")
    func defaults() {
        let (defaults, name) = Self.suite()
        defer { UserDefaults().removePersistentDomain(forName: name) }
        let settings = PodcastFolderSettings.read(folderId: "F1", in: defaults)
        #expect(settings == PodcastFolderSettings(start: .newestPerShow, showsCount: true, order: .manual))
    }

    @Test("written settings read back, and a folder that goes takes its settings with it")
    func writeAndForget() {
        let (defaults, name) = Self.suite()
        defer { UserDefaults().removePersistentDomain(forName: name) }
        var noted: [String: Any?] = [:]
        let chosen = PodcastFolderSettings(start: .allUnheard, showsCount: false, order: .name)
        PodcastFolderSettings.write(chosen, folderId: "F1", in: defaults) { noted[$0] = $1 }
        #expect(PodcastFolderSettings.read(folderId: "F1", in: defaults) == chosen)
        #expect(Set(noted.keys) == Set(PodcastFolderSettings.keys(folderId: "F1")), "every setting is noted to travel")
        noted = [:]
        PodcastFolderSettings.forget(folderId: "F1", in: defaults) { noted[$0] = $1 }
        #expect(PodcastFolderSettings.keys(folderId: "F1").allSatisfy { defaults.object(forKey: $0) == nil })
        #expect(noted.count == 3 && noted.values.allSatisfy { $0 == nil }, "the removal travels as a clear")
    }

    @Test("the settings and the sort of the folders are choices that travel")
    func theyTravel() {
        for key in PodcastFolderSettings.keys(folderId: "F1") {
            let prefix = String(key.prefix(upTo: key.firstIndex(of: ".")!)) + "."
            #expect(UserChoiceCatalog.prefixes[prefix] == .travels, "\(prefix)")
        }
        #expect(UserChoiceCatalog.statics[AppStorageKeys.podcastFoldersSort] == .travels)
    }

    @Test("two devices: a setting chosen on one stands on the other, and a folder deleted on one clears it on the other")
    func twoDevices() {
        let cloud = CountingChoiceCloud()
        func device(_ now: Double) -> (UserChoiceCloudSync, UserDefaults, String) {
            let (defaults, name) = Self.suite()
            var clock = now
            return (UserChoiceCloudSync(defaults: defaults, cloud: cloud, syncEnabled: { true },
                                        now: { clock += 1; return clock }, idFormSettled: { true }), defaults, name)
        }
        let (a, aDefaults, aName) = device(10_000)
        let (b, bDefaults, bName) = device(20_000)
        defer {
            UserDefaults().removePersistentDomain(forName: aName)
            UserDefaults().removePersistentDomain(forName: bName)
        }
        let chosen = PodcastFolderSettings(start: .allUnheard, showsCount: false, order: .newestEpisode)
        PodcastFolderSettings.write(chosen, folderId: "F1", in: aDefaults) { a.noteScalar(key: $0, value: $1) }
        a.reconcile()
        b.reconcile()
        #expect(PodcastFolderSettings.read(folderId: "F1", in: bDefaults) == chosen)
        PodcastFolderSettings.forget(folderId: "F1", in: aDefaults) { a.noteScalar(key: $0, value: $1) }
        a.reconcile()
        b.reconcile()
        #expect(PodcastFolderSettings.keys(folderId: "F1").allSatisfy { bDefaults.object(forKey: $0) == nil },
                "the deleted folder's settings stay on the other device")
    }

    @Test("a folder that goes, here or by the merge of another device, takes its settings with it", .ownStores, arguments: [true, false])
    func goneFolderForgets(deletedHere: Bool) throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let lists = MaerPlaylists(database: folder.database())
        lists.routinesChanged = {}
        func entry(_ name: String) -> MaerPlaylistMerge.Entry {
            MaerPlaylistMerge.Entry(name: name, updatedAt: 1, itemIds: [PodcastFolder.entry(feedKey: name)])
        }
        lists.apply(merged: ["F1": entry("one"), "F2": entry("two")], rescued: [], tombstones: [:], rescueName: \.name)
        try #require(Set(lists.playlists.map(\.id)) == ["F1", "F2"])
        let chosen = PodcastFolderSettings(start: .allUnheard, showsCount: false, order: .name)
        for id in ["F1", "F2"] { PodcastFolderSettings.write(chosen, folderId: id) { _, _ in } }
        if deletedHere {
            lists.delete(playlistId: "F1")
        } else {
            lists.apply(merged: ["F2": entry("two")], rescued: [], tombstones: ["F1": 2], rescueName: \.name)
        }
        #expect(PodcastFolderSettings.keys(folderId: "F1").allSatisfy { AppStorageKeys.store.object(forKey: $0) == nil },
                "the settings of a folder that is gone stay")
        #expect(PodcastFolderSettings.read(folderId: "F2") == chosen, "a folder that stays keeps its settings")
    }

    // MARK: What the start plays

    static func episode(_ guid: String, _ day: Int, played: Bool = false, downloaded: Bool = true) -> RoutineRule.Episode {
        RoutineRule.Episode(guid: guid, pubDate: Double(day) * 86_400,
                            isPlayed: played, isStarted: false, isDownloaded: downloaded)
    }

    @Test("all unheard: every unheard episode of every show, oldest first; heard ones stay out; offline only what is downloaded")
    func allUnheard() {
        let shows = [
            [Self.episode("a1", 1), Self.episode("a2", 5, played: true), Self.episode("a3", 9)],
            [Self.episode("b1", 3), Self.episode("b2", 7, downloaded: false)],
            [Self.episode("c1", 2, played: true)],
        ]
        #expect(PodcastFolderPlay.allUnheard(shows, online: true) == ["a1", "b1", "b2", "a3"])
        #expect(PodcastFolderPlay.allUnheard(shows, online: false) == ["a1", "b1", "a3"])
        #expect(PodcastFolderPlay.allUnheard([], online: true).isEmpty)
    }

    @Test("the line under the folder's play says what its start plays")
    func startLine() {
        #expect(PodcastFolderPlay.line(for: .newestPerShow) == String(localized: "Plays the newest unheard episode of each show, by date."))
        #expect(PodcastFolderPlay.line(for: .allUnheard) == String(localized: "Plays every unheard episode, oldest first."))
    }

    // MARK: The order of the shows in a folder

    @Test("the shows of a folder: newest episode first, by name, or in the folder's own order")
    func showOrder() {
        let shows = [(key: "b", title: "Beta", newest: 100.0), (key: "a", title: "alpha", newest: 300.0),
                     (key: "c", title: "Gamma", newest: 200.0)]
        #expect(PodcastFolderOrder.sorted(shows, by: .manual, key: \.key, title: \.title, newest: \.newest).map(\.key) == ["b", "a", "c"])
        #expect(PodcastFolderOrder.sorted(shows, by: .newestEpisode, key: \.key, title: \.title, newest: \.newest).map(\.key) == ["a", "c", "b"])
        #expect(PodcastFolderOrder.sorted(shows, by: .name, key: \.key, title: \.title, newest: \.newest).map(\.key) == ["a", "b", "c"])
    }

    // MARK: The order of the folders

    @Test("the folders: recently updated first by default, by name, or most unplayed; ties by name")
    func folderSort() {
        let folders = [(id: "1", name: "Morgens", newest: 100.0, unplayed: 3),
                       (id: "2", name: "abends", newest: 300.0, unplayed: 1),
                       (id: "3", name: "Wochenende", newest: 200.0, unplayed: 3)]
        func ids(_ option: PodcastSortOption) -> [String] {
            PodcastFolderSort.sorted(folders, by: option, name: \.name, newest: \.newest, unplayed: \.unplayed).map(\.id)
        }
        #expect(ids(.zuletztAktualisiert) == ["2", "3", "1"])
        #expect(ids(.nameAZ) == ["2", "1", "3"])
        #expect(ids(.meisteUngespielte) == ["1", "3", "2"])
    }

    @Test("the row of the folders sorts by the newest and the unplayed episodes of the shows inside")
    func theRowSortsByItsShows() {
        func folder(_ name: String, _ shows: [String]) -> MaerPlaylists.Playlist {
            MaerPlaylists.Playlist(id: name, name: name, updatedAt: 0, itemIds: shows.map(PodcastFolder.entry(feedKey:)))
        }
        let folders = [folder("Morgens", ["a", "b"]), folder("Abends", ["c"]), folder("Leer", ["unknown"])]
        func names(_ option: PodcastSortOption) -> [String] {
            PodcastFolderRow.ordered(folders, by: option, newest: ["a": 1, "b": 9, "c": 5], unplayed: ["a": 2, "b": 2, "c": 3]).map(\.name)
        }
        #expect(names(.zuletztAktualisiert) == ["Morgens", "Abends", "Leer"], "the newest episode of any show inside counts")
        #expect(names(.meisteUngespielte) == ["Morgens", "Abends", "Leer"], "the unplayed episodes of all shows inside add up")
        #expect(names(.nameAZ) == ["Abends", "Leer", "Morgens"])
    }
}
#endif
