// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS


import SwiftUI
import Combine
import OSLog

/// The ONE shared home of the loaded catalog rows. Home's
/// compute() pass fills it (retry-while-empty stays there); the audiobooks
/// tab row observes the SAME store instead of loading a second time.
@MainActor
final class FreeCatalogStore: ObservableObject {
    /// The app's store: its rows live in their own database
    /// (`CatalogRowStore`), and the first reading fills them from there.
    static let shared = FreeCatalogStore(rowStore: {
        do {
            return try await CatalogRowStore.open()
        } catch {
            Logger.library.error("CATALOG rows not opened, the rows start empty: \(FailureReason.of(error), privacy: .public)")
            return nil
        }
    }, loadLater: { await CatalogSourceLoader.load(onRow: $0, gates: CatalogGates.live.onlyGutenberg) })

    typealias RowsLoad = @MainActor () async -> FreeCatalogLoader.Rows
    typealias SourcesLoad = @MainActor (CatalogSourceLoader.RowSink?) async -> CatalogSourceLoader.SourceRows

    private let rowStore: @Sendable () async -> CatalogRowStore?
    private let online: @MainActor () -> Bool
    private let loadRows: RowsLoad
    private let loadSources: SourcesLoad
    /// The later question to Gutenberg and the pause before it (`CatalogLaterAsk`).
    private let loadLater: SourcesLoad
    private let laterPause: @MainActor () async throws -> Void
    private let gutenbergAllowed: @MainActor () -> Bool
    private let enabledRows: @MainActor () -> Set<FreeCatalogLoader.Rows.Row>
    typealias IndexRun = @MainActor (CatalogRowStore) async -> Void
    private let runIndex: IndexRun

    /// A witness hands in its own database, network, loaders, switches and run of the index.
    init(rowStore: @escaping @Sendable () async -> CatalogRowStore? = { nil },
         online: @escaping @MainActor () -> Bool = { NetworkMonitor.shared.isConnected },
         loadRows: @escaping RowsLoad = { await FreeCatalogLoader.load() },
         loadSources: @escaping SourcesLoad = { await CatalogSourceLoader.load(onRow: $0) },
         loadLater: SourcesLoad? = nil,
         laterPause: @escaping @MainActor () async throws -> Void = { try await CatalogLaterAsk.wait() },
         gutenbergAllowed: @escaping @MainActor () -> Bool = { CatalogSource.gutenberg.isAllowed },
         enabledRows: @escaping @MainActor () -> Set<FreeCatalogLoader.Rows.Row> = { CatalogRowKeep.enabled(.live) },
         runIndex: @escaping IndexRun = { await CatalogIndexRun.runIfDue(store: $0) }) {
        self.rowStore = rowStore
        self.online = online
        self.loadRows = loadRows
        self.loadSources = loadSources
        self.loadLater = loadLater ?? loadSources
        self.laterPause = laterPause
        self.gutenbergAllowed = gutenbergAllowed
        self.enabledRows = enabledRows
        self.runIndex = runIndex
    }

    /// The sync access became readable after the start: the index is asked
    /// once more, and the read decides now (`CatalogIndexRun.runIfDue`).
    func indexOnceTheAccessReads() async {
        guard let store = await rowStore() else { return }
        await runIndex(store)
    }

    private var restored = false
    private var restoring: Task<Void, Never>?

    /// Whether any catalogue row stands, kept or fetched: content for a
    /// page that would otherwise wait for a fetch.
    var hasKeptRows: Bool {
        let rows = storedRows, sources = storedSourceRows
        return !(rows.discoverBooks.isEmpty && rows.tabBooks.isEmpty && rows.classical.isEmpty
                 && rows.netlabels.isEmpty && rows.musopen.isEmpty && sources.librivoxNew.isEmpty
                 && sources.librivoxPopular.isEmpty && sources.archiveBooks.isEmpty
                 && sources.gutenberg.isEmpty && sources.oldTimeRadio.isEmpty)
    }

