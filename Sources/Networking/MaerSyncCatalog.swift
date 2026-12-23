// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

/// One request of the catalogue of a Mär Sync service (addition katalog-1
/// to contract version 6): a source, a page (`after`, `count`), a delta
/// (`since`) and the tag of the same address.
nonisolated struct MaerSyncCatalogQuery: Equatable, Sendable {
    var source: String
    var after: String?
    var count: Int
    var since: Int?
    var ifNoneMatch: String?
}

/// A row as it came: its id, whether it is a deletion mark, and the row
/// itself as JSON, kept as the service wrote it.
nonisolated struct MaerSyncCatalogRow: Equatable, Sendable {
    let id: String
    let deleted: Bool
    let json: Data
}

nonisolated struct MaerSyncCatalogPage: Equatable, Sendable {
    let format: Int
    let source: String
    let version: Int
    let rows: [MaerSyncCatalogRow]
    let next: String?
    let etag: String?

    /// Reads a page; a page without its fields is unreadable, a row without
    /// an id is left out.
    static func read(_ body: Data, etag: String?) throws -> MaerSyncCatalogPage {
        guard let object = try JSONSerialization.jsonObject(with: body) as? [String: Any],
              let format = object["katalog_format"] as? Int, let source = object["quelle"] as? String,
              let version = object["version"] as? Int, let rows = object["zeilen"] as? [[String: Any]]
        else { throw MaerSyncFailure.unreadable }
        let read = try rows.compactMap { row -> MaerSyncCatalogRow? in
            guard let id = row["id"] as? String else { return nil }
            return MaerSyncCatalogRow(id: id, deleted: row["geloescht"] as? Bool ?? false,
                                      json: try JSONBody.data(row, options: [.sortedKeys]))
        }
        return MaerSyncCatalogPage(format: format, source: source, version: version, rows: read,
                                   next: object["weiter"] as? String, etag: etag)
    }
}

nonisolated enum MaerSyncCatalogAnswer: Equatable, Sendable {
    case page(MaerSyncCatalogPage)
    case unchanged
    case absent
    case gone
    case refused(Int)
    case busy(retryAfter: Int?)
}

/// The door reads the catalogue; its own protocol, so the many witnesses of
/// the transport need nothing new.
protocol MaerSyncCatalogReading: Sendable {
    func catalog(_ query: MaerSyncCatalogQuery, access: MaerSyncAccess) async throws -> MaerSyncCatalogAnswer
}

/// The sources of the index this app reads: the free catalogues of its
/// rows. Radio and the feeds of the broadcasters come later, with the rows
/// that read them.
nonisolated enum CatalogIndexSource: String, CaseIterable, Sendable {
    case librivox, archiveBuch = "archive-buch", netlabel, schellack, otr, gutenberg, musopen
}

