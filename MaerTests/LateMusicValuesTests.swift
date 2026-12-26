// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A value of the start page's music rows that landed is replaced by no
/// later empty one: no answer keeps it, an older pass's late answer does
/// not replace a newer one, and the two halves of "Recently Played" keep
/// each other.
@MainActor
struct LateMusicValuesTests {
    private func items(_ ids: String...) -> [LibraryItem] {
        ids.map { LibraryItem(id: $0, media: nil, addedAt: nil) }
    }

    @Test("the rule: only an answer replaces, and never that of a newer pass")
    func theRule() {
        #expect(LandedValue.replaces(answered: true, pass: 1, landedPass: 0))
        #expect(LandedValue.replaces(answered: true, pass: 2, landedPass: 2), "the late answer of the same pass")
        #expect(!LandedValue.replaces(answered: false, pass: 3, landedPass: 1), "no answer replaced what landed")
        #expect(!LandedValue.replaces(answered: true, pass: 1, landedPass: 2), "an older pass replaced a newer one")
    }

    @Test("no answer leaves in place what has landed: shelf, newest and progress")
    func noAnswerKeepsWhatLanded() {
        let values = LateMusicValues()
        let first = values.beginPass()
        values.setShelf(items("a"), pass: first)
        values.setNewAlbums(items("n"), pass: first)
        values.setProgress(["a": BookProgress(fraction: 0.5, isFinished: false, lastUpdate: 1, currentTime: 10)], pass: first)
        let second = values.beginPass()
        values.setShelf(nil, pass: second)
        values.setNewAlbums(nil, pass: second)
        values.setProgress(nil, pass: second)
        #expect(values.recentAlbums.map(\.id) == ["a"], "a pass without an answer emptied the row")
        #expect(values.newAlbums.map(\.id) == ["n"], "a pass without an answer emptied the newest albums")
        #expect(values.progress.keys.sorted() == ["a"], "a pass without an answer emptied the progress")
    }

    /// The album was seen while the server answered; heard on here since,
    /// also before the next pass whose server says nothing.
    @Test("with the server silent an album heard on this device meanwhile keeps its newer place, and the one not heard its former one",
          .ownStores, arguments: ["sub", "jf"])
    func aSilentServerKeepsThePlaceOfThisDevice(prefix: String) async throws {
        let sub = try await SubsonicStand.start([
            "getAlbumList2": #""albumList2": {"album": [{"id": "a", "name": "A", "duration": 100}, {"id": "b", "name": "B", "duration": 100}]}"#])
        let jf = try await JellyfinStand.start([
            "/Users/u/Items": #"{"Items": [{"Id": "a", "Name": "A", "RunTimeTicks": 1000000000}, {"Id": "b", "Name": "B", "RunTimeTicks": 1000000000}]}"#])
        defer { sub.stop(); jf.stop() }
        let source: any MusicProvider = prefix == "sub" ? sub.provider : jf.provider
        let heard = "\(prefix):album:a", other = "\(prefix):album:b"
        let before = Date().timeIntervalSince1970 * 1000 - 60_000
        for id in [heard, other] { ListeningStore.record(id, position: 20, duration: 100, atMs: before) }
        _ = try await source.albumShelf(shelf: .recent, size: 12)
        let values = LateMusicValues()
        values.setProgress(try await values.stands(from: source), pass: values.beginPass())
        try #require(values.progress[heard]?.currentTime == 20, "the precondition: the album stands in the row")
        ListeningStore.record(heard, position: 70, duration: 100, atMs: before + 30_000)
        for endpoint in ["getBookmarks", "getPlaylists"] { sub.block(endpoint) }
        jf.block("/Users/u/Items")
        await #expect(throws: ProgressUnread.self, "the precondition: the server says nothing") { _ = try await source.fetchAllProgress() }
        values.setProgress(try await values.stands(from: source), pass: values.beginPass())
        #expect(values.progress[heard]?.currentTime == 70, "the row shows the place from before")
        #expect((values.progress[heard]?.lastUpdate ?? 0) > before, "the album is dated by its former listen")
        #expect(values.progress[other]?.currentTime == 20)
    }

    @Test("a real empty answer empties, a late answer of an older pass replaces no newer one")
    func anEmptyAnswerEmptiesAnOlderOneDoesNotReplace() {
        let values = LateMusicValues()
        let first = values.beginPass()
        let second = values.beginPass()
        values.setShelf(items("b"), pass: second)
        values.setShelf(items("a"), pass: first)
        #expect(values.recentAlbums.map(\.id) == ["b"], "the late answer of the older pass replaced the newer one")
        let third = values.beginPass()
        values.setShelf([], pass: third)
        #expect(values.recentAlbums.isEmpty, "a real empty answer did not empty the row")
    }

    @Test("Recently Played in two halves: a late shelf leaves the started albums in place and the other way round")
    func theTwoHalvesKeepEachOther() {
        let values = LateMusicValues()
        values.setStartedAlbums(items("s"), pass: values.beginPass())
        let pass = values.beginPass()
        values.setShelf(items("a", "s"), pass: pass)
        #expect(values.recentAlbums.map(\.id) == ["a", "s"], "the shelf dropped a started album or doubled it")
        values.addRecentAlbums(items("t"))
        #expect(values.recentAlbums.map(\.id) == ["a", "s", "t"])
        values.setShelf(items("c"), pass: values.beginPass())
        #expect(values.recentAlbums.map(\.id) == ["c", "s", "t"], "a later shelf dropped the started albums")
    }

    @Test("the started albums carry their pass: an older one that ends last does not reset them")
    func startedAlbumsCarryTheirPass() {
        let values = LateMusicValues()
        let first = values.beginPass(), second = values.beginPass()
        values.setStartedAlbums(items("new"), pass: second)
        values.setStartedAlbums(items("old"), pass: first)
        #expect(values.recentAlbums.map(\.id) == ["new"], "the older pass set the started albums back")
        // A later pass with nothing started empties the half: it is an answer.
        values.setStartedAlbums([], pass: values.beginPass())
        #expect(values.recentAlbums.isEmpty, "nothing started did not empty the half")
    }

}
#endif
