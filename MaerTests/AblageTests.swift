// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The seam's four promises: a later save wins, a reader never sees a
/// half-written file, an unreadable file is kept aside and never buried by
/// emptiness, and a failure throws instead of vanishing.
struct AblageTests {
    private nonisolated struct Doc: Codable, Equatable, Sendable { var items: [Int] }

    private func scratch() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ablage-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("A later write wins, even if twenty come at once; load sees the last one")
    func laterSaveWins() async throws {
        let dir = scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let ablage = Ablage(directory: dir)
        // All twenty are under way together, in this order. The earlier a
        // document, the larger it is: without the order per name a late
        // small one lands first and an early large one over it.
        let saves = (1...20).map { i in
            Task { try await ablage.save(Doc(items: Array(repeating: i, count: (21 - i) * 5_000)), name: "doc.json") }
        }
        for save in saves { try await save.value }
        let loaded = await ablage.load(Doc.self, name: "doc.json")
        #expect(loaded.value == Doc(items: Array(repeating: 20, count: 5_000)))
        // Nothing but the document remains: no temporary file left behind.
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(files == ["doc.json"])
    }

    @Test("If the file is missing, it is fresh; unreadable moves aside and blocks an empty write, not a real one")
    func corruptIsKeptAsideAndNeverBuriedByEmptiness() async throws {
        let dir = scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let ablage = Ablage(directory: dir)
        if case .fresh = await ablage.load(Doc.self, name: "doc.json") {} else { Issue.record("missing must read as fresh") }
        try "not json".write(to: dir.appendingPathComponent("doc.json"), atomically: true, encoding: .utf8)
        if case .corrupt = await ablage.load(Doc.self, name: "doc.json") {} else { Issue.record("unreadable must read as corrupt") }
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("doc.json.corrupt").path))
        // Emptiness over the corrupt file throws; the aside file stays.
        await #expect(throws: AblageError.blockedByCorruptFile(name: "doc.json")) {
            try await ablage.save(Doc(items: []), name: "doc.json", isEmpty: true)
        }
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("doc.json.corrupt").path))
        // The second read finds no file, and it is still not "none yet".
        if case .corrupt = await ablage.load(Doc.self, name: "doc.json") {} else { Issue.record("the second read after setting aside said fresh") }
        // A real state is a genuine recovery and passes; the block lifts.
        try await ablage.save(Doc(items: [1]), name: "doc.json")
        #expect(await ablage.load(Doc.self, name: "doc.json").value == Doc(items: [1]))
        try await ablage.save(Doc(items: []), name: "doc.json", isEmpty: true)
        #expect(await ablage.load(Doc.self, name: "doc.json").value == Doc(items: []))
    }

    @Test("unreadable stays unreadable across a restart, until a real write or a removal comes")
    func unreadableOutlivesARestart() async throws {
        let dir = scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        // Nothing aside: fresh, and an empty save stays allowed.
        let first = Ablage(directory: dir)
        if case .fresh = await first.load(Doc.self, name: "other.json") {} else { Issue.record("missing must read as fresh") }
        try await first.save(Doc(items: []), name: "other.json", isEmpty: true)
        try "not json".write(to: dir.appendingPathComponent("doc.json"), atomically: true, encoding: .utf8)
        if case .corrupt = await Ablage(directory: dir).load(Doc.self, name: "doc.json") {} else { Issue.record("unreadable must read as corrupt") }
        // A new process: a new seam on the same folder, nothing in memory.
        let restarted = Ablage(directory: dir)
        if case .corrupt = await restarted.load(Doc.self, name: "doc.json") {} else { Issue.record("after a restart the name read as none yet") }
        if case .corrupt = Ablage(directory: dir).loadNow(Doc.self, name: "doc.json") {} else { Issue.record("the init-time read said none yet") }
        await #expect(throws: AblageError.blockedByCorruptFile(name: "doc.json")) {
            try await restarted.save(Doc(items: []), name: "doc.json", isEmpty: true)
        }
        // A removal retires the sign and keeps the file for forensics.
        try await restarted.remove(name: "doc.json")
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("doc.json.corrupt.removed").path))
        if case .fresh = await Ablage(directory: dir).load(Doc.self, name: "doc.json") {} else { Issue.record("after a removal the name stayed unreadable") }
        // A real save after a restart is a recovery, as in one process.
        try "not json".write(to: dir.appendingPathComponent("doc.json"), atomically: true, encoding: .utf8)
        _ = await Ablage(directory: dir).load(Doc.self, name: "doc.json")
        let again = Ablage(directory: dir)
        try await again.save(Doc(items: [2]), name: "doc.json")
        #expect(await Ablage(directory: dir).load(Doc.self, name: "doc.json").value == Doc(items: [2]))
    }

    /// The synchronous removal and the lever that empties the catalog stocks
    /// retire the file aside as `remove` does: the name reads as none yet
    /// afterwards, not as unreadable for ever.
    @Test("removeNow and the clearing of the catalog stocks take the aside file along, the name reads as new afterwards")
    func theSynchronousRemovalsRetireTheFileAside() async throws {
        let dir = scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try "not json".write(to: dir.appendingPathComponent("grown.json"), atomically: true, encoding: .utf8)
        if case .corrupt = Ablage(directory: dir).loadNow(Doc.self, name: "grown.json") {} else { Issue.record("the precondition: unreadable") }
        Ablage(directory: dir).removeNow(name: "grown.json")
        if case .fresh = Ablage(directory: dir).loadNow(Doc.self, name: "grown.json") {} else { Issue.record("after removeNow the name stayed unreadable") }
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("grown.json.corrupt.removed").path),
                "the file aside was not kept for forensics")
        // The lever over a folder of stocks: a stock and its file aside.
        try "not json".write(to: dir.appendingPathComponent("librivox.json"), atomically: true, encoding: .utf8)
        if case .corrupt = Ablage(directory: dir).loadNow(CatalogStock.self, name: "librivox.json") {} else { Issue.record("the precondition: unreadable stock") }
        try "{}".write(to: dir.appendingPathComponent("archive.json"), atomically: true, encoding: .utf8)
        #expect(CatalogStockStore(folder: dir).clear() == 1, "the lever counts the stock files it removed")
        if case .fresh = Ablage(directory: dir).loadNow(CatalogStock.self, name: "librivox.json") {} else { Issue.record("after the lever the stock stayed unreadable") }
    }

    /// A file that is there and cannot be read is no fresh start: it reads
    /// as unreadable, the empty save is refused, and it stays untouched where
    /// it is. A folder in the file's place is unreadable too.
    @Test("an existing, unreadable file is never new: it stays in its place, the empty write is blocked")
    func aPresentUnreadableFileIsNeverFresh() async throws {
        let dir = scratch()
        let file = dir.appendingPathComponent("doc.json")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
            try? FileManager.default.removeItem(at: dir)
        }
        try JSONEncoder().encode(Doc(items: [1, 2, 3])).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        try #require((try? Data(contentsOf: file)) == nil, "the precondition: the file cannot be read here")
        let ablage = Ablage(directory: dir)
        if case .corrupt = await ablage.load(Doc.self, name: "doc.json") {} else { Issue.record("an unreadable file read as fresh") }
        await #expect(throws: AblageError.blockedByCorruptFile(name: "doc.json")) {
            try await ablage.save(Doc(items: []), name: "doc.json", isEmpty: true)
        }
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("doc.json.corrupt").path),
                "the unreadable file was moved, the passing cause would leave it aside for good")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        #expect(await Ablage(directory: dir).load(Doc.self, name: "doc.json").value == Doc(items: [1, 2, 3]),
                "once the cause passed, the file reads whole")
        // A folder in the file's place.
        let folder = dir.appendingPathComponent("dir.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if case .corrupt = Ablage(directory: dir).loadNow(Doc.self, name: "dir.json") {} else { Issue.record("a folder read as fresh") }
        let second = Ablage(directory: dir)
        _ = await second.load(Doc.self, name: "dir.json")
        await #expect(throws: AblageError.blockedByCorruptFile(name: "dir.json")) {
            try await second.save(Doc(items: []), name: "dir.json", isEmpty: true)
        }
        var isFolder: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder) && isFolder.boolValue,
                "the empty save replaced the folder")
    }

    /// Without a load before: a folder in the document's place is refused
    /// the empty save as the load would answer it, and stays.
    @Test("without a prior load the block stops the empty write over an existing, unreadable document")
    func theLockCoversAPresentUnreadableDocumentWithoutALoad() async throws {
        let dir = scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let folder = dir.appendingPathComponent("dir.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        await #expect(throws: AblageError.blockedByCorruptFile(name: "dir.json")) {
            try await Ablage(directory: dir).save(Doc(items: []), name: "dir.json", isEmpty: true)
        }
        var isFolder: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder) && isFolder.boolValue,
                "the empty save replaced the folder")
        // A document that reads and does not decode: the load would answer
        // `.corrupt` and keep it aside; the empty save leaves it whole.
        try "not json".write(to: dir.appendingPathComponent("doc.json"), atomically: true, encoding: .utf8)
        await #expect(throws: AblageError.blockedByCorruptFile(name: "doc.json")) {
            try await Ablage(directory: dir).save(Doc(items: []), name: "doc.json", isEmpty: true)
        }
        #expect(try String(contentsOf: dir.appendingPathComponent("doc.json"), encoding: .utf8) == "not json",
                "the empty save buried an undecodable document")
        // A readable document stays open to an empty save.
        try await Ablage(directory: dir).save(Doc(items: [5]), name: "ok.json")
        try await Ablage(directory: dir).save(Doc(items: []), name: "ok.json", isEmpty: true)
    }

    /// The lock reads the same sign as the load: a new instance that never
    /// loaded refuses the empty save over a file aside.
    @Test("the block reads the same sign as the load: without loading first the empty write over an aside file is blocked")
    func theLockReadsTheFileAsideWithoutALoad() async throws {
        let dir = scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        try "not json".write(to: dir.appendingPathComponent("doc.json.corrupt"), atomically: true, encoding: .utf8)
        await #expect(throws: AblageError.blockedByCorruptFile(name: "doc.json")) {
            try await Ablage(directory: dir).save(Doc(items: []), name: "doc.json", isEmpty: true)
        }
        // A real state still passes: a genuine recovery, and after it an
        // empty state is the store's own again, as the load reads it.
        try await Ablage(directory: dir).save(Doc(items: [4]), name: "doc.json")
        #expect(await Ablage(directory: dir).load(Doc.self, name: "doc.json").value == Doc(items: [4]))
        try await Ablage(directory: dir).save(Doc(items: []), name: "doc.json", isEmpty: true)
        #expect(await Ablage(directory: dir).load(Doc.self, name: "doc.json").value == Doc(items: []))
    }

    @Test("A write error throws and does not vanish")
    func writeFailureThrows() async throws {
        // A FILE where the store's directory should be: no temporary file
        // can be created, the save cannot land.
        let blocker = FileManager.default.temporaryDirectory.appendingPathComponent("ablage-blocker-\(UUID().uuidString)")
        try Data("x".utf8).write(to: blocker)
        defer { try? FileManager.default.removeItem(at: blocker) }
        let ablage = Ablage(directory: blocker)
        var threw = false
        do { try await ablage.save(Doc(items: [1]), name: "doc.json") } catch { threw = true }
        #expect(threw, "a save that cannot land must throw")
        // Remove is idempotent for a missing document.
        try await ablage.remove(name: "missing.json")
    }

    /// A document no load met yet and that does not read is set aside before
    /// a real save writes over it: the new state lands, the old bytes stay
    /// recoverable instead of being lost under it.
    @Test("a real save over an unread corrupt document sets it aside first")
    func aRealSaveSetsAnUnreadDocumentAside() async throws {
        let dir = scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        try "not json".write(to: dir.appendingPathComponent("doc.json"), atomically: true, encoding: .utf8)
        let ablage = Ablage(directory: dir)
        try await ablage.save(Doc(items: [7]), name: "doc.json")
        let aside = try? String(contentsOf: dir.appendingPathComponent("doc.json.corrupt"), encoding: .utf8)
        #expect(aside == "not json", "the unreadable document was lost under the new state")
        if case .loaded(let doc) = await ablage.load(Doc.self, name: "doc.json") {
            #expect(doc == Doc(items: [7]))
        } else {
            Issue.record("the new state did not land")
        }
    }
}
#endif