/// One run of the index of one source: the delta from the kept version, or
/// the full state page by page. Only a whole walk is taken over, in one
/// transaction; anything else keeps the state (unknown never becomes empty).
nonisolated enum CatalogIndexRun {
    typealias Ask = @Sendable (MaerSyncCatalogQuery) async throws -> MaerSyncCatalogAnswer

    enum Outcome: Equatable, Sendable {
        case taken(version: Int), unchanged, noCatalog, later(retryAfter: Int?), nothingTaken(String)
    }

    static let pageSize = 5000
    static let format = 1
    /// A day between two runs of a source.
    static let dayMs: Double = 24 * 3_600_000
    /// How often a walk starts again when the version moves under it.
    static let walksAtMost = 3
    /// The most rows one walk holds. The service names no total; the
    /// largest source measured on 29.11.2026 was netlabel with 77 299 rows,
    /// and the ceiling lies over twice that, so a growing catalogue fits
    /// for a long time. It holds the memory, not only the loop.
    static let rowsAtMost = 200_000
    /// The most pages of one walk at a page size: the row ceiling, rounded up.
    static func pageCeiling(pageSize: Int) -> Int {
        let size = max(pageSize, 1)
        return (rowsAtMost + size - 1) / size
    }

    private enum Walk {
        case whole(version: Int, rows: [MaerSyncCatalogRow], etag: String?, address: String)
        case answer(MaerSyncCatalogAnswer)
        case moved
        /// A cursor came again, or the walk reached the ceiling.
        case endless(String)
    }

    /// How long a run that broke on the way waits for the next one.
    static let retryMs: Double = 3_600_000

    /// The address a tag belongs to: service, source, delta and page. An
    /// empty `service` names none.
    static func address(_ query: MaerSyncCatalogQuery, service: String = "") -> String {
        prefix(of: service) + "\(query.source)|\(query.since.map(String.init) ?? "-")|\(query.after ?? "-")|\(query.count)"
    }

    private static func prefix(of service: String) -> String { service.isEmpty ? "" : "\(service)|" }

    /// Whether the kept state came from this service. Versions count per
    /// service: a delta from another one's version would lie over rows and
    /// bars this service never named. A state that names no service, kept
    /// before states did, counts as this one's: read whole again, every
    /// source together would be tens of megabytes. Its next run names the
    /// service.
    static func belongs(_ state: CatalogRowStore.IndexState, to service: String) -> Bool {
        guard !service.isEmpty, let kept = state.etagAddress, namesService(kept) else { return true }
        return kept.hasPrefix(prefix(of: service))
    }

    /// An address has four parts, and the service before them when it names
    /// one; an address of a service holds no `|`.
    private static func namesService(_ address: String) -> Bool {
        address.components(separatedBy: "|").count > 4
    }

    static func run(_ source: CatalogIndexSource, store: CatalogRowStore, ask: Ask, service: String = "",
                    pageSize: Int = pageSize, nowMs: Double) async -> Outcome {
        let name = source.rawValue
        let outcome: Outcome
        // When the next run may come; nil for the day of a run that read.
        let notBefore: Double?
        do {
            let known = try await store.indexState(name).flatMap { belongs($0, to: service) ? $0 : nil }
            outcome = try await walk(source, known: known, store: store, ask: ask, service: service, pageSize: pageSize, nowMs: nowMs)
            switch outcome {
            case .taken, .unchanged: notBefore = nil
            case .later(let seconds): notBefore = nowMs + max(retryMs, Double(seconds ?? 0) * 1000)
            case .noCatalog, .nothingTaken: notBefore = nowMs + dayMs
            }
        } catch {
            outcome = .nothingTaken(FailureReason.of(error))
            notBefore = nowMs + retryMs
        }
        do { try await store.noteIndexRead(name, atMs: nowMs, notBeforeMs: notBefore) } catch {
            Logger.library.error("CATALOG index \(name, privacy: .public) read not noted: \(FailureReason.of(error), privacy: .public)")
        }
        Logger.library.notice("CATALOG index \(name, privacy: .public) \(String(describing: outcome), privacy: .public)")
        return outcome
    }

    private static func walk(_ source: CatalogIndexSource, known: CatalogRowStore.IndexState?, store: CatalogRowStore,
                             ask: Ask, service: String, pageSize: Int, nowMs: Double) async throws -> Outcome {
        let name = source.rawValue
        if let known, known.version > 0 {
            switch try await pages(name, since: known.version, tag: known, ask: ask, service: service, pageSize: pageSize) {
            case .whole(let version, let rows, let etag, let address):
                // The same version without rows is the service saying
                // nothing changed; an older one is never taken.
                if version == known.version, rows.isEmpty {
                    // Only the tag of this address is kept, for the next 304.
                    try await store.takeDelta(name, rows: [], version: version, etag: etag, etagAddress: address, atMs: nowMs)
                    return .unchanged
                }
                guard version > known.version else {
                    Logger.library.notice("CATALOG index \(name, privacy: .public) delta of version \(version) not above \(known.version), not taken")
                    return .nothingTaken("version \(version) not above \(known.version)")
                }
                try await store.takeDelta(name, rows: rows, version: version, etag: etag, etagAddress: address, atMs: nowMs)
                return .taken(version: version)
            case .answer(.gone), .answer(.refused(400)):
                // 410: older than the service answers; 400: above its
                // version, a service that was reset. Both read the full state.
                Logger.library.notice("CATALOG index \(name, privacy: .public) delta refused, the full state is read")
            case .answer(let other):
                return outcome(of: other)
            case .moved:
                return .nothingTaken("the version moved in every walk")
            case .endless(let why):
                return .nothingTaken(why)
            }
        }
        switch try await pages(name, since: nil, tag: known, ask: ask, service: service, pageSize: pageSize) {
        case .whole(let version, let rows, let etag, let address):
            // Version 0 is "no run yet", not an empty source.
            guard version > 0 else { return .nothingTaken("version 0") }
            try await store.takeFull(name, rows: rows, version: version, etag: etag, etagAddress: address, atMs: nowMs)
            return .taken(version: version)
        case .answer(let other):
            return outcome(of: other)
        case .moved:
            return .nothingTaken("the version moved in every walk")
        case .endless(let why):
            return .nothingTaken(why)
        }
    }

    private static func outcome(of answer: MaerSyncCatalogAnswer) -> Outcome {
        switch answer {
        case .unchanged: return .unchanged
        case .absent: return .noCatalog
        case .busy(let seconds): return .later(retryAfter: seconds)
        case .gone: return .nothingTaken("410 on the full state")
        case .refused(let status): return .nothingTaken("status \(status)")
        case .page: return .nothingTaken("a page where none was due")
        }
    }

    /// Walks every page of one address; starts again when the version
    /// moves between two pages. The tag goes only with the address it came
    /// with, on the first page. A cursor the walk has asked already ends it
    /// without taking anything: a service that names the same next page
    /// again would be asked without end. So does the ceiling: a page whose
    /// rows would lift the walk over `rowsAtMost` is not added, and a walk
    /// stops at the pages that ceiling allows. Reaching the ceiling says so
    /// in a line of its own, because a catalogue that outgrows it would
    /// otherwise stay old without a word.
    private static func pages(_ name: String, since: Int?, tag: CatalogRowStore.IndexState?,
                              ask: Ask, service: String, pageSize: Int) async throws -> Walk {
        for _ in 0..<walksAtMost {
            var rows: [MaerSyncCatalogRow] = []
            var version: Int?
            var after: String?
            var firstAddress = ""
            var firstTag: String?
            var moved = false
            var cursors: Set<String> = []
            var asked = 0
            repeat {
                var query = MaerSyncCatalogQuery(source: name, after: after, count: pageSize, since: since, ifNoneMatch: nil)
                if after == nil {
                    firstAddress = address(query, service: service)
                    if let tag, tag.etagAddress == firstAddress { query.ifNoneMatch = tag.etag }
                }
                let answer = try await ask(query)
                asked += 1
                guard case .page(let page) = answer else { return .answer(answer) }
                guard page.format == format else { return .answer(.refused(-page.format)) }
                if after == nil { firstTag = page.etag }
                if let version, version != page.version { moved = true; break }
                version = page.version
                guard rows.count + page.rows.count <= rowsAtMost, page.next == nil || asked < pageCeiling(pageSize: pageSize) else {
                    Logger.library.notice("CATALOG index \(name, privacy: .public) reached the ceiling of \(rowsAtMost) rows after \(asked) pages, nothing taken")
                    return .endless("the ceiling of \(rowsAtMost) rows")
                }
                rows += page.rows
                after = page.next
                if let next = page.next {
                    guard cursors.insert(next).inserted else { return .endless("a cursor came again") }
                }
            } while after != nil
            if moved { continue }
            return .whole(version: version ?? 0, rows: rows, etag: firstTag, address: firstAddress)
        }
        return .moved
    }

    /// Once a day per source; after a run that took nothing at the time it
    /// noted, whichever service it asked; for a state of another service at
    /// once otherwise.
    static func isDue(_ state: CatalogRowStore.IndexState?, service: String = "", nowMs: Double) -> Bool {
        guard let state else { return true }
        if let notBefore = state.notBeforeMs { return nowMs >= notBefore }
        guard belongs(state, to: service) else { return true }
        return nowMs - state.readAtMs >= dayMs
    }

    /// The sources whose switch is on in this app.
    @MainActor static func sources(_ gates: CatalogGates) -> [CatalogIndexSource] {
        var read: [CatalogIndexSource] = []
        if gates.librivox { read.append(.librivox) }
        if gates.archiveBooks { read += [.archiveBuch, .netlabel, .schellack, .otr] }
        if gates.gutenberg { read.append(.gutenberg) }
        if gates.musopen { read.append(.musopen) }
        return read
    }

    /// Reads every due source of the app from the signed-in service, one
    /// after the other; without Mär Sync nothing runs. A service without a
    /// catalogue is asked again only the next day. Without Mär Sync, and
    /// with a service without a catalogue, every source of archive.org has
    /// answered: there is no index whose bars could be waited for. An access
    /// that cannot be read (the device not unlocked since it started) is no
    /// answer: unknown never becomes empty, the read again on the return to
    /// the app decides (`FreeCatalogStore.indexOnceTheAccessReads`).
    /// `chosen` names the sources for a witness; the app reads its switches.
    @MainActor static func runIfDue(store: CatalogRowStore, reader: any MaerSyncCatalogReading = MaerSyncHTTP(),
                                    index: CatalogIndexShelfReader = .shared,
                                    sources chosen: [CatalogIndexSource]? = nil,
                                    read: () -> MaerSyncAccessRead = { MaerSyncAccess.read() }) async {
        let access: MaerSyncAccess
        switch read() {
        case .access(let known):
            access = known
        case .absent:
            await index.answeredWithoutIndex(CatalogIndexShelf.sources, by: "no-service")
            return
        case .unknown:
            Logger.library.notice("CATALOG index waits: access unknown")
            return
        }
        let ask: Ask = { try await reader.catalog($0, access: access) }
        await runIfDue(store: store, ask: ask, sources: chosen ?? sources(.live), index: index,
                       service: access.baseURL.absoluteString)
    }

    /// One run at a time; a start while one runs comes back at once.
    @MainActor private static var running = false

    @MainActor static func runIfDue(store: CatalogRowStore, ask: @escaping Ask, sources: [CatalogIndexSource],
                                    index: CatalogIndexShelfReader? = nil, service: String = "") async {
        guard !running else { return }
        running = true
        defer { running = false }
        for source in sources {
            let now = Date().timeIntervalSince1970 * 1000
            let state: CatalogRowStore.IndexState?
            do {
                state = try await store.indexState(source.rawValue)
            } catch {
                Logger.library.error("CATALOG index \(source.rawValue, privacy: .public) state unread: \(FailureReason.of(error), privacy: .public)")
                continue
            }
            guard isDue(state, service: service, nowMs: now) else { continue }
            let outcome = await run(source, store: store, ask: ask, service: service, nowMs: now)
            switch outcome {
            case .taken, .unchanged:
                // A whole run is the answer of its source, with its bars,
                // whether a shelf of it is shown or not.
                if CatalogIndexShelf.sources.contains(source.rawValue) {
                    await index?.answeredByRun(source.rawValue)
                }
            case .noCatalog, .later, .nothingTaken:
                break
            }
            if outcome == .noCatalog {
                // A service without a catalogue is asked again the next day,
                // not once per source.
                for other in sources where other != source {
                    do { try await store.noteIndexRead(other.rawValue, atMs: now, notBeforeMs: now + dayMs) } catch {
                        Logger.library.error("CATALOG index \(other.rawValue, privacy: .public) read not noted: \(FailureReason.of(error), privacy: .public)")
                    }
                }
                // The app's run names the app's reader; a witness without one tells nobody.
                await index?.answeredWithoutIndex(CatalogIndexShelf.sources, by: "no-catalog")
                return
            }
        }
    }
}
