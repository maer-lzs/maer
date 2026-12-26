// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Combine
import OSLog

/// Fetches and keeps the catalogue stocks, and SAYS what it is doing.
///
/// The first fetch runs on the first visit of a surface, one collection at
/// a time. Not as a block behind every surface: whoever only listens to
/// podcasts never fetches anything, and a collection nobody opens costs
/// nothing.
@MainActor
final class CatalogStockService: ObservableObject {
    static let shared = CatalogStockService()

    /// What the user is told. Every case is a sentence the surface can show;
    /// none of them is a silent wait.
    enum State: Equatable {
        case idle
        /// The Wi-Fi gate is closed. It says WHY, and that it will come.
        case waitingForWiFi
        /// Without Wi-Fi it ASKS instead of refusing, and it names the
        /// measured size so the answer can be an informed one. On the
        /// hotspot of a phone it says that this counts as cellular data.
        case asksForCellular(megabytes: Int, overHotspot: Bool)
        case loading(done: Int, total: Int)
        /// The daily delta on a whole stock: it asks only for what came
        /// after the watermark. Its own state, because "Indexing n of n"
        /// during a delta read as the whole collection indexing again
        /// after every update.
        case refreshing(Int)
        case ready(Int)
        /// WITHOUT a reason on purpose: the reason belongs in the log, the
        /// surface gets a sentence a reader can act on. A code, a URL or a
        /// task id on a page is a developer talking to himself.
        case failed
    }

    /// What a surface shows after a failed run, and while it waits after
    /// one: a kept stock goes on being told what it holds, without one the
    /// sentence of failure.
    nonisolated static func shownAfterFailure(keptCount: Int?) -> State? {
        keptCount.map { .ready($0) } ?? .failed
    }

    @Published private(set) var states: [String: State] = [:]

    private var running: Set<String> = []
    /// Collections the user allowed on cellular, for THIS session. Not
    /// persisted on purpose: a standing permission to spend a data plan
    /// would be invisible from then on.
    private var cellularAllowed: Set<String> = []
    /// The surfaces asked as a dump (no archive query) in this session: a
    /// dump's rhythm is its full re-fetch, not the daily delta.
    private var dumps: Set<String> = []
    private let store: CatalogStockStore
    /// The network, the Wi-Fi gate, the record of the gap and the clock,
    /// handed in so a witness drives the service; `shared` takes the app's.
    private let fetch: any CatalogStockFetching
    private let onWiFi: @MainActor () async -> Bool
    /// Whether the device hangs on the hotspot of a phone, for the question.
    private let onHotspot: @MainActor () async -> Bool
    private let retryDefaults: UserDefaults
    private let now: () -> Date
    /// Reads and decodes the file of a surface, and says whether it stands;
    /// handed in so a witness holds the decode and the file.
    private let decode: @Sendable (String) -> CatalogStockStore.Reading
    private let fileStands: (String) -> Bool
    /// Writes the file of a stock; handed in so a witness sees it or fails it.
    private let write: @Sendable (CatalogStock) -> Bool
    /// The switch of a source, the app's by default.
    private let allowed: (ExternalSource) -> Bool
    /// How often a stock file was decoded.
    private(set) var decodes = 0

    init(fetch: any CatalogStockFetching = LiveCatalogStockFetch(), store: CatalogStockStore = .shared,
         onWiFi: @escaping @MainActor () async -> Bool = { await NetworkStatus.mayLoadByItself() },
         onHotspot: @escaping @MainActor () async -> Bool = { await NetworkStatus.path() == .hotspot },
         retryDefaults: UserDefaults = AppStorageKeys.store, now: @escaping () -> Date = Date.init,
         decode: (@Sendable (String) -> CatalogStockStore.Reading)? = nil,
         fileStands: ((String) -> Bool)? = nil,
         write: (@Sendable (CatalogStock) -> Bool)? = nil,
         allowed: @escaping (ExternalSource) -> Bool = { ExternalSources.isAllowed($0) }) {
        self.fetch = fetch
        self.store = store
        self.onWiFi = onWiFi
        self.onHotspot = onHotspot
        self.retryDefaults = retryDefaults
        self.now = now
        self.decode = decode ?? { store.loadDiagnosed(surface: $0) }
        self.fileStands = fileStands ?? { FileManager.default.fileExists(atPath: store.file(surface: $0).path) }
        self.write = write ?? { store.save($0) }
        self.allowed = allowed
    }

