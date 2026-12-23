// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A music shuffle plays its drawn albums as songs, as the album page
/// does, from one answer per album.
@MainActor
struct CatalogShuffleSongsTests {
    private func item(_ id: String) -> LibraryItem { LibraryItem(id: id, media: nil, addedAt: nil) }
    private func songs(_ album: String, _ count: Int) -> [LibraryItem] {
        (0..<count).map { item(CatalogSongID.make(album: album, index: $0)) }
    }

    @Test("A drawn album becomes its songs, a title with one song stays a song")
    func anAlbumBecomesItsSongs() async {
        var asked: [String] = []
        let counts = ["lva:a": 3, "lva:one": 1]
        let built: CatalogShuffleSongs.AlbumSongs = { album in
            asked.append(album)
            return self.songs(album, counts[album] ?? 0)
        }
        let album = await CatalogShuffleSongs.songs(of: item("lva:a"), albumSongs: built)
        #expect(album.map(\.id) == ["lva:a#0", "lva:a#1", "lva:a#2"])
        #expect(asked == ["lva:a"], "one question for the album, none per song")
        let single = await CatalogShuffleSongs.songs(of: item("lva:one"), albumSongs: built)
        #expect(single.map(\.id) == ["lva:one"], "a title of one track stays the title")
        let unanswered = await CatalogShuffleSongs.songs(of: item("lva:gone"), albumSongs: built)
        #expect(unanswered.map(\.id) == ["lva:gone"], "without an answer the title stays itself")
    }

