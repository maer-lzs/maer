// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The index of imported local files as rows in `maer.sqlite`, one per
/// item: the rows are the truth, read newest first, and a deleted item
/// leaves its row. Every case runs over a database file and a directory of
/// its own.
@MainActor
struct LocalLibraryRowsTests {
    private struct Home {
        let directory: URL
        var database: MaerDatabase { MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path) }
        func store() -> LocalLibrary {
            LocalLibrary(database: database,
                         audioDir: directory.appendingPathComponent("LocalAudio", isDirectory: true))
        }
        func rows() throws -> [String: LocalLibrary.Entry] {
            guard let reader = try database.readerNow() else { return [:] }
            return try KeyedRowStore<LocalLibrary.Entry>.loadNow(table: .localLibrary, reader: reader).rows
        }
    }

    private func home() throws -> Home {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("locallib-rows-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return Home(directory: directory)
    }

    private func entry(_ n: Int, addedAt: Double) -> LocalLibrary.Entry {
        LocalLibrary.Entry(id: "local:item-\(n)", title: "Book \(n)", author: nil, duration: 100,
                           addedAt: addedAt, trackFiles: ["a.m4a"], chapters: [], hasCover: false)
    }

    @Test("the rows are read newest first; a deleted entry leaves its row")
    func theRowsReadNewestFirst() async throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home.directory) }
        let older = entry(1, addedAt: 1_000)
        let newer = entry(2, addedAt: 2_000)
        let rows = try await KeyedRowStore<LocalLibrary.Entry>(connection: try home.database.connection(), table: .localLibrary)
        _ = try await rows.replaceAll([older.id: older, newer.id: newer])

        let store = home.store()
        #expect(store.entries.map(\.id) == [newer.id, older.id], "newest first, whatever the rows' order")
        store.delete(id: older.id)
        await store.awaitPendingWrites()
        #expect(Set(try home.rows().keys) == [newer.id])
        let again = home.store()
        #expect(again.entries.map(\.id) == [newer.id])
        #expect(again.entries.first?.title == "Book 2")
    }

    // MARK: A file that cannot be copied is counted, not dropped

    @Test("a file that cannot be copied is counted instead of silently skipped")
    func aFailedCopyIsCounted() async throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home.directory) }
        let store = home.store()
        let good = home.directory.appendingPathComponent("01 good.mp3")
        try (Data([0xFF, 0xFB, 0x90, 0x64]) + Data(repeating: 0, count: 400)).write(to: good)
        // A source that is gone by the time the copy runs, the way a file
        // provider can take a picked file away.
        let gone = home.directory.appendingPathComponent("02 gone.mp3")
        let failed = await store.importFiles([good, gone])
        #expect(failed == 1, "gezaehlt: \(failed)")
        #expect(store.entries.count == 1 && store.entries.first?.trackFiles == ["01 good.mp3"],
                "what arrived becomes the entry")
    }

    @Test("if no file arrives, no entry and no empty folder arise")
    func nothingArrivedLeavesNothing() async throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home.directory) }
        let store = home.store()
        let missing = ["a.mp3", "b.m4b"].map { home.directory.appendingPathComponent($0) }
        let failed = await store.importFiles(missing)
        #expect(failed == 2)
        #expect(store.entries.isEmpty)
        let audio = home.directory.appendingPathComponent("LocalAudio", isDirectory: true)
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: audio.path)) ?? []
        #expect(folders.isEmpty, "no empty folder left behind: \(folders)")
    }

    @Test("the import page says how many files were not taken over, and nothing when all were")
    func theImportPageSaysHowManyFailed() {
        #expect(LocalFilesView.notTakenOverLine(0) == nil)
        #expect(LocalFilesView.notTakenOverLine(2) == String(localized: "Files not taken over: \(2)"))
        #expect(LocalFilesView.notTakenOverLine(2)?.contains("2") == true)
    }

    /// The picker offers every audio type; the app plays a list of endings.
    @Test("a chosen file whose type is not played counts as left behind, beside others and alone, with a line")
    func aFileOfAnotherTypeIsCounted() async throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home.directory) }
        let store = home.store()
        let good = home.directory.appendingPathComponent("01 good.mp3"), other = home.directory.appendingPathComponent("02 other.amr")
        for url in [good, other] { try TrackSample.audioBytes(400).write(to: url) }
        let since = Date()
        #expect(await store.importFiles([good, other]) == 1)
        #expect(store.entries.first?.trackFiles == ["01 good.mp3"])
        #expect(await store.importFiles([other]) == 1, "a file alone vanishes without a word")
        #expect(store.entries.count == 1)
        #expect(try AppLogLines.library(since: since, prefix: "LOCALLIB import leaves a file, its type is not played ext=amr").count >= 2)
        await store.awaitPendingWrites()
    }

    @Test("files of the same name from different folders all become tracks of the book")
    func filesOfOneNameStayApart() async throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home.directory) }
        let store = home.store()
        let chosen = try ["CD1", "CD2", "CD3"].map { disc in
            let folder = home.directory.appendingPathComponent(disc, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent("01.mp3")
            try (TrackSample.audioBytes(400) + Data(disc.utf8)).write(to: url)
            return url
        }
        #expect(await store.importFiles(chosen) == 0)
        let entry = try #require(store.entries.first)
        #expect(entry.trackFiles == ["01.mp3", "01 2.mp3", "01 3.mp3"], "\(entry.trackFiles)")
        let folder = home.directory.appendingPathComponent("LocalAudio/\(entry.id.dropFirst("local:".count))", isDirectory: true)
        let ends = try entry.trackFiles.map { String(decoding: try Data(contentsOf: folder.appendingPathComponent($0)).suffix(3), as: UTF8.self) }
        #expect(Set(ends) == ["CD1", "CD2", "CD3"], "one file took the place of another: \(ends)")
        await store.awaitPendingWrites()
    }
}
#endif