    /// The rows the database kept, before any fetch and without a network;
    /// only into rows that are still empty and whose source is on. Once per
    /// store; a missing or unreadable database leaves them empty.
    func restore() async {
        if let restoring { return await restoring.value }
        guard !restored else { return }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            guard let rowStore = await self.rowStore() else { return }
            let stored: [CatalogRowStore.Key: [LibraryItem]]
            do {
                stored = try await rowStore.rows()
            } catch {
                Logger.library.error("CATALOG rows not read, the rows start empty: \(FailureReason.of(error), privacy: .public)")
                return
            }
            var rows = self.storedRows
            CatalogRowKeep.restore(stored, into: &rows, enabled: self.enabledRows())
            var sources = self.storedSourceRows
            CatalogRowKeep.restore(stored, into: &sources, allowed: \.isAllowed)
            self.storedRows = rows
            self.storedSourceRows = sources
            Logger.library.notice("CATALOG rows from the database: \(stored.count) rows")
        }
        restoring = task
        await task.value
        restored = true
        restoring = nil
    }

    /// Writes the rows that came whole and notes the ones that failed; a
    /// row that failed keeps what the database holds.
    private func keep(written: [CatalogRowStore.Key: [LibraryItem]], failed: [CatalogRowStore.Key: String]) async {
        guard let rowStore = await rowStore() else { return }
        let now = Date().timeIntervalSince1970 * 1000
        for (key, items) in written {
            do { try await rowStore.replace(key, items: items, atMs: now) } catch {
                Logger.library.error("CATALOG row \(key.rawValue, privacy: .public) not written: \(FailureReason.of(error), privacy: .public)")
            }
        }
        for (key, reason) in failed where written[key] == nil {
            do { try await rowStore.noteFailure(key, reason: reason, atMs: now) } catch {
                Logger.library.error("CATALOG row \(key.rawValue, privacy: .public) failure not noted: \(FailureReason.of(error), privacy: .public)")
            }
        }
    }
    /// Reading and loading cannot be separated: the getter starts the load if
    /// it has not run. A surface that reads the rows without also triggering
    /// the fetch is not expressible any more. That is why the catalogues used
    /// to appear in the music tab only after a visit to Home.
    ///
    /// The trigger asks the gate, which counts ATTEMPTS. See
    /// `CatalogLoadGate` for why an empty pass has to count as one. Asking
    /// whether CONTENT had arrived made every pass that came back empty start
    /// the next one from the next body evaluation: publish, re-render, read,
    /// start. The app kept drawing and stopped reacting to any touch.
    var rows: FreeCatalogLoader.Rows {
        startRestoreIfNeeded()
        startLoadIfNeeded()
        return storedRows
    }
    @Published private(set) var storedRows = FreeCatalogLoader.Rows()
    private(set) var loaded = false
    private var gate = CatalogLoadGate()
    /// The network, read in ONE place of this store: four gates asked the
    /// monitor each on their own, now they ask this seat.
    private var isOnline: Bool { online() }

    /// The first reading fills the rows from the database, once.
    private func startRestoreIfNeeded() {
        guard !restored, restoring == nil else { return }
        Task { await restore() }
    }

    /// Same for the source rows of the merged page.
    var sourceRows: CatalogSourceLoader.SourceRows {
        startRestoreIfNeeded()
        startSourceLoadIfNeeded()
        return storedSourceRows
    }

    private func startLoadIfNeeded() {
        // `loaded` still gates the automatic path: the harness seed fills the
        // rows WITHOUT a pass, and a pass started next to it would publish its
        // empty result over the seeded one.
        guard !loaded,
              gate.startIfNeeded(connected: isOnline) else { return }
        Task { await runLoad() }
    }

    private func startSourceLoadIfNeeded() {
        guard !sourcesLoaded,
              sourcesGate.startIfNeeded(connected: isOnline) else { return }
        Task { await runSourcesLoad() }
    }

    /// Counts the changes of the languages: a pass begun before the last one
    /// is no load of the languages chosen now.
    private var choice = 0

    /// Language change ⇒ reload on the next compute pass; the old
    /// rows stay visible until the calm-gated replacement arrives.
    func invalidateForLanguageChange() {
        choice += 1
        loaded = false
        sourcesLoaded = false
        gate.reopen()
        sourcesGate.reopen()
        // Its answer would come in the old languages, and its row would
        // count the sources as loaded.
        laterAsk?.cancel()
        laterAsk = nil
    }

    /// The merged page's source rows. Loaded on first open of the
    /// page (NOT in Home's compute pass; five extra network calls do not
    /// belong to app start for a page that may never open this session).
    @Published private(set) var storedSourceRows = CatalogSourceLoader.SourceRows()
    private(set) var sourcesLoaded = false
    private var sourcesGate = CatalogLoadGate()

    /// The error line's tap. Opens a new attempt and loads again.
    func retrySources() async {
        sourcesLoaded = false
        sourcesGate.reopen()
        await ensureSourcesLoaded()
    }

    /// The explicit pass: a page's own task, pull to refresh, the retry above.
    func ensureSourcesLoaded() async {
        guard !sourcesLoaded, isOnline,
              sourcesGate.beginExplicit() else { return }
        await runSourcesLoad()
    }

    /// The page decides its END states from these two. `sourcesLoaded`
    /// alone could not tell "still running" from "ran and found nothing",
    /// and that gap rendered as an eternal spinner (a spinner
    /// ends in content, a visible failure, or goes away. Also for an empty
    /// result). Failures publish IMMEDIATELY (tiny value); the heavy rows
    /// stay calm-gated as before.
    @Published private(set) var sourcesLoading = false
    @Published private(set) var sourcesFailures: [CatalogSource: String] = [:]

    /// A row appears AS SOON AS IT IS DONE: assigned as one package, the
    /// slowest source would decide when any of them shows.
    ///
    /// The calm gate stays (Hitch lesson). It now runs PER ROW instead of
    /// for the whole package. That is the same protection: nothing grows
    /// into a running gesture; it just no longer couples four independent
    /// rows to one moment.
    /// `fetched` are the languages (`choice`) a pass fetched the row for; nil
    /// changes the rows without a fetch. Rows of the database alone are no
    /// load: after a failed pass the next occasion asks again.
    private func publish(fetched: Int? = nil, _ apply: @escaping @MainActor (inout CatalogSourceLoader.SourceRows) -> Void) {
        ScrollCalm.run { [weak self] in
            guard let self else { return }
            var rows = self.storedSourceRows
            apply(&rows)
            self.storedSourceRows = rows
            var fresh = CatalogSourceLoader.SourceRows()
            if fetched == self.choice { apply(&fresh) }
            self.sourcesLoaded = Self.hasContent(rows) && (self.sourcesLoaded || Self.hasContent(fresh))
        }
    }

    private static func hasContent(_ rows: CatalogSourceLoader.SourceRows) -> Bool {
        !rows.librivoxPopular.isEmpty || !rows.gutenberg.isEmpty || !rows.archiveBooks.isEmpty || !rows.oldTimeRadio.isEmpty
    }

    /// The pass itself. One place, whoever started it.
    private func runSourcesLoad() async {
        sourcesLoading = true
        defer { sourcesLoading = false; sourcesGate.finish() }
        await restore()
        // A source switched off starts no load; its row goes here, not at
        // the next start.
        publish { CatalogRowKeep.clearOff(&$0, allowed: \.isAllowed) }
        let choice = choice
        let loaded = await loadSources({ [weak self] apply in
            self?.publish(fetched: choice, apply)
        })
        sourcesFailures = loaded.failures
        publish {
            $0.failures = loaded.failures
            $0.librivoxNewFailure = loaded.librivoxNewFailure
        }
        await keep(written: CatalogRowKeep.written(loaded), failed: CatalogRowKeep.failed(loaded))
        planLaterAsk()
        // The index of the signed-in Mär Sync service, once a day per source
        // (`CatalogIndexRun`); without Mär Sync nothing runs.
        if let rowStore = await rowStore() {
            let run = runIndex
            Task { await run(rowStore) }
        }
    }

    /// The later question under way or waiting for its moment.
    private var laterAsk: Task<Void, Never>?

    /// Asks Gutenberg once more, later, when it did not answer the pass
    /// (`CatalogLaterAsk`). The pass is over by then: its failure stands
    /// with its line until the row comes.
    private func planLaterAsk() {
        guard CatalogLaterAsk.isDue(source: .gutenberg, failed: sourcesFailures[.gutenberg] != nil,
                                    busy: laterAsk != nil) else { return }
        let pause = laterPause
        laterAsk = Task { [weak self] in
            do {
                try await pause()
                await self?.askGutenbergLater()
            } catch {
                Logger.library.notice("FREECAT later question dropped: \(FailureReason.of(error), privacy: .public)")
            }
            // A cancelled one may already have a successor.
            if !Task.isCancelled { self?.laterAsk = nil }
        }
    }

    /// The later question itself. Only Gutenberg's row and failure change;
    /// a pass that runs, or answered meanwhile, needs no second one. The
    /// answer takes minutes, so what holds is asked again when it is there.
    private func askGutenbergLater() async {
        guard !Task.isCancelled, isOnline, stillFails else { return }
        let choice = choice
        let row = await loadLater(nil).gutenberg
        Logger.library.notice("FREECAT later question source=gutenberg items=\(row.count)")
        guard gutenbergAllowed(), !Task.isCancelled, stillFails, !row.isEmpty else { return }
        sourcesFailures[.gutenberg] = nil
        publish(fetched: choice) {
            $0.gutenberg = row
            $0.failures[.gutenberg] = nil
        }
        await keep(written: [.gutenberg: row], failed: [:])
    }

    /// Gutenberg's failure stands and no pass is about to replace it.
    private var stillFails: Bool { !sourcesLoading && sourcesFailures[.gutenberg] != nil }

    #if DEBUG
    /// The harness DELAYS this fill to simulate the late
    /// arrival of the store after a cold start. Applied through the SAME
    /// calm-gated path as the real loader, so the journey exercises the
    /// exact publish chain (store → observing Home → row appears without a
    /// tab switch).
    func _seedForUITest(classical: [LibraryItem], freeMusic: [LibraryItem]) {
        loaded = true
        var seeded = FreeCatalogLoader.Rows()
        seeded.classical = classical
        seeded.freeMusic = freeMusic
        ScrollCalm.run { [weak self] in self?.storedRows = seeded }
    }
    #endif

    /// The single load pass. Called from compute(), never from a lazily
    /// mounted empty view's own task.
    func ensureLoaded() async {
        guard !loaded, isOnline, gate.beginExplicit() else { return }
        await runLoad()
    }

    private func runLoad() async {
        defer { gate.finish() }
        await restore()
        let choice = choice
        let fetched = await loadRows()
        // A row that failed or was cancelled keeps what was shown.
        let loadedRows = CatalogRowKeep.merge(previous: storedRows, loaded: fetched, enabled: enabledRows())
        // A partial success may NOT book the whole pass as done.
        // Measured shape: one cancelled Jamendo step returned early (silently,
        // and rightly. A cancel is no failure), the other rows filled, and
        // `loaded` then closed the gate for the whole SESSION: no row, no
        // line, no second attempt. `loaded` now means "every ENABLED row has
        // an answer" (content, a stated problem, or the source is off).
        // Whether this fetch answered every row, not what stands: a kept
        // row must not close the door on a cancelled one.
        loaded = FreeCatalogLoader.passIsComplete(fetched) && choice == self.choice
        // `loaded == false` alone did NOT reopen the door. The gate
        // still counted the cancelled pass as "attempted", so every later
        // reading surface (Music tab, library) was refused and stayed empty
        // for the whole session. The incomplete pass reopens it, bounded.
        if !loaded {
            gate.reopenForIncompletePass()
            Logger.library.notice("FREECAT pass incomplete — retry allowed (\(self.gate.incompleteRetries)/\(CatalogLoadGate.incompleteRetryLimit))")
        }
        ScrollCalm.run { [weak self] in self?.storedRows = loadedRows }
        await keep(written: CatalogRowKeep.written(fetched), failed: CatalogRowKeep.failed(fetched))
    }
}
