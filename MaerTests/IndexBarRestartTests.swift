// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The bar of the index (`laden` false) lives on the device and outlasts a
/// restart: an answer of archive.org before the first read of the index
/// keeps no barred title. A document that does not read, one of another
/// form, or none at all is no empty one: until the index is read in this run no licence
/// of archive.org counts. Then the index's set holds and is written anew.
@MainActor
@Suite(.serialized)
struct IndexBarRestartTests {
    let licence = "http://creativecommons.org/licenses/by/3.0/"

    /// A home whose bar document reads empty, the case of a device whose
    /// bars were written; `withBars` false leaves it without a document.
    private func home(withBars: Bool = true) throws -> (Ablage, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("index-bars-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if withBars {
            try Data("[]".utf8).write(to: directory.appendingPathComponent(FreeCatalogProvider.barsDocument))
        }
        return (Ablage(directory: directory), directory)
    }

    /// A row of the index for `identifier`, barred or not.
    private func indexRow(_ provider: FreeCatalogProvider, _ identifier: String, load: Bool) throws -> LibraryItem {
        let entry = try #require(CatalogIndexShelf.entry(CatalogIndexShelfTests.json(
            "lva:\(identifier)", step: 1, licence: licence, extra: ["laden": load])))
        return try #require(provider.remember(popular: CatalogIndexShelf.doc(entry, source: "schellack")))
    }

    /// The same title as archive.org answers it: a licence, nothing on `laden`.
    private func fromArchive(_ provider: FreeCatalogProvider, _ identifier: String) -> LibraryItem? {
        provider.remember(popular: ArchivePopularDoc(identifier: identifier, title: nil, creator: nil, downloads: nil,
                                                     runtime: nil, licenseurl: licence, year: nil, subject: nil))
    }

    private func id(_ identifier: String) -> String { FreeCatalog.archivePrefix + identifier }

    @Test("a bar of the index outlasts a restart")
    func theBarOutlastsARestart() async throws {
        let (ablage, directory) = try home()
        defer { try? FileManager.default.removeItem(at: directory) }
        let before = FreeCatalogProvider(ablage: ablage)
        _ = try indexRow(before, "bar-a", load: false)
        await before.awaitPendingSave()
        let after = FreeCatalogProvider(ablage: ablage)
        _ = fromArchive(after, "bar-a")
        #expect(!after.mayKeep(itemId: id("bar-a")), "after a restart a licence of archive.org lifted the bar")
    }

    @Test("a lifted bar stays lifted after a restart")
    func theLiftOutlastsARestart() async throws {
        let (ablage, directory) = try home()
        defer { try? FileManager.default.removeItem(at: directory) }
        let before = FreeCatalogProvider(ablage: ablage)
        _ = try indexRow(before, "bar-b", load: false)
        _ = try indexRow(before, "bar-b", load: true)
        await before.awaitPendingSave()
        let after = FreeCatalogProvider(ablage: ablage)
        _ = fromArchive(after, "bar-b")
        #expect(after.mayKeep(itemId: id("bar-b")), "the lifted bar came back after a restart")
        #expect(after.barSaves == 0)
        // The bar and its lift came in one turn: one write carries both.
        #expect(before.barSaves == 1)
    }

    @Test("the bars are written once per change")
    func aBarIsWrittenOnceAChange() throws {
        let (ablage, directory) = try home()
        defer { try? FileManager.default.removeItem(at: directory) }
        let provider = FreeCatalogProvider(ablage: ablage)
        _ = try indexRow(provider, "bar-c", load: false)
        _ = try indexRow(provider, "bar-c", load: false)
        _ = fromArchive(provider, "bar-c")
        #expect(provider.barSaves == 1, "a bar that did not change was written again: \(provider.barSaves)")
    }

    @Test("a document that does not read is not written over before the index is read")
    func anUnreadBarDocumentKeepsItsPlace() async throws {
        let (ablage, directory) = try home()
        defer { try? FileManager.default.removeItem(at: directory) }
        let document = directory.appendingPathComponent(FreeCatalogProvider.barsDocument)
        let held = Data("[\"\(id("old"))\"]".utf8)
        try held.write(to: document)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: document.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: document.path) }
        let provider = FreeCatalogProvider(ablage: ablage)
        _ = fromArchive(provider, "other")
        await provider.awaitPendingSave()
        #expect(provider.barSaves == 0, "the unread document was written over before the index was read")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: document.path)
        #expect(try Data(contentsOf: document) == held)
    }

    @Test("a document that does not read holds every archive.org title until the index is read")
    func anUnreadBarDocumentHoldsUntilTheIndex() async throws {
        let (ablage, directory) = try home()
        defer { try? FileManager.default.removeItem(at: directory) }
        let document = directory.appendingPathComponent(FreeCatalogProvider.barsDocument)
        try Data("[]".utf8).write(to: document)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: document.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: document.path) }
        let provider = FreeCatalogProvider(ablage: ablage)
        _ = fromArchive(provider, "held-a")
        #expect(!provider.mayKeep(itemId: id("held-a")), "an unread bar document counted as empty")
        _ = try indexRow(provider, "held-a", load: true)
        #expect(provider.mayKeep(itemId: id("held-a")), "the index read in this run did not end the caution")
        for source in IndexBarSourceTests.sources { provider.indexAnswered(source: source) }
        await provider.awaitPendingSave()
        #expect((try? Data(contentsOf: document)) != nil, "the bars were not written anew in a readable form")
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent(FreeCatalogProvider.keptDocument).path),
                "the kept titles were touched")
    }

    @Test("a document of another form holds every archive.org title until the index is read, then is written anew")
    func aBarDocumentOfAnotherFormHoldsUntilTheIndex() async throws {
        let (ablage, directory) = try home()
        defer { try? FileManager.default.removeItem(at: directory) }
        let document = directory.appendingPathComponent(FreeCatalogProvider.barsDocument)
        try Data("{\"form\": 2, \"bars\": {}}".utf8).write(to: document)
        let provider = FreeCatalogProvider(ablage: ablage)
        _ = fromArchive(provider, "held-b")
        #expect(!provider.mayKeep(itemId: id("held-b")), "a bar document of another form counted as empty")
        _ = try indexRow(provider, "held-b", load: false)
        _ = try indexRow(provider, "free-b", load: true)
        for source in IndexBarSourceTests.sources { provider.indexAnswered(source: source) }
        await provider.awaitPendingSave()
        #expect(provider.mayKeep(itemId: id("free-b")))
        #expect(!provider.mayKeep(itemId: id("held-b")))
        let written = try JSONDecoder().decode(FreeCatalogProvider.BarsDocument.self, from: Data(contentsOf: document)).bars
        #expect(written == [id("held-b")], "the document was not written anew in this build's form: \(written)")
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent(FreeCatalogProvider.keptDocument).path),
                "the kept titles were touched")
    }

    /// The same title as archive.org answers it, in `collection`.
    private func fromArchive(_ provider: FreeCatalogProvider, _ identifier: String, collection: String) {
        _ = provider.remember(popular: ArchivePopularDoc(identifier: identifier, title: nil, creator: nil, downloads: nil,
                                                         runtime: nil, licenseurl: licence, year: nil, subject: nil,
                                                         collection: ArchiveStringList([collection])))
    }

    @Test("no bar document holds every archive.org title until its source answered, then the bars are written")
    func aMissingBarDocumentHoldsUntilTheIndex() async throws {
        let (ablage, directory) = try home(withBars: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let provider = FreeCatalogProvider(ablage: ablage)
        fromArchive(provider, "otr-m", collection: "oldtimeradio")
        #expect(!provider.mayKeep(itemId: id("otr-m")), "no bar document counted as an empty one")
        _ = try indexRow(provider, "gb-m", load: true)
        fromArchive(provider, "otr-m", collection: "oldtimeradio")
        #expect(!provider.mayKeep(itemId: id("otr-m")), "the answer of another source ended the caution")
        for source in IndexBarSourceTests.sources { provider.indexAnswered(source: source) }
        await provider.awaitPendingSave()
        let document = directory.appendingPathComponent(FreeCatalogProvider.barsDocument)
        let written = try? JSONDecoder().decode(FreeCatalogProvider.BarsDocument.self, from: Data(contentsOf: document)).bars
        #expect(written == [], "after every source answered no readable bar document stands: \(String(describing: written))")
    }

    @Test("a first write of the bars that failed holds at the next start")
    func aFailedFirstWriteHoldsAtTheNextStart() async throws {
        let (ablage, directory) = try home(withBars: false)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
            try? FileManager.default.removeItem(at: directory)
        }
        let first = FreeCatalogProvider(ablage: ablage)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
        for source in IndexBarSourceTests.sources { first.indexAnswered(source: source) }
        await first.awaitPendingSave()
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
        #expect(first.barSaves == 1, "the bars were not tried after every source answered: \(first.barSaves)")
        let document = directory.appendingPathComponent(FreeCatalogProvider.barsDocument)
        try #require(!FileManager.default.fileExists(atPath: document.path), "the write did not fail")
        let next = FreeCatalogProvider(ablage: ablage)
        fromArchive(next, "otr-f", collection: "oldtimeradio")
        #expect(!next.mayKeep(itemId: id("otr-f")), "the next start held nothing after the failed write")
    }

    @Test("a start without a bar document says it holds, as a line of state", .needsTheSources)
    func aMissingBarDocumentSaysItHolds() throws {
        let source = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Providers/FreeCatalogProvider.swift"))
        let read = source.components(separatedBy: "name: Self.barsDocument) {").dropFirst().first ?? ""
        let fresh = read.components(separatedBy: "case .fresh").dropFirst().first?
            .components(separatedBy: "case .corrupt").first ?? ""
        #expect(fresh.contains("CATALOG index bars held: no document"), "a start without a bar document holds silently")
        #expect(!fresh.contains("Logger.library.error"), "a missing bar document is state, not a failure")
    }

    @Test("a bar document that reads frees a licence of archive.org at once")
    func aReadBarDocumentFreesAtOnce() throws {
        let (ablage, directory) = try home()
        defer { try? FileManager.default.removeItem(at: directory) }
        let provider = FreeCatalogProvider(ablage: ablage)
        fromArchive(provider, "otr-r", collection: "oldtimeradio")
        #expect(provider.mayKeep(itemId: id("otr-r")), "a bar document that reads held a free licence")
    }

    @Test("without a bar document the title of a source that answered is free")
    func theAnsweredSourceIsFree() throws {
        let (ablage, directory) = try home(withBars: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let provider = FreeCatalogProvider(ablage: ablage)
        _ = try indexRow(provider, "gb-a", load: true)
        #expect(provider.mayKeep(itemId: id("gb-a")), "the row of a source that answered was held")
    }

    @Test("the bars change only where the index is read, and every change is written", .needsTheSources)
    func theBarsChangeInOnePlace() throws {
        let source = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Providers/FreeCatalogProvider.swift"))
        // The whole set changes in one function only, which carries it
        // forward from the bars of each source; everywhere else it is read.
        let changes = ["indexBarred = ", "indexBarred.insert(", "indexBarred.remove(", "indexBarred.formUnion(",
                       "indexBarred.subtract(", "indexBarred.removeAll("]
        let count = { (text: String) in changes.reduce(0) { $0 + text.components(separatedBy: $1).count - 1 } }
        let settle = source.components(separatedBy: "    private func settleBars(").dropFirst().first?
            .components(separatedBy: "\n    }\n").first ?? ""
        #expect(count(settle) >= 1, "the one place does not set the bars")
        #expect(count(source) == count(settle), "the bars change outside the one place: \(count(source) - count(settle))")
        // The bars of a source change only at its answer, which carries the
        // bars of its rows and lifts the bars of rows it lets load, also when
        // no shelf of it is shown; the row of the index answers through it.
        // Reads of one source's bars (`barsBySource[source] ?? []`) do not count.
        let bySource = source.components(separatedBy: "barsBySource[").count - 1
            - source.components(separatedBy: "barsBySource[source] ?? []").count + 1
        #expect(bySource == 2, "the bars of a source change elsewhere than at its answer: \(bySource)")
        #expect(source.contains("barsBySource[source, default: []].formUnion(barred)"), "the answer of a source does not carry its bars")
        #expect(source.contains("barsBySource[source, default: []].subtract(lifted)"), "the answer of a source does not lift its bars")
        let body = source.components(separatedBy: "if let load = doc.mayLoad {").dropFirst().first ?? ""
        let block = body.components(separatedBy: "\n        }\n").first ?? ""
        #expect(block.contains("saveBars()"), "a change of the bars is not written")
    }
}
#endif