    @Test("A cancelled caller gets nothing, not even the title")
    func aCancelledCallerGetsNothing() async {
        let task = Task { @MainActor in
            await CatalogShuffleSongs.songs(of: self.item("lva:called-off")) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
                return []
            }
        }
        #expect(await task.value.isEmpty, "a cancelled start would play the title")
    }

    @Test("The shuffle starts the songs of the first album, the rest become songs in place")
    func theDrawStartsSongsAndExpandsTheRest() async {
        let context = PlaybackContext()
        var played: [String] = []
        var asked: [String] = []
        let counts = ["lva:a": 3, "lva:b": 1, "lva:c": 2]
        await CatalogShuffleSongs.start([item("lva:a"), item("lva:b"), item("lva:c")], context: context,
                                        play: { items in
                                            played = items.map(\.id)
                                            context.replace(ids: items.dropFirst().map(\.id), source: "Netlabels")
                                        },
                                        songs: { title in
                                            asked.append(title.id)
                                            let n = counts[title.id] ?? 1
                                            return n > 1 ? self.songs(title.id, n) : [title]
                                        })
        #expect(played == ["lva:a#0", "lva:a#1", "lva:a#2", "lva:b", "lva:c"], "the first album plays song by song")
        #expect(context.ids == ["lva:a#1", "lva:a#2", "lva:b", "lva:c#0", "lva:c#1"],
                "Up Next and the skips step song by song, as from the album page")
        #expect(asked == ["lva:a", "lva:b", "lva:c"], "one question per drawn title")
        #expect(context.sourceTitle == "Netlabels")
    }

    @Test("A new start in the middle of the shuffle: the remaining titles are no longer asked")
    func aNewStartEndsTheExpansion() async {
        let context = PlaybackContext()
        var asked: [String] = []
        await CatalogShuffleSongs.start([item("lva:a"), item("lva:b"), item("lva:c")], context: context,
                                        play: { items in context.replace(ids: items.dropFirst().map(\.id), source: "x") },
                                        songs: { title in
                                            asked.append(title.id)
                                            if title.id == "lva:b" { context.replace(ids: ["abs-book"], source: "Book") }
                                            return self.songs(title.id, 2)
                                        })
        #expect(context.ids == ["abs-book"], "the new start keeps its context")
        #expect(asked == ["lva:a", "lva:b"], "the title that left is not asked")
    }

    @Test("An entry of the context becomes its parts in place")
    func contextExpandsAnEntryInPlace() {
        let context = PlaybackContext()
        context.replace(ids: ["lva:x", "lva:b", "lva:y"], source: "s")
        #expect(context.expand("lva:b", into: ["lva:b#0", "lva:b#1"]))
        #expect(context.ids == ["lva:x", "lva:b#0", "lva:b#1", "lva:y"])
        #expect(!context.expand("lva:gone", into: ["lva:gone#0"]), "an entry that left stays gone")
        #expect(context.expand("lva:x", into: []), "no parts: the entry stays itself")
        #expect(context.ids == ["lva:x", "lva:b#0", "lva:b#1", "lva:y"])
    }

    @Test("random on a music area starts the songs of the drawn albums under the name of the area")
    func theAreaShuffleStartsSongs() async {
        let context = PlaybackContext()
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        var draws: [(query: String, rows: Int, page: Int)] = []
        var started: [(ids: [String], title: String)] = []
        var ends = CatalogShuffle.Ends()
        ends.context = context
        ends.archive = { query, rows, page in
            draws.append((query, rows, page))
            return [CatalogLoaderWitness.doc(), CatalogLoaderWitness.doc()]
        }
        ends.albumSongs = { self.songs($0, 2) }
        ends.play = { items, title, _ in
            started.append((items.map(\.id), title))
            context.replace(ids: items.dropFirst().map(\.id), source: title)
        }
        let area = ArchiveMusicCatalog.netlabels
        await CatalogShuffle.play(area: area, coordinator: coordinator, ends: ends)
        #expect(draws.count == 1 && draws.first?.query == area.query && draws.first?.rows == CatalogShuffle.batch)
        #expect(started.count == 1 && started.first?.title == area.title)
        let first = started.first?.ids ?? []
        #expect(first.count == 3, "two songs of the first album, then the second album: \(first)")
        #expect(first.prefix(2).map { $0.hasSuffix("#0") || $0.hasSuffix("#1") } == [true, true], "the album started as one title")
        #expect(context.ids.count == 3 && context.ids.allSatisfy { $0.contains("#") }, "Up Next holds an album: \(context.ids)")
        #expect(coordinator.loadError == nil)
    }

    @Test("a Jamendo track is a song already: the draw starts the tracks and asks for no album")
    func theJamendoDrawStartsItsTracks() async {
        var albums: [String] = []
        var started: [[String]] = []
        var ends = CatalogShuffle.Ends()
        ends.heldTracks = { _ in nil }
        ends.jamendo = { _, _, _ in [CatalogLoaderWitness.track(), CatalogLoaderWitness.track()] }
        ends.albumSongs = { albums.append($0); return self.songs($0, 2) }
        ends.play = { items, _, _ in started.append(items.map(\.id)) }
        await CatalogShuffle.drawJamendo(tags: [], coordinator: CoordinatorRig.make(provider: MockProvider()), ends: ends)
        #expect(started.count == 1 && started.first?.count == 2)
        #expect(started.first?.allSatisfy { $0.hasPrefix(FreeCatalog.jamendoPrefix) && !$0.contains("#") } == true)
        #expect(albums.isEmpty, "a track was asked for the songs of an album")
    }

    @Test("a Jamendo draw stays within the tracks its query holds; without a named number as before")
    func theJamendoDrawStaysInsideItsStock() {
        #expect(CatalogShuffle.offsetRange(remembered: 100) == 0..<100, "a tag of 100 tracks drew behind its end")
        #expect(CatalogShuffle.offsetRange(remembered: nil) == 0..<600)
        #expect(CatalogShuffle.offsetRange(remembered: 0) == 0..<600)
    }

    @Test("the Jamendo draw begins inside the tracks its own query holds")
    func theJamendoDrawAsksTheRule() async {
        var held: [[String]] = []
        var offsets: [Int] = []
        var ends = CatalogShuffle.Ends()
        ends.heldTracks = { held.append($0); return 1 }
        ends.jamendo = { _, _, offset in offsets.append(offset); return [] }
        let coordinator = CoordinatorRig.make(provider: MockProvider())
        for _ in 0..<20 { await CatalogShuffle.drawJamendo(tags: ["rare"], coordinator: coordinator, ends: ends) }
        #expect(offsets == Array(repeating: 0, count: 20), "a tag of one track is drawn behind its end: \(offsets)")
        #expect(held == Array(repeating: ["rare"], count: 20), "the number of another query cut the draw")
    }

    // MARK: - What the app hands in by itself

    /// Where the app's own ends ask the network, a fence over the tree
    /// holds them (`CatalogClientFenceTests`).
    @Test("by itself a draw takes the number its query last named and the app's context", .ownStores)
    func theAppsEndsRememberTheNumber() {
        Artwork.Memo.remember(JamendoClient.fullCountKey(tags: ["rare"], filter: .none), value: "1", until: nil)
        let ends = CatalogShuffle.Ends()
        #expect(ends.heldTracks(["rare"]) == 1, "a rare tag is drawn behind its end")
        #expect(ends.heldTracks(["other"]) == nil, "the number of another query")
        #expect(ends.context === PlaybackContext.shared)
    }

    @Test("by itself a draw starts at the player: the first title opens, the rest follow under the name of the area", .ownStores)
    func theAppsEndsStartAtThePlayer() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("draw-\(UUID().uuidString).wav")
        try SilentAudio.wav(seconds: 60).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let source = OrdersWaitForProgressTests.DeadOrAliveProvider(file: file)
        let coordinator = CoordinatorRig.make(provider: source)
        coordinator.route = { _ in source }
        coordinator.known = { item($0) }
        defer { coordinator.viewModel?.stop() }
        await Reachability.$assumed.withValue(true) {
            await CatalogShuffle.Ends().play([item("draw-a"), item("draw-b")], "Area", coordinator)
        }
        #expect(coordinator.activeItem?.id == "draw-a", "the draw opened nothing")
        #expect(coordinator.context.ids == ["draw-b"], "Up Next holds \(coordinator.context.ids)")
        #expect(coordinator.context.sourceTitle == "Area")
    }
}
#endif