    func state(_ surface: String) -> State { states[surface] ?? .idle }

    /// When the kept stock of a surface was last updated, where the quiet
    /// line says it (`CatalogStockRules.lastUpdatedLine`). Read through the
    /// held copy: the stock file is large, and the line is asked per render.
    func lastUpdated(_ surface: String, now: Date = Date()) -> Date? {
        let isReady = if case .ready = state(surface) { true } else { false }
        return CatalogStockRules.lastUpdatedLine(kept(surface)?.stock, isDump: dumps.contains(surface),
                                                 isReady: isReady, now: now)
    }

    /// The answer to the cellular question. Yes fetches now; no leaves the
    /// old way carrying the surface, exactly as before.
    func allowCellular(surface: String, archiveQuery: String?) {
        cellularAllowed.insert(surface)
        states[surface] = .idle
        Task { await ensureStock(surface: surface, archiveQuery: archiveQuery) }
    }

    /// The kept stock of a collection once it is held, nil while there is
    /// none or it still loads (`read(_:)` tells the two apart). Readers
    /// fall back to the day store, which stays the fallback rather than
    /// becoming dead code.
    func stock(_ surface: String) -> CatalogStock? { kept(surface)?.stock }

    /// The subject index of a kept stock, built once per session and
    /// surface. Shelves are answered from it instead of scanning the
    /// stock; measured, the scans were the page's whole switch time.
    func index(_ surface: String) -> CatalogStockIndex? { kept(surface)?.index }

    /// What a surface knows of its stock now, without waiting.
    func read(_ surface: String) -> KeptRead {
        if let held = kept(surface) { return .held(entries: held.stock.entries.count) }
        return KeptRead.of(heldEntries: nil, fileStands: fileStands(surface), loading: loads[surface] != nil,
                           unreadable: unreadable.contains(surface))
    }

    /// The kept stock once its read answered: a pass that builds shelves or
    /// rows waits here instead of reading a stock that still loads as none.
    func awaitStock(_ surface: String) async -> CatalogStock? {
        if let held = kept(surface) { return held.stock }
        return await loads[surface]?.value?.stock
    }

    /// Decoded once, not per read. A catalogue page reads its stock on
    /// every body evaluation, and the archive audiobooks are a 13 MB
    /// file with 75.000 entries; decoding that per render was the
    /// second half of the switch time.
    private var keptStocks: [String: (stock: CatalogStock, index: CatalogStockIndex)] = [:]
    /// The loads under way, one per surface, whoever asks first.
    private var loads: [String: Task<(stock: CatalogStock, index: CatalogStockIndex)?, Never>] = [:]
    /// Surfaces whose file stands and does not decode, until it is written again.
    private var unreadable: Set<String> = []
    /// Counts the writes per surface, so a load that read an older file holds nothing.
    private var generations: [String: Int] = [:]

    /// The held copy, or nil; a file that stands and is not held starts its
    /// load and answers nil until the load holds it.
    private func kept(_ surface: String) -> (stock: CatalogStock, index: CatalogStockIndex)? {
        // The held copy is only as good as its file. The lever that clears
        // derived stores removes the files directly, without passing
        // through here; a held copy that outlived its file would answer
        // for a stock the person just deleted, and the lever would still
        // report success. One stat call per read keeps the two in step.
        let stands = fileStands(surface)
        if let held = keptStocks[surface] {
            if stands { return held }
            keptStocks[surface] = nil
            return nil
        }
        guard stands else {
            unreadable.remove(surface)
            return nil
        }
        if loads[surface] == nil, !unreadable.contains(surface) { startLoad(surface) }
        return nil
    }

    /// Decodes the file and builds its index off the main thread; back on
    /// it the copy is held only while its file still stands, and the
    /// surfaces are told once.
    private func startLoad(_ surface: String) {
        decodes += 1
        let decode = self.decode
        let generation = generations[surface, default: 0]
        loads[surface] = Task { [weak self] in
            let loaded = await Self.readOffMain(decode, surface)
            let built = await Self.indexedOffMain(loaded.stock)
            guard let self else { return built }
            // A write since the start replaced the file this load read.
            guard self.generations[surface, default: 0] == generation else { return nil }
            self.objectWillChange.send()
            self.loads[surface] = nil
            guard self.fileStands(surface) else { return nil }
            self.writeFound(loaded, surface: surface, generation: generation)
            guard let built else {
                if loaded.file == "undecodable" { self.unreadable.insert(surface) }
                return nil
            }
            // The music works of Gutenberg, for the surfaces that ask gutendex.
            GutenbergMusic.note(built.stock)
            self.keptStocks[surface] = built
            return built
        }
    }

