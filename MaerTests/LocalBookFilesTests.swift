// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A book of several imported files: it starts at the first, a chapter's
/// time lies in its own file, "Chapter 10" comes after "Chapter 2". A book
/// imported before the files had their lengths gets them once, and its
/// stand stays at the same second of the same file.
@MainActor
struct LocalBookFilesTests {
    private struct Home {
        let directory: URL
        let suite: String
        /// One object for the whole case: the stock of the stands is held
        /// per object.
        let defaults: UserDefaults
        var database: MaerDatabase { MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path) }
        var audioDir: URL { directory.appendingPathComponent("LocalAudio", isDirectory: true) }
        func library() -> LocalLibrary { LocalLibrary(database: database, audioDir: audioDir) }

        /// Files of silence, their lengths in seconds, in `folder`.
        func put(_ files: [String: Double], in folder: URL) throws -> [URL] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return try files.map { name, seconds in
                let url = folder.appendingPathComponent(name)
                try SilentAudio.wav(seconds: seconds).write(to: url)
                return url
            }
        }

        func seed(_ entry: LocalLibrary.Entry) async throws {
            let rows = try await KeyedRowStore<LocalLibrary.Entry>(connection: try database.connection(), table: .localLibrary)
            _ = try await rows.replaceAll([entry.id: entry])
        }

        func clear() {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private func home() throws -> Home {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("local-book-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let suite = "local-book-\(UUID().uuidString)"
        return Home(directory: directory, suite: suite, defaults: try #require(UserDefaults(suiteName: suite)))
    }

    private static let lengths: [String: Double] = ["Kapitel 1.wav": 2.0, "Kapitel 2.wav": 4.0, "Kapitel 10.wav": 6.0]
    /// The order the names had without counting.
    private static let oldOrder = ["Kapitel 1.wav", "Kapitel 10.wav", "Kapitel 2.wav"]
    private static let newOrder = ["Kapitel 1.wav", "Kapitel 2.wav", "Kapitel 10.wav"]

    /// The file a time of the book plays, and the time in it, by the rule of
    /// the player.
    private func place(_ time: Double, in detail: LibraryItemDetail) -> (file: String, offset: Double) {
        let tracks = ChapterModel.ordered(detail.media.tracks ?? [])
        let total = detail.media.duration ?? 0
        let index = TrackMath.trackIndex(for: time, tracks: tracks, bookDuration: total)
        guard tracks.indices.contains(index) else { return ("", -1) }
        let name = tracks[index].contentUrl.split(separator: "/").last.map(String.init) ?? ""
        return (name, time - TrackMath.trackStart(index: index, tracks: tracks, bookDuration: total))
    }

    @Test("an imported book of several files starts at the first, each chapter lies in its own file, and Kapitel 10 comes after Kapitel 2")
    func anImportedBookStartsAtItsFirstFile() async throws {
        let home = try home()
        defer { home.clear() }
        let chosen = try home.put(Self.lengths, in: home.directory.appendingPathComponent("picked", isDirectory: true))
        let library = home.library()
        #expect(await library.importFiles(chosen) == 0)
        let entry = try #require(library.entries.first)
        #expect(entry.trackFiles == Self.newOrder, "the files stand as \(entry.trackFiles)")
        let detail = try #require(library.itemDetail(id: entry.id))
        #expect(place(0, in: detail).file == "Kapitel 1.wav", "the book starts at \(place(0, in: detail).file)")
        let chapters = try #require(detail.media.chapters)
        #expect(chapters.map(\.title) == ["Kapitel 1", "Kapitel 2", "Kapitel 10"])
        for chapter in chapters {
            let there = place(chapter.start + 0.1, in: detail)
            #expect(there.file == chapter.title + ".wav" && abs(there.offset - 0.1) < 0.05,
                    "\(chapter.title) starts in \(there.file) at \(there.offset)")
        }
        await library.awaitPendingWrites()
    }

    @Test("a book imported before gets the lengths and the order of its files, and its stand stays at the same second of the same file, at its own moment, once")
    func anOldBookIsHealedWithItsStand() async throws {
        let home = try home()
        defer { home.clear() }
        _ = try home.put(Self.lengths, in: home.audioDir.appendingPathComponent("old", isDirectory: true))
        let id = "local:old"
        try await home.seed(LocalLibrary.Entry(id: id, title: "Old Book", author: "Somebody", duration: 12, addedAt: 5,
                                               trackFiles: Self.oldOrder, chapters: [], hasCover: false))
        // Every time fell into the last file, so second 3 was heard there.
        ListeningStore.store(id, entry: [3, 1_760_000_000_000, 12], in: home.defaults)

        let library = home.library()
        await library.settle(id: id, defaults: home.defaults)
        let entry = try #require(library.entries.first)
        #expect(entry.trackFiles == Self.newOrder)
        #expect(entry.title == "Old Book" && entry.author == "Somebody" && entry.addedAt == 5, "the entry stays the person's")
        #expect(entry.standMove == nil, "the note of the move stays behind")
        let detail = try #require(library.itemDetail(id: id))
        #expect(place(0, in: detail).file == "Kapitel 1.wav")
        let stand = try #require(ListeningStore.backup(id, in: home.defaults))
        let heard = place(stand[0], in: detail)
        #expect(heard.file == "Kapitel 2.wav" && abs(heard.offset - 3) < 0.05, "the stand is now \(heard)")
        #expect(Array(stand.dropFirst()) == [1_760_000_000_000, 12], "the moment of listening changed: \(stand)")

        // The next starts find a healed book and move nothing again.
        await library.awaitPendingWrites()
        for _ in 0..<2 {
            let again = home.library()
            #expect(again.entries.first?.trackDurations?.count == 3, "the lengths are not in the row")
            await again.settle(id: id, defaults: home.defaults)
            #expect(ListeningStore.backup(id, in: home.defaults) == stand, "a later start moved the stand again")
            await again.awaitPendingWrites()
        }
    }

    @Test("a start that ended before the stand moved moves it at the next one; a stand heard since stays")
    func theMoveIsFinishedOnce() async throws {
        let home = try home()
        defer { home.clear() }
        let id = "local:half"
        let entry = LocalLibrary.Entry(id: id, title: "Half", author: nil, duration: 12, addedAt: 5,
                                       trackFiles: Self.newOrder, chapters: [], hasCover: false,
                                       trackDurations: [2, 4, 6], standMove: .init(before: [3, 1000], after: [5, 1000]))
        try await home.seed(entry)
        ListeningStore.store(id, entry: [3, 1000], in: home.defaults)
        let library = home.library()
        await library.settle(id: id, defaults: home.defaults)
        #expect(ListeningStore.backup(id, in: home.defaults) == [5, 1000])
        #expect(library.entries.first?.standMove == nil)
        await library.awaitPendingWrites()

        try await home.seed(entry)
        ListeningStore.store(id, entry: [3, 2000], in: home.defaults)
        let later = home.library()
        await later.settle(id: id, defaults: home.defaults)
        #expect(ListeningStore.backup(id, in: home.defaults) == [3, 2000], "a stand of a later moment was moved")
        await later.awaitPendingWrites()
    }

    @Test("a book whose files cannot be read stays as it is, with its stand; a book of one file is left alone")
    func anUnreadableBookStays() async throws {
        let home = try home()
        defer { home.clear() }
        let id = "local:gone"
        let entry = LocalLibrary.Entry(id: id, title: "Gone", author: nil, duration: 12, addedAt: 5,
                                       trackFiles: Self.oldOrder, chapters: [], hasCover: false)
        try await home.seed(entry)
        ListeningStore.store(id, entry: [3, 1000], in: home.defaults)
        let library = home.library()
        await library.settle(id: id, defaults: home.defaults)
        #expect(library.entries == [entry])
        #expect(ListeningStore.backup(id, in: home.defaults) == [3, 1000])
    }

    @Test("a row written before the lengths existed still reads")
    func theOldRowReads() throws {
        let row = Data(#"{"id":"local:a","title":"A","duration":12,"addedAt":5,"trackFiles":["1.mp3","2.mp3"],"chapters":[],"hasCover":false}"#.utf8)
        let entry = try JSONDecoder().decode(LocalLibrary.Entry.self, from: row)
        #expect(entry.trackFiles == ["1.mp3", "2.mp3"] && entry.trackDurations == nil && entry.standMove == nil)
    }

    @Test("where a stand moves: the second of the last file, a time past it by the old order, the end and a played mark stay")
    func whereAStandMoves() {
        func moved(_ position: Double) -> Double {
            LocalLibrary.movedStand(position, from: ["1", "10", "2"], to: ["1", "2", "10"], durations: [200, 400, 600])
        }
        #expect(moved(0) == 0)
        #expect(moved(300) == 500, "second 300 of file 2")
        #expect(moved(700) == 1100, "past file 2: second 500 of file 10, by the old order")
        #expect(moved(1200) == 1200, "the end")
        #expect(moved(ProgressMark.playedSentinel) == ProgressMark.playedSentinel)
        // The order was right, only the lengths were missing.
        #expect(LocalLibrary.movedStand(50, from: ["a", "b"], to: ["a", "b"], durations: [100, 100]) == 150)
    }

    @Test("the source asks for the lengths before it hands out a book, and at the start", .needsTheSources)
    func theSourceAsksFirst() throws {
        let provider = try FetchAnswerTests.squeezedSource("Sources/Providers/LocalProvider.swift")
        let settled = try #require(provider.range(of: "await library.settle(id: itemId, defaults: stands)"))
        let handed = try #require(provider.range(of: "library.itemDetail(id: itemId)"))
        #expect(settled.lowerBound < handed.lowerBound)
        #expect(provider.contains("Task { @MainActor in await provider.library.settleAll(defaults: provider.stands) }"))
    }
}
#endif
