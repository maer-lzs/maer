// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// The rows of the free catalogues from the index of a Mär Sync service.
/// Every archive.org row and shelf asks one question in the popularity
/// order; when the index carries the source of that question, the page comes
/// from the index instead: ordered by the popularity step of the source, cut
/// at the page the caller reckoned with its rotation. Without the source in
/// the index the question goes to archive.org as before.
nonisolated enum CatalogIndexShelf {
    /// What a row of the index carries for a tile. A field the app does not
    /// know is passed over.
    struct Entry: Equatable, Sendable {
        let id: String
        let title: String?
        let creator: String?
        let year: Int?
        let licence: String?
        let language: String?
        let shelves: [String]
        /// `laden`: false bars the item from the library; nil when missing.
        var load: Bool? = nil
        /// The tenth of its source the row stands in, 1 the most popular;
        /// nil when the source states no number or the row came through a
        /// delta first.
        let step: Int?
    }

    /// The source of the index a question of a row names, the shelf within
    /// it, and the language variants the question filters on.
    struct Target: Equatable, Sendable {
        let source: String
        let shelf: String?
        let languages: [String]
    }

    /// One row of the index, or nil when it is none; a row passed over
    /// writes its source and its reason to the log.
    static func entry(_ json: Data, source: String = "-") -> Entry? {
        let parsed: Any
        do {
            parsed = try JSONSerialization.jsonObject(with: json)
        } catch {
            Logger.library.error("CATALOG index \(source, privacy: .public) row passed over reason=\(String(describing: error), privacy: .public)")
            return nil
        }
        guard let object = parsed as? [String: Any] else {
            Logger.library.error("CATALOG index \(source, privacy: .public) row passed over reason=not an object")
            return nil
        }
        guard let id = object["id"] as? String, !id.isEmpty else {
            Logger.library.error("CATALOG index \(source, privacy: .public) row passed over reason=no id")
            return nil
        }
        let rights = object["rechte"] as? [String: Any]
        let step = (object["beliebt_stufe"] as? Int).flatMap { (1...10).contains($0) ? $0 : nil }
        return Entry(id: id, title: object["titel"] as? String, creator: object["urheber"] as? String,
                     year: object["jahr"] as? Int, licence: rights?["url"] as? String,
                     language: object["sprache"] as? String, shelves: object["reihen"] as? [String] ?? [],
                     load: object["laden"] as? Bool, step: step)
    }

    /// The lower step first, a row without a step behind every row with one;
    /// within a step the order of the id, which is the order of the service.
    static func ordered(_ entries: [Entry]) -> [Entry] {
        entries.sorted { a, b in
            switch (a.step, b.step) {
            case let (x?, y?) where x != y: return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.id.utf8.lexicographicallyPrecedes(b.id.utf8)
            }
        }
    }

    /// The collection a source's items carry on archive.org. Their form
    /// (a work in parts or an album of tracks) hangs on it.
    static func collection(of source: String) -> String? {
        switch source {
        case "librivox": "librivoxaudio"
        case "archive-buch": "audio_bookspoetry"
        case "otr": "oldtimeradio"
        case "netlabel": "netlabels"
        case "schellack": "georgeblood"
        default: nil
        }
    }

    /// The sources of the index that are archive.org's.
    static let sources = ["librivox", "archive-buch", "otr", "netlabel", "schellack"]

    /// The source of the index whose collection an item names, nil for none.
    static func source(ofCollections collections: [String]) -> String? {
        sources.first { source in collections.contains { $0 == collection(of: source) } }
    }

    /// Which source of the index a question of a row is. Only the
    /// questions of the rows and shelves; a genre, a search or anything else
    /// names none and stays with archive.org.
    static func target(query: String) -> Target? {
        let librivox = "collection:librivoxaudio AND "
        if query == ArchiveOrgClient.archiveBaseQuery(for: .librivox) {
            return Target(source: "librivox", shelf: nil, languages: [])
        }
        if query.hasPrefix(librivox), let languages = languages(in: String(query.dropFirst(librivox.count))) {
            return Target(source: "librivox", shelf: nil, languages: languages)
        }
        if let books = ArchiveOrgClient.archiveBaseQuery(for: .archiveBooks) {
            if query == books { return Target(source: "archive-buch", shelf: nil, languages: []) }
            if query.hasPrefix(books + " AND "),
               let languages = languages(in: String(query.dropFirst(books.count + 5))) {
                return Target(source: "archive-buch", shelf: nil, languages: languages)
            }
        }
        if query == ArchiveOrgClient.oldTimeRadioQuery || query == ArchiveOrgClient.archiveBaseQuery(for: .oldTimeRadio) {
            return Target(source: "otr", shelf: nil, languages: [])
        }
        if query == ArchiveMusicCatalog.netlabels.query { return Target(source: "netlabel", shelf: nil, languages: []) }
        if query == ArchiveMusicCatalog.shellacAll.query { return Target(source: "schellack", shelf: nil, languages: []) }
        if let shelf = ArchiveMusicCatalog.shellacShelves.first(where: { $0.query == query }) {
            return Target(source: "schellack", shelf: shelf.key, languages: [])
        }
        return nil
    }

    /// The variants of a language clause (`(language:"deu" OR …)`), nil when
    /// the text is anything else.
    private static func languages(in clause: String) -> [String]? {
        guard clause.hasPrefix("(language:\""), clause.hasSuffix("\")") else { return nil }
        let parts = clause.dropFirst().dropLast().components(separatedBy: " OR ")
        var variants: [String] = []
        for part in parts {
            guard part.hasPrefix("language:\""), part.hasSuffix("\"") else { return nil }
            variants.append(String(part.dropFirst(10).dropLast()))
        }
        return variants.isEmpty ? nil : variants
    }

    /// One page of the ordered rows that match the target, and their count.
    static func answer(_ ordered: [Entry], target: Target, rows: Int, page: Int) -> (docs: [ArchivePopularDoc], total: Int) {
        let matching = ordered.filter { entry in
            (target.shelf.map { entry.shelves.contains($0) } ?? true)
                && (target.languages.isEmpty || entry.language.map { target.languages.contains($0) } == true)
        }
        let start = max(page - 1, 0) * max(rows, 0)
        guard start < matching.count else { return ([], matching.count) }
        let slice = matching[start...].prefix(rows)
        return (slice.map { doc($0, source: target.source) }, matching.count)
    }

    /// A row as the entry archive.org would give: the id without its prefix,
    /// the licence the source states, the collection of the source.
    static func doc(_ entry: Entry, source: String) -> ArchivePopularDoc {
        let identifier = FreeCatalog.archiveIdentifier(of: entry.id) ?? entry.id
        return ArchivePopularDoc(identifier: identifier,
                                 title: entry.title.map { ArchiveStringList([$0]) },
                                 creator: entry.creator.map { ArchiveStringList([$0]) },
                                 downloads: nil, runtime: nil, licenseurl: entry.licence,
                                 year: entry.year.map { ArchiveStringList([String($0)]) },
                                 subject: nil,
                                 collection: collection(of: source).map { ArchiveStringList([$0]) },
                                 mayLoad: entry.load)
    }
}

