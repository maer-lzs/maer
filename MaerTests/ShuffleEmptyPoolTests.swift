// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A shuffle whose songs do not come (a music server that does not answer)
/// starts nothing and says so; the server's songs fail with a log line,
/// never a silent empty list.
@MainActor
struct ShuffleEmptyPoolTests {
    @Test("an empty pool says the album page's sentence, offline by the device's network")
    func anEmptyPoolSaysWhyByTheDevicesNetwork() async {
        let cases: [(ShufflePool, Bool, String)] = [
            (.unavailable, true, String(localized: "Couldn't load tracks")),
            (.unavailable, false, String(localized: "Not available offline")),
            (.empty, true, String(localized: "No tracks")),
            (.empty, false, String(localized: "No tracks")),
        ]
        for (pool, online, sentence) in cases {
            let coordinator = CoordinatorRig.make(provider: MockProvider())
            await ShufflePlayButton.start(pool: { pool }, isOnline: online, coordinator: coordinator)
            #expect(coordinator.loadError == sentence, "\(pool) online=\(online) said \(coordinator.loadError ?? "nothing")")
        }
        #expect(ShufflePlayButton.sentence(for: .unavailable, isOnline: false).1 == .network)
    }

    @Test("a swallowed failure does not mean empty: list in hand empty, fetch without songs did not arrive")
    func aSwallowedFailureIsNotEmpty() throws {
        if case .unavailable = ShufflePool.fetched([]) {} else { Issue.record("a fetch that gave nothing reads as empty") }
        if case .empty = ShufflePool.of([]) {} else { Issue.record("an empty list in hand is not empty") }
        if case .unavailable = ShufflePool.server([], failed: true) {} else { Issue.record("a failed server fetch is not unavailable") }
        if case .empty = ShufflePool.server([], failed: false) {} else { Issue.record("an empty server answer is not empty") }
        // A host the device cannot find while it has a network is a source
        // that did not answer, not offline: the device decides, not the code.
        let note = MusicSongsFailure.Note()
        MusicSongsFailure.$note.withValue(note) {
            MusicSongsFailure.log(itemId: "sub:al-witness", URLError(.cannotFindHost))
        }
        #expect(note.failed, "the failure of the fetch is not in its note")
        #expect(ShufflePlayButton.sentence(for: .server([], failed: true), isOnline: true).0
                == String(localized: "Couldn't load tracks"))
    }

    @Test("a music server's songs never fail silently: the pool says that they did not come")
    func serverSongsNeverFailSilently() async throws {
        let sub = try await SubsonicStand.start(["getAlbum": #""album": {"id": "a", "name": "A", "song": [{"id": "s1", "title": "One"}]}"#])
        let jf = try await JellyfinStand.start(["/Users/u/Items": #"{"Items": [{"Id": "s1", "Name": "One"}]}"#])
        defer { sub.stop(); jf.stop() }
        let sources: [(any MusicProvider, String, (Bool) -> Void)] = [
            (sub.provider, "sub:album:a", { sub.block("getAlbum", $0) }),
            (jf.provider, "jf:album:a", { jf.block("/Users/u/Items", $0) }),
        ]
        for (source, album, block) in sources {
            guard case .songs(let items, _) = await CollectionSongs.serverPool(album, from: source) else {
                Issue.record("\(album): the precondition, the songs came"); continue
            }
            #expect(items.count == 1)
            block(true)
            guard case .unavailable = await CollectionSongs.serverPool(album, from: source) else {
                Issue.record("\(album): a fetch that failed reads as an album without songs"); continue
            }
        }
    }

    /// Two songs as a download keeps them.
    static func kept(_ id: String) -> LibraryItemDetail {
        LibraryItemDetail(
            id: id,
            media: LibraryItemMedia(metadata: nil, duration: 2,
                                    chapters: (0..<2).map { ABSChapter(id: $0, start: Double($0), end: Double($0 + 1), title: "Song \($0)") },
                                    tracks: (0..<2).map {
                                        ABSAudioTrack(index: $0, startOffset: Double($0), duration: 1, contentUrl: "s\($0)", metadata: nil)
                                    }),
            userMediaProgress: nil)
    }

    @Test("a downloaded album or playlist whose server is silent gives the songs of its download; one the server answers for gives the server's",
          arguments: ["album", "playlist"])
    func aDownloadAnswersForASilentServer(_ kind: String) async throws {
        let sub = try await SubsonicStand.start([
            "getAlbum": #""album": {"id": "a", "name": "A", "song": [{"id": "new", "title": "New"}]}"#,
            "getPlaylist": #""playlist": {"id": "a", "name": "A", "entry": [{"id": "new", "title": "New"}]}"#])
        defer { sub.stop() }
        let id = "sub:\(kind):a"
        let there = await CollectionSongs.serverPool(id, from: sub.provider, stored: { Self.kept($0) })
        #expect(there.items.map(\.id) == ["sub:song:new"], "the server answered, and its download is played")
        sub.block(kind == "album" ? "getAlbum" : "getPlaylist", true)
        let silent = await CollectionSongs.serverPool(id, from: sub.provider, stored: { Self.kept($0) })
        #expect(silent.items.map(\.id) == ["sub:song:s0", "sub:song:s1"], "the songs on the device are not found")
        #expect(silent.items.map(\.title) == ["Song 0", "Song 1"])
        if case .unavailable = await CollectionSongs.serverPool(id, from: sub.provider, stored: { _ in nil }) {} else {
            Issue.record("without a download a silent server reads as something else")
        }
    }
}
#endif
