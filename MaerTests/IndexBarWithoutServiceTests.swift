// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Without Mär Sync, or with a service that carries no catalogue, the
/// caution of a bar document that did not read ends at the start: no source
/// has bars to tell. The reader of the index keeps the answers of this run
/// and tells them to a listener that is attached late.
@MainActor
@Suite(.serialized)
struct IndexBarWithoutServiceTests {
    let licence = "http://creativecommons.org/licenses/by/3.0/"

    actor Answers {
        var sources: [String] = []
        func note(_ source: String) { sources.append(source) }
    }

    /// A provider over a home whose bar document does not read, attached to `reader`.
    private func heldProvider(_ reader: CatalogIndexShelfReader?) async throws -> (FreeCatalogProvider, URL, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("index-bar-without-service-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let document = directory.appendingPathComponent(FreeCatalogProvider.barsDocument)
        try Data("[]".utf8).write(to: document)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: document.path)
        let provider = FreeCatalogProvider(ablage: Ablage(directory: directory), reader: reader)
        await provider.awaitAttached()
        return (provider, directory, document)
    }

    private func release(_ directory: URL, _ document: URL) {
        try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: document.path)
        try? FileManager.default.removeItem(at: directory)
    }

    private func fromArchive(_ provider: FreeCatalogProvider, _ identifier: String, collection: String?) {
        _ = provider.remember(popular: ArchivePopularDoc(identifier: identifier, title: nil, creator: nil, downloads: nil,
                                                         runtime: nil, licenseurl: licence, year: nil, subject: nil,
                                                         collection: collection.map { ArchiveStringList([$0]) }))
    }

    private func id(_ identifier: String) -> String { FreeCatalog.archivePrefix + identifier }

    private func store() async throws -> CatalogRowStore {
        try await CatalogRowStore(connection: SQLiteConnection(path: ":memory:"))
    }

    private func written(_ document: URL) throws -> [String] {
        try JSONDecoder().decode(FreeCatalogProvider.BarsDocument.self, from: Data(contentsOf: document)).bars
    }

    @Test("without Mär Sync the start is the answer of every source: a licence of a never opened shelf counts")
    func withoutTheServiceTheStartAnswers() async throws {
        let reader = CatalogIndexShelfReader(read: { _ in nil })
        let (provider, directory, document) = try await heldProvider(reader)
        defer { release(directory, document) }
        await CatalogIndexRun.runIfDue(store: try await store(), index: reader, read: { .absent })
        await provider.awaitPendingSave()
        fromArchive(provider, "otr-n", collection: "oldtimeradio")
        #expect(provider.mayKeep(itemId: id("otr-n")), "the caution held a shelf that has no index to answer")
        #expect(provider.barSaves == 1, "the document was not written anew")
        #expect(try written(document) == [])
    }

    @Test("without Mär Sync and without a bar document a licence counts at the start")
    func withoutTheServiceAMissingDocumentFrees() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("index-bar-without-service-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let reader = CatalogIndexShelfReader(read: { _ in nil })
        let provider = FreeCatalogProvider(ablage: Ablage(directory: directory), reader: reader)
        await provider.awaitAttached()
        await CatalogIndexRun.runIfDue(store: try await store(), index: reader, read: { .absent })
        await provider.awaitPendingSave()
        fromArchive(provider, "otr-x", collection: "oldtimeradio")
        #expect(provider.mayKeep(itemId: id("otr-x")), "without a service a missing bar document held a free licence")
    }

    @Test("a service without a catalogue is the answer of every source")
    func aServiceWithoutCatalogueAnswers() async throws {
        let reader = CatalogIndexShelfReader(read: { _ in nil })
        let (provider, directory, document) = try await heldProvider(reader)
        defer { release(directory, document) }
        await CatalogIndexRun.runIfDue(store: try await store(), ask: { _ in .absent },
                                       sources: CatalogIndexSource.allCases, index: reader)
        await provider.awaitPendingSave()
        fromArchive(provider, "otr-k", collection: "oldtimeradio")
        #expect(provider.mayKeep(itemId: id("otr-k")))
        #expect(provider.barSaves == 1)
    }

    @Test("with a service and an index, a run that is not due ends no caution")
    func aServiceWithIndexKeepsTheCaution() async throws {
        let reader = CatalogIndexShelfReader(read: { _ in nil })
        let (provider, directory, document) = try await heldProvider(reader)
        defer { release(directory, document) }
        let rows = try await store()
        let now = Date().timeIntervalSince1970 * 1000
        for source in CatalogIndexSource.allCases { try await rows.noteIndexRead(source.rawValue, atMs: now, notBeforeMs: nil) }
        await CatalogIndexRun.runIfDue(store: rows, ask: { _ in .absent }, sources: CatalogIndexSource.allCases, index: reader)
        await provider.awaitPendingSave()
        fromArchive(provider, "otr-h", collection: "oldtimeradio")
        #expect(!provider.mayKeep(itemId: id("otr-h")), "a source whose index was not read counted")
        #expect(provider.barSaves == 0)
    }

    @Test("without Mär Sync a title of no known source counts too")
    func withoutTheServiceAnUnknownCollectionCounts() async throws {
        let reader = CatalogIndexShelfReader(read: { _ in nil })
        let (provider, directory, document) = try await heldProvider(reader)
        defer { release(directory, document) }
        await CatalogIndexRun.runIfDue(store: try await store(), index: reader, read: { .absent })
        fromArchive(provider, "loose-n", collection: nil)
        #expect(provider.mayKeep(itemId: id("loose-n")))
    }

    /// Counts the questions to the index; the service carries no catalogue.
    @MainActor final class CountingReader: MaerSyncCatalogReading {
        var asked = 0
        func catalog(_ query: MaerSyncCatalogQuery, access: MaerSyncAccess) async throws -> MaerSyncCatalogAnswer {
            asked += 1
            return .absent
        }
    }

    private let access = MaerSyncAccess(baseURL: URL(string: "https://sync.example")!, token: "t")

    @Test("an unknown access is no answer: a licensed title of otr stays held")
    func anUnknownAccessKeepsTheCaution() async throws {
        let reader = CatalogIndexShelfReader(read: { _ in nil })
        let (provider, directory, document) = try await heldProvider(reader)
        defer { release(directory, document) }
        await CatalogIndexRun.runIfDue(store: try await store(), index: reader, read: { .unknown })
        await provider.awaitPendingSave()
        fromArchive(provider, "otr-u", collection: "oldtimeradio")
        #expect(!provider.mayKeep(itemId: id("otr-u")), "an unknown access counted as no service")
        #expect(provider.barSaves == 0)
    }

    @Test("unknown, then no access on the read again: the read again answers for every source")
    func unknownThenAbsentAnswersOnTheRead() async throws {
        let reader = CatalogIndexShelfReader(read: { _ in nil })
        let (provider, directory, document) = try await heldProvider(reader)
        defer { release(directory, document) }
        let rows = try await store()
        await CatalogIndexRun.runIfDue(store: rows, index: reader, read: { .unknown })
        await provider.awaitPendingSave()
        fromArchive(provider, "otr-v", collection: "oldtimeradio")
        #expect(!provider.mayKeep(itemId: id("otr-v")), "the unknown access answered")
        await CatalogIndexRun.runIfDue(store: rows, index: reader, read: { .absent })
        await provider.awaitPendingSave()
        fromArchive(provider, "otr-w", collection: "oldtimeradio")
        #expect(provider.mayKeep(itemId: id("otr-w")), "the read again did not decide")
        #expect(provider.barSaves == 1)
    }

    @Test("unknown, then an access on the read again: only the second run asks the index")
    func unknownThenAccessAsksOnTheRead() async throws {
        let index = CatalogIndexShelfReader(read: { _ in nil })
        let counting = CountingReader()
        let rows = try await store()
        await CatalogIndexRun.runIfDue(store: rows, reader: counting, index: index, sources: [.otr], read: { .unknown })
        #expect(counting.asked == 0, "the unknown access asked the index")
        let known = access
        await CatalogIndexRun.runIfDue(store: rows, reader: counting, index: index, sources: [.otr], read: { .access(known) })
        #expect(counting.asked >= 1, "the readable access did not ask the index")
    }

    @MainActor final class Runs {
        var count = 0
    }

    @Test("once the access reads, the store runs the index once with its own database, without one never")
    func theStoreRunsTheIndexOnceTheAccessReads() async throws {
        let rows = try await store()
        let runs = Runs()
        let held = FreeCatalogStore(rowStore: { rows }, online: { false }, runIndex: { _ in runs.count += 1 })
        await held.indexOnceTheAccessReads()
        #expect(runs.count == 1)
        let none = Runs()
        let missing = FreeCatalogStore(rowStore: { nil }, online: { false }, runIndex: { _ in none.count += 1 })
        await missing.indexOnceTheAccessReads()
        #expect(none.count == 0)
    }

    @Test("the return to the app runs the index once the access reads; the run reads all three answers", .needsTheSources)
    func theReturnRunsTheIndexOnceTheAccessReads() throws {
        let housekeeping = try FetchAnswerTests.squeezedSource("Sources/ViewModels/AppHousekeeping.swift")
        #expect(housekeeping.contains(
            "if AccessFollowers.followOnceTheAccessReads(by: \"scene active\") { Task { await FreeCatalogStore.shared.indexOnceTheAccessReads() } }"),
            "the return does not run the index once the access reads")
        #expect(housekeeping.components(separatedBy: "indexOnceTheAccessReads()").count == 2)
        let catalog = try FetchAnswerTests.squeezedSource("Sources/Networking/MaerSyncCatalog.swift")
        #expect(!catalog.contains("MaerSyncAccess.stored()"), "the run folds the unknown access into none")
        #expect(catalog.contains("MaerSyncAccess.read()"))
    }

    @Test("an answer before the listener is attached reaches the provider")
    func anAnswerBeforeTheListenerReachesTheProvider() async throws {
        // A run without rows answers; no run at all would not, unknown is no "no bars".
        let reader = CatalogIndexShelfReader(read: { _ in (version: 1, rows: []) })
        _ = await reader.answer(query: ArchiveOrgClient.oldTimeRadioQuery, rows: 10, page: 1)
        let (provider, directory, document) = try await heldProvider(reader)
        defer { release(directory, document) }
        fromArchive(provider, "otr-e", collection: "oldtimeradio")
        #expect(provider.mayKeep(itemId: id("otr-e")), "the answer of the reader was lost before the listener")
        for source in CatalogIndexShelf.sources where source != "otr" { provider.indexAnswered(source: source) }
        await provider.awaitPendingSave()
        #expect(provider.barSaves == 1, "the fifth answer did not write the document")
    }

    @Test("a source whose version was read already is told to a listener attached later, once")
    func aKnownVersionIsToldOnce() async throws {
        let answers = Answers()
        let reader = CatalogIndexShelfReader(read: { _ in (version: 3, rows: []) }, version: { _ in 3 })
        _ = await reader.answer(query: ArchiveOrgClient.oldTimeRadioQuery, rows: 10, page: 1)
        await reader.setOnAnswered { await answers.note($0) }
        _ = await reader.answer(query: ArchiveOrgClient.oldTimeRadioQuery, rows: 10, page: 1)
        let told = await answers.sources
        #expect(told == ["otr"], "\(told)")
    }

    @Test("the bars of the last source's page stand in the document written anew")
    func theLastPageBarsReachTheDocument() async throws {
        let (provider, directory, document) = try await heldProvider(nil)
        defer { release(directory, document) }
        for source in CatalogIndexShelf.sources { provider.indexAnswered(source: source) }
        let last = try #require(CatalogIndexShelf.sources.last)
        let entry = try #require(CatalogIndexShelf.entry(CatalogIndexShelfTests.json(
            "lva:barred-last", step: 1, licence: licence, extra: ["laden": false])))
        _ = provider.remember(popular: CatalogIndexShelf.doc(entry, source: last))
        await provider.awaitPendingSave()
        #expect(try written(document) == [id("barred-last")])
    }

    @Test("a failed read is no answer, also not to a listener attached later")
    func aFailedReadIsNotToldLater() async {
        struct Unreadable: Error {}
        let answers = Answers()
        let reader = CatalogIndexShelfReader(read: { _ in throw Unreadable() })
        _ = await reader.answer(query: ArchiveOrgClient.oldTimeRadioQuery, rows: 10, page: 1)
        await reader.setOnAnswered { await answers.note($0) }
        let told = await answers.sources
        #expect(told.isEmpty, "\(told)")
    }

    @Test("putting the address back deletes through the seam", .needsTheSources)
    func putBackDeletesThroughTheSeam() throws {
        let text = SyncContractFenceTests.stripped(try SourceTree.text(
            SourceTree.root.appendingPathComponent("Sources/ViewModels/AuthViewModel.swift")))
        let start = try #require(text.range(of: "private func putBackAddress("))
        let body = text[start.upperBound...].prefix(300)
        #expect(!body.contains("KeychainStore.delete("), "putBackAddress deletes past the seam")
        #expect(body.contains("deleteKey(KeychainKey.serverURL)"))
    }
}
#endif
