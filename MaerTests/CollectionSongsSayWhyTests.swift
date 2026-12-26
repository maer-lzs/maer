// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The long-press entries of a playlist and the start of a list never do
/// nothing without a word.
@MainActor
struct CollectionSongsSayWhyTests {
    private static func serverList(_ pool: ShufflePool) -> PlaylistCardSource {
        .server(MusicPlaylist(id: "p", itemId: "sub:playlist:p", name: "Mix", songCount: 2, duration: nil, changedAt: nil),
                serverPool: { _ in pool })
    }

    private static let songs = [InMemoryMusicServer.song("sub:song:1", "One"), InMemoryMusicServer.song("sub:song:2", "Two")]

    @Test("Play Next, Play Last and Add to Playlist of a server playlist say why no songs came", .ownStores, arguments: [true, false])
    func noSongsSayWhy(isOnline: Bool) async {
        let sentence = isOnline ? String(localized: "Couldn't load tracks") : String(localized: "Not available offline")
        let source = Self.serverList(.unavailable)
        let queue = PlayQueue(isPlayable: { _ in true })
        for next in [true, false] {
            let coordinator = CoordinatorRig.make(provider: MockProvider())
            await CollectionMenuItems.queueUp(source.shufflePool, next: next, in: queue, isOnline: isOnline, coordinator: coordinator)
            #expect(queue.ids.isEmpty)
            #expect(coordinator.loadError == sentence, "next=\(next) said \(coordinator.loadError ?? "nothing")")
        }
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        let added = await CollectionMenuItems.playlistEntries(source.shufflePool, isOnline: isOnline, coordinator: coordinator)
        #expect(added.ids.isEmpty)
        #expect(coordinator.loadError == sentence, "Add to Playlist said \(coordinator.loadError ?? "nothing")")
    }

    @Test("a server playlist without a song says that, not that its songs did not come", .ownStores)
    func anEmptyListSaysSo() async {
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        await CollectionMenuItems.queueUp(Self.serverList(.empty).shufflePool, next: true, in: PlayQueue(isPlayable: { _ in true }),
                                          isOnline: true, coordinator: coordinator)
        #expect(coordinator.loadError == String(localized: "No tracks"))
    }

    @Test("the songs of a server playlist go into the queue without counting the playlist as heard", .ownStores)
    func queueingIsNotHearing() async {
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        let queue = PlayQueue(isPlayable: { _ in true })
        await CollectionMenuItems.queueUp(Self.serverList(.songs(Self.songs)).shufflePool, next: false, in: queue,
                                          isOnline: true, coordinator: coordinator)
        #expect(queue.ids == ["sub:song:1", "sub:song:2"])
        #expect(coordinator.loadError == nil)
        #expect(PlaylistPlaysStore.moments().isEmpty)
    }

    @Test("songs that came keep their order, before the queue and behind it, and go to a playlist with their titles")
    func songsKeepTheirOrder() async {
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        let queue = PlayQueue(isPlayable: { _ in true })
        queue.playLast("sub:song:9")
        let pool: () async -> ShufflePool = { .songs(Self.songs) }
        await CollectionMenuItems.queueUp(pool, next: true, in: queue, isOnline: true, coordinator: coordinator)
        #expect(queue.ids == ["sub:song:1", "sub:song:2", "sub:song:9"])
        queue.clear()
        queue.playLast("sub:song:9")
        await CollectionMenuItems.queueUp(pool, next: false, in: queue, isOnline: true, coordinator: coordinator)
        #expect(queue.ids == ["sub:song:9", "sub:song:1", "sub:song:2"])
        let added = await CollectionMenuItems.playlistEntries(pool, isOnline: true, coordinator: coordinator)
        #expect(added.ids == ["sub:song:1", "sub:song:2"])
        #expect(added.titles == ["sub:song:1": "One", "sub:song:2": "Two"])
        #expect(coordinator.loadError == nil)
    }

    private static func ownList(_ itemIds: [String]) -> PlaylistCardSource {
        .device(MaerPlaylists.Playlist(id: "maerpl:\(UUID().uuidString)", name: "Abends", updatedAt: 1, itemIds: itemIds))
    }

    @Test("the start of an own list with nothing to play says so, a routine in its words", .ownStores)
    func aStartWithoutATitleSaysSo() async {
        let silent = [(["rule:newest:\(UUID().uuidString)"], String(localized: "This routine picks nothing right now.")),
                      ([String](), String(localized: "This playlist has nothing to play right now."))]
        for (itemIds, sentence) in silent {
            let coordinator = CoordinatorRig.make(provider: MockProvider())
            await Self.ownList(itemIds).open(coordinator)
            #expect(coordinator.loadError == sentence, "\(itemIds) said \(coordinator.loadError ?? "nothing")")
        }
    }

    /// A catalogue id plays from itself, without a server.
    @Test("the start of an own list that plays does not say that nothing plays", .ownStores)
    func aStartThatPlaysIsQuiet() async {
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        await Self.ownList(["jam:1"]).open(coordinator)
        #expect(coordinator.loadError != String(localized: "This playlist has nothing to play right now."))
        #expect(!PlaylistPlaysStore.moments().isEmpty, "the precondition: the list started")
    }
}
#endif