    /// The one read of a stock file, off the main thread, through the seam;
    /// what it found to write is written back here, on the main thread.
    private func fileRead(_ surface: String) async -> CatalogStockStore.Reading {
        let generation = generations[surface, default: 0]
        let reading = await Self.readOffMain(decode, surface)
        writeFound(reading, surface: surface, generation: generation)
        return reading
    }

    /// The heal and the setting aside a read found, through the service's
    /// own write path, only while no write came since the read began: a
    /// write in between holds the fresher stock, and the old file the read
    /// saw is gone.
    private func writeFound(_ reading: CatalogStockStore.Reading, surface: String, generation: Int) {
        // A lever that cleared the file meanwhile is not undone by a heal.
        guard generations[surface, default: 0] == generation, fileStands(surface) else { return }
        if let healed = reading.healed {
            _ = persist(healed, caller: "heal")
        } else if reading.setAside {
            store.setAside(surface: surface)
        }
    }

    @concurrent nonisolated private static func readOffMain(
        _ decode: @Sendable (String) -> CatalogStockStore.Reading, _ surface: String) async
        -> CatalogStockStore.Reading {
        decode(surface)
    }

    /// The subject index of a stock, built off the main actor: 75.000
    /// entries are a pass over every subject.
    @concurrent nonisolated private static func indexedOffMain(_ stock: CatalogStock?) async
        -> (stock: CatalogStock, index: CatalogStockIndex)? {
        stock.map { ($0, CatalogStockIndex(stock: $0)) }
    }

    /// Every write goes through here so the held copy can never outlive
    /// the file it mirrors. Internal, not private, so a witness can drive
    /// the service's own write path; the one that called itself here
    /// crashed the catalog page with a stack overflow on every write.
    func persist(_ stock: CatalogStock, caller: String = #function) -> Bool {
        keptStocks[stock.surface] = nil
        // A load under way read the file this write replaces.
        generations[stock.surface, default: 0] += 1
        loads[stock.surface] = nil
        unreadable.remove(stock.surface)
        // Measurement at the write site: the load line only sees the state
        // at start, and a writer that carries an older snapshot back to the
        // file would stay invisible without this.
        Logger.library.notice("STOCK write surface=\(stock.surface, privacy: .public) entries=\(stock.entries.count) takenAt=\(WholeNumber.logged(stock.takenAt), privacy: .public) cursor=\(stock.fetchCursor != nil ? "yes" : "no", privacy: .public) popPage=\(stock.popularityPage ?? 0) by=\(caller, privacy: .public)")
        return write(stock)
    }

    /// The runs start when the app opens, not when a page appears: every
    /// collection whose source is switched on
    /// runs through the same `ensureStock`, one after the other, with the
    /// same Wi-Fi gate and the same thirty-day rule, so a page is whole
    /// the first time it is opened. Collections with an unfinished run on
    /// this device go first.
    func startRuns(names: [String]? = nil,
                   allowed: (ExternalSource) -> Bool = { ExternalSources.isAllowed($0) }) async {
        // bearable, because a missing directory means no run has stored anything yet
        let listed = names ?? ((try? FileManager.default.contentsOfDirectory(atPath: store.folder.path)) ?? [])
        let surfaces = CatalogStockSurfaces.startOrder(known: CatalogStockSurfaces.known(inDirectoryNamed: listed))
        Logger.library.notice("STOCK start runs surfaces=\(surfaces.count)")
        // The music works of Gutenberg are known before any surface asks.
        _ = stock(CatalogSource.gutenberg.rawValue)
        for surface in surfaces {
            guard let fetch = CatalogStockSurfaces.fetch(for: surface) else {
                Logger.library.notice("STOCK \(surface, privacy: .public) has a file but no known run; skipped")
                continue
            }
            guard CatalogStockSurfaces.mayRun(surface: surface, allowed: allowed) else {
                Logger.library.notice("STOCK \(surface, privacy: .public) source is off; not started")
                continue
            }
            switch fetch {
            case .dump: await ensureStock(surface: surface, archiveQuery: nil)
            case .archive(let query): await ensureStock(surface: surface, archiveQuery: query)
            }
        }
    }

