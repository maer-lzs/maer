// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Data the app can fetch again stays out of backups, marked on its
/// directory through ONE function: downloads, kept covers, catalogue stocks.
struct BackupExclusionTests {
    @Test("a marked store carries the mark on the disk, another one does not")
    func aMarkedDirectoryCarriesTheMark() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("backup-\(UUID().uuidString)", isDirectory: true)
        let marked = root.appendingPathComponent("marked", isDirectory: true)
        let plain = root.appendingPathComponent("plain", isDirectory: true)
        for dir in [marked, plain] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(!BackupExclusion.isMarked(marked), "a fresh directory is marked already, the case measures nothing")
        #expect(BackupExclusion.mark(marked, label: "witness"))
        #expect(BackupExclusion.isMarked(marked))
        #expect(!BackupExclusion.isMarked(plain))
        #expect(!BackupExclusion.mark(root.appendingPathComponent("missing", isDirectory: true), label: "witness"),
                "a directory that is not there cannot be marked, and the answer says so")
    }

    @Test("the catalog stock lies outside the backup after writing")
    func theCatalogStockStaysOutOfBackups() throws {
        let surface = "backuptest-\(UUID().uuidString)"
        let stock = CatalogStock(surface: surface, takenAt: 1, entries: [
            CatalogStockEntry(id: "a", title: "a", creator: nil, subjects: ["fiction"],
                              downloads: 1, licenseurl: nil, year: nil)])
        let own = try OwnFolder()
        defer { own.remove() }
        let store = CatalogStockStore(folder: own.url)
        try #require(!BackupExclusion.isMarked(own.url), "the folder is marked before the write, the case measures nothing")
        #expect(store.save(stock))
        #expect(store.load(surface: surface)?.entries == stock.entries, "the precondition: the stock lies in the folder asked")
        #expect(BackupExclusion.isMarked(own.url), "the stock was written into a directory that goes into backups")
    }
}
#endif
