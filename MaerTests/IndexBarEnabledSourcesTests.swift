// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Only the sources of archive.org whose switch is on are held until the
/// index answered; the document of the bars comes as soon as they answered
/// and names the sources it speaks for. A whole run of the index is the
/// answer of its source and carries its bars; a shelf asked before any run
/// is no answer. A document of the old form speaks for all five.
@MainActor
@Suite(.serialized)
struct IndexBarEnabledSourcesTests {
    let licence = "http://creativecommons.org/licenses/by/3.0/"

    private func home() throws -> (Ablage, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("index-bars-enabled-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return (Ablage(directory: directory), directory)
    }

    private func fromArchive(_ provider: FreeCatalogProvider, _ identifier: String, collection: String?) {
        _ = provider.remember(popular: ArchivePopularDoc(identifier: identifier, title: nil, creator: nil, downloads: nil,
                                                         runtime: nil, licenseurl: licence, year: nil, subject: nil,
                                                         collection: collection.map { ArchiveStringList([$0]) }))
    }

    private func id(_ identifier: String) -> String { FreeCatalog.archivePrefix + identifier }

    /// The reader of the index over `store`, as the app's reads its own.
    private func reader(_ store: CatalogRowStore) -> CatalogIndexShelfReader {
        CatalogIndexShelfReader(read: { source in
            guard let state = try await store.indexState(source) else { return nil }
            return (state.version, Array(try await store.indexRows(source).values))
        })
    }

    /// A row of archive-buch as the service sends it, barred or not.
    private func row(_ identifier: String, load: Bool) -> MaerSyncCatalogRow {
        let object: [String: Any] = [
            "quelle": "archive-buch", "id": "lva:\(identifier)", "art": "hoerbuch", "titel": "T", "urheber": NSNull(),
            "sprache": NSNull(), "jahr": NSNull(), "rechte": ["kennung": "pd", "url": NSNull()], "laden": load,
            "reihen": [String](), "auch": [String](), "tief": NSNull(), "geloescht": false]
        return MaerSyncCatalogRow(id: "lva:\(identifier)", deleted: false,
                                  json: try! JSONSerialization.data(withJSONObject: object))
    }

    @Test("a source whose switch is off is not held, and the bars are written once the switched-on ones answered")
    func aSwitchedOffSourceHoldsNothing() async throws {
        let (ablage, directory) = try home()
        defer { try? FileManager.default.removeItem(at: directory) }
        let provider = FreeCatalogProvider(ablage: ablage, enabledSources: { ["librivox"] })
        fromArchive(provider, "otr-off", collection: "oldtimeradio")
        #expect(provider.mayKeep(itemId: id("otr-off")), "a switched-off source was held")
        fromArchive(provider, "lv-on", collection: "librivoxaudio")
        #expect(!provider.mayKeep(itemId: id("lv-on")), "the precondition: a switched-on source is held")
        provider.indexAnswered(source: "librivox")
        await provider.awaitPendingSave()
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent(FreeCatalogProvider.barsDocument).path),
                "the bars were not written once the switched-on source answered")
        let next = FreeCatalogProvider(ablage: ablage, enabledSources: { ["librivox"] })
        fromArchive(next, "lv-next", collection: "librivoxaudio")
        #expect(next.mayKeep(itemId: id("lv-next")), "the next start held a source the document speaks for")
    }

    @Test("a title without a collection waits only for the switched-on sources")
    func aTitleWithoutCollectionWaitsOnlyForTheSwitchedOn() throws {
        let (ablage, directory) = try home()
        defer { try? FileManager.default.removeItem(at: directory) }
        let provider = FreeCatalogProvider(ablage: ablage, enabledSources: { ["librivox"] })
        fromArchive(provider, "loose", collection: nil)
        #expect(!provider.mayKeep(itemId: id("loose")), "the precondition: held before the switched-on source answered")
        provider.indexAnswered(source: "librivox")
        fromArchive(provider, "loose", collection: nil)
        #expect(provider.mayKeep(itemId: id("loose")), "a title without a collection waited for switched-off sources")
    }

    @Test("a whole run of the index answers its source and carries its bars, without a shelf shown")
    func aWholeRunAnswersAndCarriesItsBars() async throws {
        let (ablage, directory) = try home()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try await CatalogIndexTests.store()
        let reader = reader(store)
        let provider = FreeCatalogProvider(ablage: ablage, reader: reader, enabledSources: { ["archive-buch"] })
        await provider.awaitAttached()
        let service = CatalogIndexTests.Service { _ in
            .page(MaerSyncCatalogPage(format: 1, source: "archive-buch", version: 3,
                                      rows: [row("run-free", load: true), row("run-barred", load: false)],
                                      next: nil, etag: "\"1-archive-buch-3\""))
        }
        await CatalogIndexRun.runIfDue(store: store, ask: service.ask, sources: [.archiveBuch], index: reader)
        await provider.awaitPendingSave()
        fromArchive(provider, "run-free", collection: "audio_bookspoetry")
        fromArchive(provider, "run-barred", collection: "audio_bookspoetry")
        #expect(provider.mayKeep(itemId: id("run-free")), "a whole run of the source did not end the holding")
        #expect(!provider.mayKeep(itemId: id("run-barred")), "the bar of the run was not carried")
    }

    @Test("a second run in the same process carries a new bar too")
    func aSecondRunCarriesItsBars() async throws {
        let (ablage, directory) = try home()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try await CatalogIndexTests.store()
        let reader = reader(store)
        let provider = FreeCatalogProvider(ablage: ablage, reader: reader, enabledSources: { ["archive-buch"] })
        await provider.awaitAttached()
        let first = CatalogIndexTests.Service { _ in
            .page(MaerSyncCatalogPage(format: 1, source: "archive-buch", version: 3,
                                      rows: [row("later-a", load: true), row("later-b", load: true)],
                                      next: nil, etag: "\"1-archive-buch-3\""))
        }
        _ = await CatalogIndexRun.run(.archiveBuch, store: store, ask: first.ask, nowMs: 1)
        await reader.answeredByRun("archive-buch")
        fromArchive(provider, "later-b", collection: "audio_bookspoetry")
        #expect(provider.mayKeep(itemId: id("later-b")), "the precondition: the first run bars nothing")
        // The next day, in the same process: the index now bars later-b.
        let second = CatalogIndexTests.Service { _ in
            .page(MaerSyncCatalogPage(format: 1, source: "archive-buch", version: 4,
                                      rows: [row("later-a", load: true), row("later-b", load: false)],
                                      next: nil, etag: "\"1-archive-buch-4\""))
        }
        _ = await CatalogIndexRun.run(.archiveBuch, store: store, ask: second.ask, nowMs: 2)
        await reader.answeredByRun("archive-buch")
        await provider.awaitPendingSave()
        fromArchive(provider, "later-b", collection: "audio_bookspoetry")
        #expect(!provider.mayKeep(itemId: id("later-b")), "the bar of a second run in the same process was not carried")
    }

    @Test("a second run in the same process lifts a bar of the first, also after a restart")
    func aSecondRunLiftsItsBars() async throws {
        let (ablage, directory) = try home()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try await CatalogIndexTests.store()
        let reader = reader(store)
        let provider = FreeCatalogProvider(ablage: ablage, reader: reader, enabledSources: { ["archive-buch"] })
        await provider.awaitAttached()
        let first = CatalogIndexTests.Service { _ in
            .page(MaerSyncCatalogPage(format: 1, source: "archive-buch", version: 3,
                                      rows: [row("lifted-a", load: true), row("lifted-b", load: false)],
                                      next: nil, etag: "\"1-archive-buch-3\""))
        }
        _ = await CatalogIndexRun.run(.archiveBuch, store: store, ask: first.ask, nowMs: 1)
        await reader.answeredByRun("archive-buch")
        await provider.awaitPendingSave()
        fromArchive(provider, "lifted-b", collection: "audio_bookspoetry")
        #expect(!provider.mayKeep(itemId: id("lifted-b")), "the precondition: the first run bars lifted-b")
        // The next day, in the same process: the index lifts the bar.
        let second = CatalogIndexTests.Service { _ in
            .page(MaerSyncCatalogPage(format: 1, source: "archive-buch", version: 4,
                                      rows: [row("lifted-a", load: true), row("lifted-b", load: true)],
                                      next: nil, etag: "\"1-archive-buch-4\""))
        }
        _ = await CatalogIndexRun.run(.archiveBuch, store: store, ask: second.ask, nowMs: 2)
        await reader.answeredByRun("archive-buch")
        await provider.awaitPendingSave()
        fromArchive(provider, "lifted-b", collection: "audio_bookspoetry")
        #expect(provider.mayKeep(itemId: id("lifted-b")), "the bar a second run lifted held until the restart")
        let restarted = FreeCatalogProvider(ablage: ablage, enabledSources: { ["archive-buch"] })
        fromArchive(restarted, "lifted-b", collection: "audio_bookspoetry")
        #expect(restarted.mayKeep(itemId: id("lifted-b")), "the lifted bar came back from the document after a restart")
    }

    @Test("a source that lets an item load does not lift the bar another source holds, also after a restart")
    func anotherSourceDoesNotLiftABar() async throws {
        let (ablage, directory) = try home()
        defer { try? FileManager.default.removeItem(at: directory) }
        let both: @MainActor () -> Set<String> = { ["librivox", "archive-buch"] }
        let provider = FreeCatalogProvider(ablage: ablage, enabledSources: both)
        provider.indexAnswered(source: "archive-buch", barred: [id("shared-x")])
        provider.indexAnswered(source: "librivox", lifted: [id("shared-x")])
        await provider.awaitPendingSave()
        fromArchive(provider, "shared-x", collection: "audio_bookspoetry")
        #expect(!provider.mayKeep(itemId: id("shared-x")), "one source lifted the bar another source holds")
        // After a restart: librivox answers first, archive-buch not yet in this process.
        let restarted = FreeCatalogProvider(ablage: ablage, enabledSources: both)
        restarted.indexAnswered(source: "librivox", lifted: [id("shared-x")])
        await restarted.awaitPendingSave()
        fromArchive(restarted, "shared-x", collection: "audio_bookspoetry")
        #expect(!restarted.mayKeep(itemId: id("shared-x")), "after a restart one source lifted the bar the document holds for another")
    }

    @Test("a second source barring an item already barred is written, so its bar outlasts a restart")
    func aSecondSourcesBarIsWritten() async throws {
        let (ablage, directory) = try home()
        defer { try? FileManager.default.removeItem(at: directory) }
        let both: @MainActor () -> Set<String> = { ["librivox", "archive-buch"] }
        let provider = FreeCatalogProvider(ablage: ablage, enabledSources: both)
        provider.indexAnswered(source: "archive-buch", barred: [id("twice-x")])
        provider.indexAnswered(source: "librivox")
        await provider.awaitPendingSave()
        // The whole set does not change: the item is barred already.
        provider.indexAnswered(source: "librivox", barred: [id("twice-x")])
        await provider.awaitPendingSave()
        let restarted = FreeCatalogProvider(ablage: ablage, enabledSources: both)
        restarted.indexAnswered(source: "archive-buch", lifted: [id("twice-x")])
        await restarted.awaitPendingSave()
        fromArchive(restarted, "twice-x", collection: "audio_bookspoetry")
        #expect(!restarted.mayKeep(itemId: id("twice-x")), "the bar of the second source was not written and fell after a restart")
    }

    @Test("a shelf asked before any run of the index is no answer")
    func aShelfBeforeTheFirstRunIsNoAnswer() async throws {
        let (ablage, directory) = try home()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try await CatalogIndexTests.store()
        let reader = reader(store)
        let provider = FreeCatalogProvider(ablage: ablage, reader: reader, enabledSources: { ["archive-buch"] })
        await provider.awaitAttached()
        let query = try #require(ArchiveOrgClient.archiveBaseQuery(for: .archiveBooks))
        #expect(await reader.answer(query: query, rows: 12, page: 1) == nil, "the precondition: no run, no rows")
        await provider.awaitPendingSave()
        fromArchive(provider, "early", collection: "audio_bookspoetry")
        #expect(!provider.mayKeep(itemId: id("early")), "a shelf before any run counted as the answer of its source")
    }

    @Test("a source switched on later is held until it answered, the others stay free")
    func aLaterSwitchedOnSourceIsHeld() async throws {
        let (ablage, directory) = try home()
        defer { try? FileManager.default.removeItem(at: directory) }
        let before = FreeCatalogProvider(ablage: ablage, enabledSources: { ["librivox"] })
        before.indexAnswered(source: "librivox")
        await before.awaitPendingSave()
        let after = FreeCatalogProvider(ablage: ablage, enabledSources: { ["librivox", "archive-buch"] })
        fromArchive(after, "lv-later", collection: "librivoxaudio")
        fromArchive(after, "ab-later", collection: "audio_bookspoetry")
        #expect(after.mayKeep(itemId: id("lv-later")), "a source the document speaks for was held")
        #expect(!after.mayKeep(itemId: id("ab-later")), "a source switched on later counted the document as its answer")
    }

    // MARK: - A bar of no known source

    /// A bar document of an earlier form, naming no source per bar.
    private func oldDocument(_ directory: URL, _ json: String) throws {
        try Data(json.utf8).write(to: directory.appendingPathComponent(FreeCatalogProvider.barsDocument))
    }

    /// A row of the index of `source` as the page shows it, barred or not.
    private func shownRow(_ provider: FreeCatalogProvider, _ identifier: String, source: String, load: Bool) throws {
        let entry = try #require(CatalogIndexShelf.entry(CatalogIndexShelfTests.json(
            id(identifier), step: 1, licence: licence, extra: ["laden": load])))
        _ = provider.remember(popular: CatalogIndexShelf.doc(entry, source: source))
    }

    @Test("a bar of no known source holds until every switched-on source answered, then falls; a switched-off one does not count",
          arguments: ["[\"ARCHIVE:old-x\"]", "{\"bars\":[\"ARCHIVE:old-x\"],\"sources\":[\"librivox\",\"archive-buch\"]}"])
    func aBarOfNoSourceFallsOnceAllAnswered(form: String) throws {
        let (ablage, directory) = try home()
        defer { try? FileManager.default.removeItem(at: directory) }
        try oldDocument(directory, form.replacingOccurrences(of: "ARCHIVE:", with: FreeCatalog.archivePrefix))
        let provider = FreeCatalogProvider(ablage: ablage, enabledSources: { ["librivox", "archive-buch"] })
        provider.indexAnswered(source: "librivox", lifted: [id("old-x")])
        fromArchive(provider, "old-x", collection: "audio_bookspoetry")
        #expect(!provider.mayKeep(itemId: id("old-x")), "a bar of no known source fell before every switched-on source answered")
        // The second switched-on source answers without the item; otr, netlabel and schellack are switched off.
        provider.indexAnswered(source: "archive-buch")
        fromArchive(provider, "old-x", collection: "audio_bookspoetry")
        #expect(provider.mayKeep(itemId: id("old-x")), "a bar of no known source held after every switched-on source answered and one lifted it")
    }

    @Test("a single row shown is no whole answer of its source: a bar of no known source holds")
    func aShownRowIsNoWholeAnswer() throws {
        let (ablage, directory) = try home()
        defer { try? FileManager.default.removeItem(at: directory) }
        try oldDocument(directory, "[\"\(id("row-x"))\"]")
        let provider = FreeCatalogProvider(ablage: ablage, enabledSources: { ["librivox", "archive-buch"] })
        try shownRow(provider, "row-x", source: "librivox", load: true)
        try shownRow(provider, "row-other", source: "archive-buch", load: true)
        fromArchive(provider, "row-x", collection: "audio_bookspoetry")
        #expect(!provider.mayKeep(itemId: id("row-x")), "single rows counted as the whole answers of their sources")
    }

    // MARK: - What must keep working

    @Test("a document of the old form speaks for all five")
    func anOldFormSpeaksForAll() throws {
        let (ablage, directory) = try home()
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("[]".utf8).write(to: directory.appendingPathComponent(FreeCatalogProvider.barsDocument))
        let provider = FreeCatalogProvider(ablage: ablage)
        fromArchive(provider, "otr-old", collection: "oldtimeradio")
        fromArchive(provider, "loose-old", collection: nil)
        #expect(provider.mayKeep(itemId: id("otr-old")), "a document of the old form held a source")
        #expect(provider.mayKeep(itemId: id("loose-old")))
    }
}
#endif