/// Reads the index of a source once per version and answers the questions
/// of the rows from it.
actor CatalogIndexShelfReader {
    /// The rows of a source; nil when it has no run, a throw when the read failed.
    typealias Read = @Sendable (_ source: String) async throws -> (version: Int, rows: [Data])?
    typealias Version = @Sendable (_ source: String) async -> Int?
    typealias Answered = @Sendable (_ source: String) async -> Void

    private let read: Read
    private let version: Version?
    private var kept: [String: (version: Int, ordered: [CatalogIndexShelf.Entry])] = [:]
    /// How often a source's rows were parsed and ordered.
    private(set) var parsed = 0
    /// Told once per source and run that the source answered, rows or no run.
    private var onAnswered: Answered?
    /// The sources that answered since the process started, so a listener attached later
    /// hears them too: no answer depends on who came first.
    private var answered: Set<String> = []

    /// Attaches the listener and tells it every source that answered before.
    func setOnAnswered(_ answered: Answered?) async {
        onAnswered = answered
        guard let answered else { return }
        for source in self.answered.sorted() { await answered(source) }
    }

    /// Sources that answer without an index to read: no service, or a
    /// service that carries no catalogue, has no bar to tell.
    /// The line comes at every run, because it says why; `new` counts the
    /// sources that answer only now.
    func answeredWithoutIndex(_ sources: [String], by: String) async {
        let new = Set(sources).subtracting(answered).count
        Logger.library.notice("CATALOG index answered without an index by=\(by, privacy: .public) sources=\(sources.count) new=\(new)")
        for source in sources { await noteAnswered(source) }
    }

    /// The source answered since the process started; the listener hears it once.
    private func noteAnswered(_ source: String) async {
        guard answered.insert(source).inserted else { return }
        await onAnswered?(source)
    }

    /// What the answer of a source said about the library, as the provider
    /// names the items: the rows it bars (`laden` false) and the rows it
    /// lets load (`laden` true), which lift a bar. A row the answer does not
    /// carry says nothing: its bar holds.
    nonisolated struct Bars: Equatable, Sendable {
        var bars: Set<String> = []
        var lifts: Set<String> = []
    }

    /// The bars of each source's last answer. Empty for a source that
    /// answered without an index.
    private var answeredBars: [String: Bars] = [:]

    /// What the answer of `source` barred and lifted, for the listener that heard it.
    func bars(answeredBy source: String) -> Bars { answeredBars[source] ?? Bars() }

    /// Told when a source that answered already in this process answers
    /// again and bars or lifts otherwise than before (a later run).
    private var onChangedBars: Answered?

    /// Attaches the listener of the changed bars of a later answer.
    func setOnChangedBars(_ changedBars: Answered?) { onChangedBars = changedBars }

    /// The source answered with these rows: its bars first, then the answer.
    /// The bars of every answer are kept, not only the first one's; a later
    /// answer that bars or lifts otherwise tells `onChangedBars`, the first
    /// tells `onAnswered`.
    private func noteAnswered(_ source: String, entries: [CatalogIndexShelf.Entry]) async {
        var now = Bars()
        for entry in entries {
            let doc = CatalogIndexShelf.doc(entry, source: source)
            guard let load = doc.mayLoad, let identifier = doc.identifier else { continue }
            let id = FreeCatalog.archivePrefix + identifier
            if load { now.lifts.insert(id) } else { now.bars.insert(id) }
        }
        let before = answeredBars[source] ?? Bars()
        answeredBars[source] = now
        guard answered.contains(source) else {
            await noteAnswered(source)
            return
        }
        guard now != before else { return }
        let added = now.bars.subtracting(before.bars).count
        let lifted = before.bars.intersection(now.lifts).count
        Logger.library.notice("CATALOG index \(source, privacy: .public) answered again with changed bars: new=\(added) lifted=\(lifted)")
        await onChangedBars?(source)
    }

    /// A whole run of the index took `source` (taken or unchanged): that is
    /// its answer in this run, with the bars of its rows, also when no shelf
    /// of it is shown. A read that fails, or finds no run, is no answer.
    func answeredByRun(_ source: String) async {
        let read: (version: Int, rows: [Data])?
        do {
            read = try await self.read(source)
        } catch {
            Logger.library.notice("CATALOG index \(source, privacy: .public) read after its run failed, no answer: \(FailureReason.of(error), privacy: .public)")
            return
        }
        guard let fresh = read else {
            Logger.library.notice("CATALOG index \(source, privacy: .public) holds no run after its run, no answer")
            return
        }
        await noteAnswered(source, entries: fresh.rows.compactMap { CatalogIndexShelf.entry($0, source: source) })
    }

    init(read: @escaping Read, version: Version? = nil) {
        self.read = read
        self.version = version
    }

    static let shared = CatalogIndexShelfReader(
        read: { source in
            do {
                let store = try await CatalogRowStore.open()
                guard let state = try await store.indexState(source) else { return nil }
                // The answer goes into a `let` before the tuple (`ToolSourceFormFenceTests`).
                let rows = try await store.indexRows(source)
                return (state.version, Array(rows.values))
            } catch {
                Logger.library.error("CATALOG index \(source, privacy: .public) unreadable: \(String(describing: error), privacy: .public)")
                throw error
            }
        },
        version: { source in
            do {
                return try await CatalogRowStore.open().indexState(source)?.version
            } catch {
                Logger.library.error("CATALOG index \(source, privacy: .public) state unreadable: \(String(describing: error), privacy: .public)")
                return nil
            }
        })

    /// The page from the index, nil when the question is no row's, the
    /// index does not carry its source (no run yet, no rows) or the page
    /// would be empty.
    func answer(query: String, rows: Int, page: Int) async -> (docs: [ArchivePopularDoc], total: Int)? {
        guard let target = CatalogIndexShelf.target(query: query),
              let ordered = await ordered(target.source) else { return nil }
        let answer = CatalogIndexShelf.answer(ordered, target: target, rows: rows, page: page)
        // An empty page is no answer of the index: a source it holds fewer
        // rows of than the rotation reckons, or a shelf it holds none of,
        // goes to archive.org instead of standing empty.
        guard !answer.docs.isEmpty else {
            Logger.library.notice("CATALOG index \(target.source, privacy: .public) shelf=\(target.shelf ?? "-", privacy: .public) page=\(page) empty of=\(answer.total), asking the source")
            return nil
        }
        Logger.library.notice("CATALOG index \(target.source, privacy: .public) shelf=\(target.shelf ?? "-", privacy: .public) page=\(page) docs=\(answer.docs.count) of=\(answer.total)")
        return answer
    }

    private func ordered(_ source: String) async -> [CatalogIndexShelf.Entry]? {
        // A kept version was an answer already, noted when it was read; a
        // listener attached since hears it from `setOnAnswered`.
        if let version, let held = kept[source], await version(source) == held.version {
            return held.ordered.isEmpty ? nil : held.ordered
        }
        let read: (version: Int, rows: [Data])?
        do {
            read = try await self.read(source)
        } catch {
            // A failed read is no answer: the source stays as unknown as before.
            Logger.library.notice("CATALOG index \(source, privacy: .public) read failed, no answer: \(FailureReason.of(error), privacy: .public)")
            return nil
        }
        // No run yet is no answer: unknown does not become "no bars".
        guard let fresh = read else {
            Logger.library.notice("CATALOG index \(source, privacy: .public) holds no run yet, no answer")
            return nil
        }
        // Neither is a run that took nothing: it notes when it asked, and the
        // version stays 0. A service without a catalogue answers through
        // `answeredWithoutIndex`.
        guard fresh.version > 0 else {
            Logger.library.notice("CATALOG index \(source, privacy: .public) took nothing yet, no answer")
            return nil
        }
        if let held = kept[source], held.version == fresh.version {
            await noteAnswered(source, entries: held.ordered)
            return held.ordered.isEmpty ? nil : held.ordered
        }
        let ordered = CatalogIndexShelf.ordered(fresh.rows.compactMap { CatalogIndexShelf.entry($0, source: source) })
        parsed += 1
        kept[source] = (fresh.version, ordered)
        // Rows of a run: the index answered for this source in this run.
        await noteAnswered(source, entries: ordered)
        return ordered.isEmpty ? nil : ordered
    }
}
