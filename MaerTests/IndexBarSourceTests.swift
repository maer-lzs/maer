// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// While the bar document did not read, the caution ends per source of
/// archive.org once the index answered for it (rows or no run); a failed
/// read is no answer, a title of no known source waits for all five, and
/// the document is written anew only when all have answered.
@MainActor
@Suite(.serialized)
struct IndexBarSourceTests {
    let licence = "http://creativecommons.org/licenses/by/3.0/"
    nonisolated static let sources = CatalogIndexShelf.sources

    actor Answers {
        var sources: [String] = []
        func note(_ source: String) { sources.append(source) }
    }

    /// A provider over a home whose bar document does not read.
    private func heldProvider() throws -> (FreeCatalogProvider, URL, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("index-bar-sources-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let document = directory.appendingPathComponent(FreeCatalogProvider.barsDocument)
        try Data("[]".utf8).write(to: document)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: document.path)
        return (FreeCatalogProvider(ablage: Ablage(directory: directory)), directory, document)
    }

    private func release(_ directory: URL, _ document: URL) {
        try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: document.path)
        try? FileManager.default.removeItem(at: directory)
    }

    /// A row of the index of `source`.
    private func indexRow(_ provider: FreeCatalogProvider, _ identifier: String, source: String, load: Bool) throws {
        let entry = try #require(CatalogIndexShelf.entry(CatalogIndexShelfTests.json(
            "lva:\(identifier)", step: 1, licence: licence, extra: ["laden": load])))
        _ = try #require(provider.remember(popular: CatalogIndexShelf.doc(entry, source: source)))
    }

    /// The title as archive.org answers it, in `collection` or in none.
    private func fromArchive(_ provider: FreeCatalogProvider, _ identifier: String, collection: String?) {
        _ = provider.remember(popular: ArchivePopularDoc(identifier: identifier, title: nil, creator: nil, downloads: nil,
                                                         runtime: nil, licenseurl: licence, year: nil, subject: nil,
                                                         collection: collection.map { ArchiveStringList([$0]) }))
    }

    private func id(_ identifier: String) -> String { FreeCatalog.archivePrefix + identifier }

    @Test("a source that answered ends only its own caution")
    func aSourceThatAnsweredEndsOnlyItsCaution() throws {
        let (provider, directory, document) = try heldProvider()
        defer { release(directory, document) }
        try indexRow(provider, "free-s", source: "schellack", load: true)
        fromArchive(provider, "otr-a", collection: "oldtimeradio")
        fromArchive(provider, "gb-a", collection: "georgeblood")
        #expect(!provider.mayKeep(itemId: id("otr-a")), "a licence of another source counted before its index answered")
        #expect(provider.mayKeep(itemId: id("gb-a")), "the source that answered stayed held")
    }

    @Test("a source without a run does not answer; a run without rows does")
    func aSourceWithoutARunDoesNotAnswer() async throws {
        let (provider, directory, document) = try heldProvider()
        defer { release(directory, document) }
        let answers = Answers()
        let reader = CatalogIndexShelfReader(read: { _ in nil })
        await reader.setOnAnswered { await answers.note($0) }
        _ = await reader.answer(query: ArchiveOrgClient.oldTimeRadioQuery, rows: 10, page: 1)
        let early = await answers.sources
        #expect(early.isEmpty, "a shelf before any run answered its source: \(early)")
        let empty = CatalogIndexShelfReader(read: { _ in (version: 1, rows: []) })
        await empty.setOnAnswered { await answers.note($0) }
        _ = await empty.answer(query: ArchiveOrgClient.oldTimeRadioQuery, rows: 10, page: 1)
        let told = await answers.sources
        #expect(told == ["otr"], "\(told)")
        provider.indexAnswered(source: "otr")
        fromArchive(provider, "otr-b", collection: "oldtimeradio")
        #expect(provider.mayKeep(itemId: id("otr-b")), "a source without a run kept its titles held")
    }

    @Test("a failed read of the index is no answer")
    func aFailedReadIsNoAnswer() async throws {
        struct Unreadable: Error {}
        let answers = Answers()
        let reader = CatalogIndexShelfReader(read: { _ in throw Unreadable() })
        await reader.setOnAnswered { await answers.note($0) }
        _ = await reader.answer(query: ArchiveOrgClient.oldTimeRadioQuery, rows: 10, page: 1)
        let told = await answers.sources
        #expect(told.isEmpty, "\(told)")
        let (provider, directory, document) = try heldProvider()
        defer { release(directory, document) }
        fromArchive(provider, "otr-c", collection: "oldtimeradio")
        #expect(!provider.mayKeep(itemId: id("otr-c")))
    }

    @Test("a title of no known source waits until all five answered")
    func anUnknownCollectionWaitsForAll() throws {
        let (provider, directory, document) = try heldProvider()
        defer { release(directory, document) }
        for source in Self.sources.dropLast() { provider.indexAnswered(source: source) }
        fromArchive(provider, "loose", collection: nil)
        #expect(!provider.mayKeep(itemId: id("loose")), "a title of no known source counted before all answered")
        provider.indexAnswered(source: Self.sources.last!)
        fromArchive(provider, "loose", collection: nil)
        #expect(provider.mayKeep(itemId: id("loose")))
    }

    @Test("the document is written anew when all five answered, not before")
    func theDocumentIsWrittenWhenAllAnswered() async throws {
        let (provider, directory, document) = try heldProvider()
        defer { release(directory, document) }
        // A row is its source's answer: one of the four, so the fifth is still to come.
        try indexRow(provider, "barred-s", source: "otr", load: false)
        for source in Self.sources.dropLast() { provider.indexAnswered(source: source) }
        await provider.awaitPendingSave()
        #expect(provider.barSaves == 0, "the document was written before all sources answered")
        provider.indexAnswered(source: Self.sources.last!)
        await provider.awaitPendingSave()
        #expect(provider.barSaves == 1)
        let written = try JSONDecoder().decode(FreeCatalogProvider.BarsDocument.self, from: Data(contentsOf: document)).bars
        #expect(written == [id("barred-s")], "\(written)")
    }

    @Test("the app's reader tells the app's provider", .needsTheSources)
    func theSharedReaderTellsTheProvider() throws {
        let source = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Providers/FreeCatalogProvider.swift"))
        #expect(source.contains("FreeCatalogProvider(ablage: .documents, reader: CatalogIndexShelfReader.shared,"),
                "the app's provider is not told that a source answered")
        #expect(source.contains("reader.setOnAnswered"))
    }
}
#endif