    /// Called by a surface when it appears. Does nothing when the stock is
    /// there and belongs to today.
    /// The gap after failed runs lives in `CatalogStockRetry`, per surface
    /// and across a restart, with and without a kept stock, so a fresh
    /// visit does not hammer a host that keeps failing (the measured -1004
    /// class: the same source retried within seconds and failed
    /// identically). The HOST's rest after it turned a connection away is
    /// not kept here: the courtesy gate keeps it for every way to the host,
    /// and a run that meets it waits there.
    func ensureStock(surface: String, archiveQuery: String?) async {
        if archiveQuery == nil { dumps.insert(surface) } else { dumps.remove(surface) }
        // Every way out says why, so a run that did not happen can be told
        // from one that ended without a word.
        guard !running.contains(surface) else {
            Logger.library.notice("STOCK \(surface, privacy: .public) is running already; this occasion leaves it to that run")
            return
        }
        let retry = CatalogStockRetry.load(surface: surface, defaults: retryDefaults)
        let wait = retry.wait(now: now())
        if wait > 0 {
            Logger.library.notice("STOCK \(surface, privacy: .public) waits: failed, failures=\(retry.failures) next=\(Int(wait)) s")
            // The gap outlasts a restart; the surface shows what the failure
            // showed before it: a kept stock its count, none the sentence.
            // The held stock, decoded once per session: every occasion in
            // the gap reaches here, and a stock can be 13 MB.
            states[surface] = Self.shownAfterFailure(keptCount: await awaitStock(surface)?.entries.count)
            return
        }
        let loaded = await fileRead(surface)
        let kept = loaded.stock
        // One line per surface and start, so "it indexes again after every
        // update" can be read as a file state and a verdict instead of guessed.
        let takenAt = kept.map { $0.takenAt > 0
            ? ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: $0.takenAt)) : "0" } ?? "-"
        Logger.library.notice("STOCK load surface=\(surface, privacy: .public) file=\(loaded.file, privacy: .public) entries=\(kept?.entries.count ?? 0) takenAt=\(takenAt, privacy: .public) cursor=\(kept?.fetchCursor != nil ? "yes" : "no", privacy: .public) verdict=\(CatalogStockRules.loadVerdict(kept, isDump: archiveQuery == nil), privacy: .public)")
        if let kept, !CatalogStockRules.needsRun(kept, isDump: archiveQuery == nil) {
            states[surface] = .ready(kept.entries.count)
            if Self.resumesPopularity(surface: surface, complete: CatalogStockRules.popularityIsWhole(kept)) {
                Task { await self.gatherGutenbergPopularity() }
            }
            return
        }
        // The gate sits BEFORE the fetch, and it is the same one the
        // automatic download uses. Unattended traffic never runs on the
        // user's data plan.
        if await !onWiFi() {
            // Asking beats refusing: whoever wants it on cellular may have
            // it, but only after being told what it costs. The consent is
            // per SESSION and per collection, never a standing permission
            // that nobody can see afterwards.
            guard cellularAllowed.contains(surface) else {
                // A kept stock without a resume cursor is a top-up; one with a
                // cursor is a first download that stopped, and still asks.
                if let kept, kept.fetchCursor == nil, !Self.asksAboutCellular(hasKeptStock: true) {
                    states[surface] = .ready(kept.entries.count)
                    Logger.library.notice("STOCK \(surface, privacy: .public) top-up waits for Wi-Fi, the kept stock stands")
                    return
                }
                if let megabytes = fetch.transferMegabytes(surface: surface) {
                    states[surface] = .asksForCellular(megabytes: megabytes, overHotspot: await onHotspot())
                } else {
                    states[surface] = .waitingForWiFi
                }
                Logger.library.notice("STOCK \(surface, privacy: .public) asks about cellular")
                return
            }
        }
        // The RUN belongs to the service, not to the view that happened
        // to trigger it. It used to live in the view's task: every tab
        // switch cancelled it mid-slice, and a 77k stock paid the abort
        // tax on every switch (the marker saved the progress, the decided
        // rule says the run SURVIVES inside the app). Awaiting a task's
        // value does not forward the awaiter's cancellation, so a
        // disappearing view detaches only its observer.
        if let existing = runs[surface] {
            await existing.value
            return
        }
        let run = Task { [weak self] in
            guard let self else { return }
            defer { self.runs[surface] = nil }
            self.running.insert(surface)
            defer { self.running.remove(surface) }
            do {
                if let kept {
                    try await self.refresh(kept, archiveQuery: archiveQuery)
                } else {
                    try await self.firstFetch(surface: surface, archiveQuery: archiveQuery)
                }
                // A run that ends without a failure ends the gap.
                CatalogStockRetry.none.store(surface: surface, defaults: self.retryDefaults)
            } catch {
                await self.report(error, surface: surface)
            }
        }
        runs[surface] = run
        await run.value
    }

    /// The service-owned runs, one per surface. See ensureStock.
    private var runs: [String: Task<Void, Never>] = [:]

    /// What a failed run says, and to whom.
    ///
    /// Three things went wrong here at once and they have one root: the
    /// surface printed whatever the error stringified to. A cancelled task
    /// became a red line, a `URLError -1005` became a sentence, and one
    /// NSError put its whole description on the page, including the scrape
    /// URL with its cursor token.
    private func report(_ error: Error, surface: String) async {
        // A cancelled background run is not a failure of the surface. It
        // says NOTHING on the page, and it leaves the surface in the state
        // it had. The LOG says it (a run that ended without a word cannot be
        // told from one that never ran); what it reached stays
        // on the disk for the next run.
        guard !error.isCancellation else {
            Logger.library.notice("STOCK \(surface, privacy: .public) run cancelled; what it reached stays for the next run")
            switch state(surface) {
            case .loading, .refreshing: states[surface] = .idle
            default: break
            }
            return
        }
        // The technical reason goes to the LOG. The surface gets a sentence
        // in the user's language, and never a URL, a code or a task id.
        let technical = FreeCatalog.logReason(error) ?? FailureReason.of(error)
        // Noted before the branch for a kept stock: that is the case that
        // used to ask again at every occasion without a gap.
        let moment = now()
        let retry = CatalogStockRetry.load(surface: surface, defaults: retryDefaults).failed(at: moment)
        retry.store(surface: surface, defaults: retryDefaults)
        Logger.library.error("STOCK \(surface, privacy: .public) failed: \(technical, privacy: .public) failures=\(retry.failures) next=\(Int(retry.wait(now: moment))) s")
        // And a surface that HAS content is not in total failure. Whoever
        // already holds a stock keeps being told what it holds.
        if let kept = await fileRead(surface).stock {
            states[surface] = .ready(kept.entries.count)
            return
        }
        states[surface] = .failed
    }

    private func firstFetch(surface: String, archiveQuery: String?) async throws {
        states[surface] = .loading(done: 0, total: 0)
        if let archiveQuery {
            // The run RESUMES. An app switch or a closed app costs the last
            // slice, never the run: what arrived is written down with the
            // cursor it stood at, and the next visit continues there.
            // Only an unfinished run resumes: a whole stock (the full
            // refetch every thirty days) stays as it is until the new one
            // is whole, also after a run that breaks off, and is replaced,
            // never appended to.
            let stored = await fileRead(surface).stock
            let replacesWhole = stored != nil && stored?.fetchCursor == nil
            let angefangen = replacesWhole ? nil : stored
            var entries: [CatalogStockEntry] = angefangen?.entries ?? []
            var cursor: String? = angefangen?.fetchCursor
            var total = 0
            repeat {
                let slice = try await fetch.archiveSlice(query: archiveQuery, cursor: cursor)
                entries += slice.entries
                total = max(total, slice.total)
                cursor = slice.cursor
                // Published BETWEEN slices, so the number the user sees is
                // the number that is actually in, not an estimate.
                states[surface] = .loading(done: entries.count, total: total)
                // Written down BEFORE the next slice is asked. An
                // interruption between two slices therefore keeps everything
                // that came before it.
                if cursor != nil, !replacesWhole { await keepPartial(surface: surface, entries: entries, cursor: cursor) }
            } while cursor != nil && !Task.isCancelled
            // A cancelled run must never book its torso as a whole stock:
            // finish would clear the resume mark and stamp takenAt, and the
            // thirty-day rule would hold the torso for the truth for a
            // month. The partial is already written down (with its cursor);
            // the throw lands in the cancellation branch and says nothing.
            try Task.checkCancellation()
            try await finish(surface: surface, entries: entries, previous: nil)
        } else {
            let partial = CatalogStockFetch.DumpPartial(surface: surface, directory: store.folder)
            let entries = try await fetch.gutenbergStock(partial: partial)
            states[surface] = .loading(done: entries.count, total: entries.count)
            // The unfinished file goes only once the stock it made is on the
            // disk; until then the next run reads it instead of fetching it.
            if try await finish(surface: surface, entries: entries, previous: nil) { partial.reset() }
        }
    }

    /// Only what is new. One query per day and collection.
    private func refresh(_ kept: CatalogStock, archiveQuery: String?) async throws {
        let surface = kept.surface
        // Every thirty days the whole collection comes again: the download
        // counts drift, and a run that only ADDS what is new would never
        // correct them. A failed one leaves the old stock standing.
        if CatalogStockRules.needsFullRefetch(kept) {
            try await firstFetch(surface: surface, archiveQuery: archiveQuery)
            return
        }
        // The dump has no "new since": it is only ever fetched whole, above.
        guard let archiveQuery else {
            states[surface] = .ready(kept.entries.count)
            return
        }
        states[surface] = .refreshing(kept.entries.count)
        let fresh: [CatalogStockEntry]
        if let watermark = kept.watermark {
            fresh = try await fetch.archiveSince(query: archiveQuery, watermark: watermark).entries
        } else {
            fresh = try await fetch.archiveSlice(query: archiveQuery, cursor: nil).entries
        }
        // An empty answer is a clean answer and keeps everything. That is
        // the class where a generator exited cleanly and left a dead file.
        let merged = CatalogStockRules.merged(kept.entries, with: fresh)
        try await finish(surface: surface, entries: merged, previous: kept.watermark)
    }

    /// An unfinished stock, written down so the next run continues instead
    /// of starting over. It carries the cursor, and therefore says of
    /// itself that it is not whole.
    /// Reads and writes off the main actor and is awaited, so the slices
    /// stay one after the other: the whole stock, tens of thousands of
    /// entries, was read and written on the main actor for every slice.
    private func keepPartial(surface: String, entries: [CatalogStockEntry], cursor: String?) async {
        keptStocks[surface] = nil
        // Before the write as well: a load that read the file before it must
        // not write its heal over the partial stock.
        generations[surface, default: 0] += 1
        loads[surface] = nil
        let written = await Self.partialWrittenOffMain(store: store, read: decode, surface: surface,
                                                       entries: entries, cursor: cursor)
        // Again after the await: while the write ran off the main actor,
        // `kept(_:)` may have read the file before it and held that copy,
        // or started a load of the file this write replaced.
        keptStocks[surface] = nil
        generations[surface, default: 0] += 1
        loads[surface] = nil
        Logger.library.notice("STOCK write surface=\(surface, privacy: .public) entries=\(entries.count) cursor=\(cursor != nil ? "yes" : "no", privacy: .public) by=keepPartial written=\(written)")
    }

    /// The read and write of a partial stock, off the main actor.
    @concurrent nonisolated private static func partialWrittenOffMain(
        store: CatalogStockStore, read: @Sendable (String) -> CatalogStockStore.Reading,
        surface: String, entries: [CatalogStockEntry], cursor: String?) async -> Bool {
        let reading = read(surface)
        // The writer itself, in the order of its run: an undecodable file
        // goes aside before the partial stock replaces it.
        if reading.setAside { store.setAside(surface: surface) }
        let stock = CatalogStockRules.partial(reading.stock, surface: surface,
                                              entries: entries, cursor: cursor)
        return store.save(stock)
    }

    /// Whether the stock stands on the disk now.
    @discardableResult
    private func finish(surface: String, entries: [CatalogStockEntry],
                        previous: String?) async throws -> Bool {
        guard !entries.isEmpty else {
            // Nothing fetched and nothing kept: not a stock, and above all
            // not an empty one written over a good one. Whoever HAS a stock
            // keeps being told what it holds instead of a total failure.
            // And it says so: this end left no line, and a surface that never
            // got a stock could not be told from one that never ran.
            let kept = await fileRead(surface).stock
            Logger.library.notice("STOCK \(surface, privacy: .public) run ended with no entries; kept=\(kept?.entries.count ?? 0)")
            states[surface] = kept.map { .ready($0.entries.count) } ?? .failed
            return false
        }
        var stock = await fileRead(surface).stock
            ?? CatalogStock(surface: surface, takenAt: 0, watermark: nil, entries: [])
        stock.entries = CatalogStockRules.deduplicated(entries)
        stock.takenAt = Date().timeIntervalSince1970
        stock.watermark = CatalogStockFetch.watermark(from: entries, previous: previous)
        // The run is whole, so the resume mark goes away.
        stock.fetchCursor = nil
        // A Gutenberg stock is only ever fetched whole, and its new works
        // have no count yet.
        if surface == CatalogSource.gutenberg.rawValue { stock = CatalogStockRules.renewingPopularity(stock) }
        guard persist(stock) else {
            states[surface] = .failed
            return false
        }
        states[surface] = .ready(entries.count)
        Logger.library.notice("STOCK \(surface, privacy: .public) kept \(entries.count) entries")
        // Gutenberg's popularity is not in the dump. It is gathered
        // afterwards, in the background, and NOTHING waits for it.
        if surface == CatalogSource.gutenberg.rawValue {
            Task { await self.gatherGutenbergPopularity() }
        }
        return true
    }

    /// The enumeration behind Gutenberg's shelves, page by page.
    ///
    /// It runs in the background and no surface ever waits for it: until it
    /// is through, the shelves keep asking the service exactly as before.
    /// Every page is written down before the next is asked, so an
    /// interruption costs one page rather than the run. A failure leaves
    /// what was reached standing.
    ///
    /// Serial on purpose. The cold pages are the service COMPUTING, and
    /// thirty-six at once is the shape that had another endpoint refuse the
    /// connection.
    /// Whether a run on cellular asks with the size of the whole stock: a
    /// first download yes, a top-up of a kept stock no. The top-up does not
    /// load the whole stock, and a number shown before spending a data plan
    /// may not be a guess; it waits for Wi-Fi, the kept stock stays in use.
    nonisolated static func asksAboutCellular(hasKeptStock: Bool) -> Bool { !hasKeptStock }

    /// Whether a kept stock at the start resumes the gathering of popularity:
    /// Gutenberg without its whole ranking. It ran only right after a fresh
    /// dump, so a gathering that stopped was never taken up again while the
    /// kept stock was fresh. The gathering itself checks Wi-Fi.
    nonisolated static func resumesPopularity(surface: String, complete: Bool) -> Bool {
        surface == CatalogSource.gutenberg.rawValue && !complete
    }

    func gatherGutenbergPopularity() async {
        let surface = CatalogSource.gutenberg.rawValue
        guard let start = await fileRead(surface).stock else { return }
        guard !CatalogStockRules.popularityIsWhole(start) else { return }
        guard await onWiFi() else { return }
        var page = start.popularityPage ?? 1
        var counts = start.popularity ?? [:]
        while !Task.isCancelled {
            do {
                let answer = try await fetch.gutenbergPopularityPage(page)
                counts.merge(answer.counts) { _, new in new }
                // Read, modify, write per page: a fetch of the same surface
                // may finish between two pages, and a snapshot taken before
                // the loop would carry its old entries, its old stamp and
                // its resume cursor back over the finished run. Then the
                // next start would index the whole collection again.
                guard let current = await fileRead(surface).stock,
                      !CatalogStockRules.popularityIsWhole(current) else { return }
                // The stock's own page decides: a new dump began the ranking
                // again while this page was asked, and its first pages have
                // no answer yet.
                let due = current.popularityPage ?? 1
                guard due == page else {
                    page = due
                    counts = current.popularity ?? [:]
                    continue
                }
                let stock = CatalogStockRules.withPopularity(
                    current, counts: counts, nextPage: page + 1, complete: !answer.hasMore)
                guard persist(stock) else { return }
                if !answer.hasMore {
                    Logger.library.notice("STOCK gutenberg popularity complete: \(counts.count) works")
                    return
                }
                page += 1
            } catch {
                // What was reached stays. The next run continues at the page
                // that failed, and the shelves keep asking the service until
                // the ranking is whole.
                Logger.library.error("STOCK gutenberg popularity stopped at page \(page): \(FailureReason.of(error), privacy: .public)")
                return
            }
        }
    }
}
