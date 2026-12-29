// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Combine
import Foundation
import Testing
@testable import Maer

/// A playlist of the music server joins Up Next as its songs, whichever
/// surface it is tapped on; every other title joins as itself.
@Suite(.ownStores) @MainActor
struct UpNextDoorTests {
    private static func songs(_ prefix: String, _ count: Int) -> [LibraryItem] {
        (0..<count).map { InMemoryMusicServer.song("\(prefix):song:\($0)", "Song \($0)") }
    }

    private static func queue(waiting: [String] = []) -> PlayQueue {
        let queue = PlayQueue(isPlayable: { _ in true })
        for id in waiting { queue.playLast(id) }
        return queue
    }

    @Test("a server playlist goes in as its songs, before the queue and behind it; an album and a playlist that lies there already stay one entry",
          arguments: ["sub", "jf"], [true, false])
    func aPlaylistGoesInAsSongs(_ prefix: String, next: Bool) async {
        let list = "\(prefix):playlist:p", old = "\(prefix):playlist:old", album = "\(prefix):album:a"
        let queue = Self.queue(waiting: [old, "book-1"])
        await UpNextDoor.add([list, album], next: next, in: queue, isOnline: true,
                             coordinator: CoordinatorRig.make(provider: MockProvider()),
                             server: { $0 == list ? .songs(Self.songs(prefix, 3)) : .empty })
        let put = ["\(prefix):song:0", "\(prefix):song:1", "\(prefix):song:2", album]
        #expect(queue.ids == (next ? put + [old, "book-1"] : [old, "book-1"] + put))
    }

    @Test("the tile of a heard playlist gives the queue its songs, the tile of an album the album")
    func theTileGivesTheSongs() async {
        let playlist = InMemoryMusicServer.song("sub:playlist:p", "Mix"), album = InMemoryMusicServer.song("sub:album:a", "Debut")
        let server: UpNextDoor.Songs = { _ in .songs(Self.songs("sub", 2)) }
        #expect(await UpNextDoor.pool(for: playlist, server: server).items.map(\.id) == ["sub:song:0", "sub:song:1"])
        #expect(await UpNextDoor.pool(for: album, server: server).items.map(\.id) == ["sub:album:a"])
    }

    @Test("a playlist whose songs do not come says so and leaves the queue; one that lies on the device gives the songs of its download",
          arguments: [false, true])
    func aSilentServer(downloaded: Bool) async {
        let queue = Self.queue(waiting: ["book-1"])
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        let detail = LibraryItemDetail(
            id: "sub:playlist:p",
            media: LibraryItemMedia(metadata: nil, duration: 2, chapters: nil, tracks: (0..<2).map {
                ABSAudioTrack(index: $0, startOffset: Double($0), duration: 1, contentUrl: "\($0)", metadata: nil)
            }),
            userMediaProgress: nil)
        let silent = InMemoryMusicServer()
        silent.refuses = [.songs]
        await UpNextDoor.add(["sub:playlist:p"], next: false, in: queue, isOnline: false, coordinator: coordinator,
                             server: { await CollectionSongs.serverPool($0, from: silent, stored: { _ in downloaded ? detail : nil }) })
        #expect(queue.ids == (downloaded ? ["book-1", "sub:song:0", "sub:song:1"] : ["book-1"]))
        #expect(coordinator.loadError == (downloaded ? nil : String(localized: "Not available offline")))
    }

    @Test("songs that come after their server was left do not join the queue, and nothing is said of an empty playlist; those of another server do")
    func aServerLeftMeanwhile() async {
        AppStorageKeys.subsonicServerURLValue = "https://one.example"
        AppStorageKeys.subsonicUsernameValue = "anna"
        let queue = Self.queue(waiting: ["book-1"])
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        await UpNextDoor.add(["sub:playlist:p", "jf:playlist:p"], next: false, in: queue, isOnline: true, coordinator: coordinator, server: { id in
            AppStorageKeys.subsonicServerURLValue = "https://two.example"
            return .songs(Self.songs(id.hasPrefix("sub") ? "sub" : "jf", 2))
        })
        #expect(queue.ids == ["book-1", "jf:song:0", "jf:song:1"], "the songs of the server left wait in the queue")
        #expect(coordinator.loadError == nil)
    }

    @Test("a playlist of thousands of songs changes the queue once, each song standing once", arguments: [true, false])
    func aLongListIsOneChange(next: Bool) async {
        let queue = Self.queue(waiting: ["book-1", "sub:song:7"])
        var changes = 0
        let watching = queue.objectWillChange.sink { changes += 1 }
        defer { watching.cancel() }
        let songs = Self.songs("sub", 5000)
        await UpNextDoor.add(["sub:playlist:p"], next: next, in: queue, isOnline: true,
                             coordinator: CoordinatorRig.make(provider: MockProvider()),
                             server: { _ in .songs(songs + songs.prefix(3)) })
        #expect(changes == 1, "the queue was written \(changes) times")
        let ids = songs.map(\.id)
        #expect(queue.ids == (next ? ids + ["book-1"] : ["book-1", "sub:song:7"] + ids.filter { $0 != "sub:song:7" }))
    }
}
#endif
