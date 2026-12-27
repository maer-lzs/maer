// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Combine
import OSLog

/// A book with (optional) progress. The unit the views display.
nonisolated struct LibraryEntry: Identifiable {
    let item: LibraryItem
    let progress: BookProgress?
    var id: String { item.id }
}

nonisolated enum SortOption: String, CaseIterable, Identifiable {
    case titel = "Titel"
    case autor = "Autor"
    case serie = "Serie"
    case zuletztHinzugefuegt = "Zuletzt hinzugefügt"
    case zuletztGehoert = "Zuletzt gehört"
    var id: String { rawValue }

    /// Display name (localized). The rawValue stays the stable persistence key.
    var label: String {
        switch self {
        case .titel: return String(localized: "Title")
        case .autor: return String(localized: "Author")
        case .serie: return String(localized: "Series")
        case .zuletztHinzugefuegt: return String(localized: "Recently Added")
        case .zuletztGehoert: return String(localized: "Recently Listened")
        }
    }

    /// Sensible default direction per sort type. Title/author/series
    /// alphabetically ascending (A→Z), everything time-based newest first.
    var defaultAscending: Bool {
        switch self {
        case .titel, .autor, .serie: return true
        case .zuletztHinzugefuegt, .zuletztGehoert: return false
        }
    }
}

nonisolated enum FilterOption: String, CaseIterable, Identifiable {
    case alle = "Alle"
    case unfertig = "Unfertig"
    case fertig = "Fertig"
    case heruntergeladen = "Heruntergeladen"
    var id: String { rawValue }

    /// Display name (localized). The rawValue stays the stable persistence key.
    var label: String {
        switch self {
        case .alle: return String(localized: "All")
        case .unfertig: return String(localized: "Unfinished")
        case .fertig: return String(localized: "Finished")
        case .heruntergeladen: return String(localized: "Downloaded")
        }
    }
}

/// Persistent library cache. The reason the book list still shows even fully
/// offline (e.g. after an app restart without network) instead of being empty.
/// Top-level on purpose: nested
/// in the @MainActor class it would inherit its isolation and the detached
/// background encode could not use the Codable conformance.
/// Internal (not private) so tests can write fixture caches.
nonisolated struct LibraryDiskCache: Codable, Equatable {
    let items: [LibraryItem]
    let progress: [String: BookProgress]
    /// The library the items belong to; nil when the rows do not say it
    /// (rows written before they carried it), which is unknown, not another.
    var libraryId: String? = nil
}

@MainActor
final class LibraryViewModel: ObservableObject {
    @Published var entries: [LibraryEntry] = [] {
        didSet {
            entriesStamp &+= 1
            // Rebuild the id index so per-tile lookups stay O(1).
            entriesById = Self.indexById(entries)
        }
    }

    /// Pure and tested: id → entry index; on a duplicate id the first
    /// entry wins (mirrors `first(where:)`, whose result it replaces).
    nonisolated static func indexById(_ entries: [LibraryEntry]) -> [String: LibraryEntry] {
        Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }
    /// Id → entry index. Home tiles and series navigation resolved an
    /// entry with `entries.first(where:)`. O(N) per tile per render, which on
    /// the Home page (many tiles, frequent redraws) was a needless cost. The
    /// index is rebuilt only when `entries` changes. Not @Published: it is
    /// derived from `entries`, whose own change already drives the views.
    private(set) var entriesById: [String: LibraryEntry] = [:]

    /// O(1) resolve of a loaded entry by id. The shelves are not indexed. Use
    /// `libraryItem(forId:)` when a shelf-only item must resolve too.
    func entry(id: String) -> LibraryEntry? { entriesById[id] }
    @Published var continueListening: [LibraryEntry] = []
    /// Every started title, unfiltered by the Continue age cutoff. The source
    /// Rediscover pulls its "paused" candidates from (see RebuildOutput).
    @Published var continueAll: [LibraryEntry] = []
    @Published var recentlyAdded: [LibraryEntry] = []
    @Published var isLoading = false
    /// The library was read once in this run (the local cache, or the
    /// start without a book source): its titles resolve from here on, and
    /// the widget's rows may be written from them.
    @Published private(set) var resolvedOnce = false
    @Published var errorMessage: String?
    /// The books came and their progress did not: what stands beside them.
    /// Nil while the progress shown is an answer of the server.
    @Published private(set) var progressNotice: ProgressNotice?
    /// True while the cached offline library is being shown because the server
    /// was unreachable. For a subtle UI hint instead of a hard error.
    @Published var isShowingOfflineCache = false
    /// True while further pages are still loading progressively after the first
    /// (immediately visible) page. Drives the "Loading more…" footer.
    @Published var isLoadingMore = false

    /// Resolve a loaded audiobook/local item by id. For the global
    /// Up-Next queue (render + cross-media auto-continue) and session restore.
    /// The shelves are checked too, so an item that is only on a shelf still
    /// resolves before the full grid has paged in.
    func libraryItem(forId itemId: String) -> LibraryItem? {
        shelvedEntry(id: itemId)?.item
    }

    /// The entry with its progress, from the grid or a shelf. The book page
    /// asks this: a title only on a shelf has its page before the grid
    /// has paged in.
    func shelvedEntry(id itemId: String) -> LibraryEntry? {
        // The big `entries` list resolves via the O(1) index; the two small
        // shelves stay a linear scan (an item only there still resolves).
        if let hit = entriesById[itemId] { return hit }
        for list in [continueListening, recentlyAdded] {
            if let hit = list.first(where: { $0.id == itemId }) { return hit }
        }
        return nil
    }

    /// Sort/filter are remembered in UserDefaults. So they persist across app
    /// restarts. When the user changes the sort type, the direction jumps to its
    /// sensible default (see `SortOption.defaultAscending`); the direction itself
    /// can then be flipped via the menu toggle and stays until the next sort-type
    /// change.
    @Published var sortOption: SortOption {
        didSet {
            AppStorageKeys.set(sortOption.rawValue, for: Keys.sortOption)
            notesChoice(Keys.sortOption, sortOption.rawValue)
            if !adoptingKind { sortAscending = sortOption.defaultAscending }
        }
    }
    /// True while an adoption sets the travelled kind: its default
    /// direction would go into storage and cloud over the one that came.
    private var adoptingKind = false
    /// A choice told to the cloud: the seam a witness counts.
    var notesChoice: @MainActor (String, Any?) -> Void = { UserChoiceCloudSync.shared.noteScalar(key: $0, value: $1) }
    @Published var filterOption: FilterOption {
        didSet {
            AppStorageKeys.set(filterOption.rawValue, for: Keys.filterOption)
            notesChoice(Keys.filterOption, filterOption.rawValue)
        }
    }
    @Published var sortAscending: Bool {
        didSet {
            AppStorageKeys.set(sortAscending, for: Keys.sortAscending)
            notesChoice(Keys.sortAscending, sortAscending)
        }
    }

    @objc private nonisolated func choicesAdopted(_ note: Notification) {
        let adopted = note.userInfo?["keys"] as? [String] ?? []
        guard !adopted.isEmpty else { return }
        Task { @MainActor in
            guard adopted.contains(where: { [Keys.sortOption, Keys.sortAscending,
                                             Keys.filterOption].contains($0) }) else { return }
            self.adoptTravelledSortState()
        }
    }

    /// Choice-family adoption: re-read the travelled values. The direction
    /// is read BEFORE the kind is set, and setting the kind here does not
    /// cascade its default: the cascade wrote the default into storage and
    /// cloud first, and the direction that travelled was lost. Without a
    /// travelled direction the kind takes its default, as a choice would.
    /// The derived lists recompute on their own (the memo key carries all
    /// three).
    func adoptTravelledSortState() {
        let travelledAscending: Bool? = AppStorageKeys.exists(Keys.sortAscending)
            ? AppStorageKeys.bool(Keys.sortAscending) : nil
        if let raw = AppStorageKeys.string(Keys.sortOption),
           let option = SortOption(rawValue: raw), option != sortOption {
            adoptingKind = true
            sortOption = option
            adoptingKind = false
            if travelledAscending == nil { sortAscending = option.defaultAscending }
        }
        if let travelledAscending, travelledAscending != sortAscending {
            sortAscending = travelledAscending
        }
        if let raw = AppStorageKeys.string(Keys.filterOption),
           let option = FilterOption(rawValue: raw), option != filterOption {
            filterOption = option
        }
    }

    private enum Keys {
        static let sortOption = AppStorageKeys.librarySortOption
        static let filterOption = AppStorageKeys.libraryFilterOption
        static let sortAscending = AppStorageKeys.librarySortAscending
    }

    private let provider: any AudioProvider
    private var cachedItems: [LibraryItem] = []
    private var libraryId: String?
    #if DEBUG
    /// The library whose answer was taken over last, for witnesses.
    var _testLibraryId: String? { libraryId }
    #endif
    /// Server-prebuilt "Continue"/"Recently Added" rows. Merged in `rebuild`
    /// with the already-loaded pages so the top rows are complete immediately and
    /// never get shorter while loading.
    private var librarySeed = LibrarySeed()
    /// Entries last loaded via the local provider. Cached so `rebuild`
    /// (synchronous, many callers) can append them without another async fetch.
    /// Updated in loadLibrary/refresh (always via the provider, never directly
    /// via LocalLibrary. Otherwise it gets messy).
    private var localCache: [LibraryEntry] = []
    /// The set of sources that fed the shelf when it was last mixed. The
    /// comparison that tells a real change from an announcement.
    private var secondarySignature = ""

    /// The row backend of the cache.
    private let database: MaerDatabase
    /// The one opening of the rows: every caller awaits the same task.
    private var rowsOpening: Task<LibraryRowStore?, Never>?
    /// The rows were read once in this run: before, the stock on the
    /// device is unknown, not empty (`LibraryCompleteness.emptyAnswerHolds`).
    private var rowsReadAtStart = false
    /// The library the books shown belong to: the selected one when the
    /// rows are read at the start, then the one whose answer was taken
    /// over. An empty answer is held only over books of the same library.
    private var stockLibrary: String?
    /// How many books of `stockLibrary` the rows hold that are not shown,
    /// because another library is chosen: its empty answer is held over them
    /// like over shown ones.
    private var booksNotShown = 0
    /// The rows' one write chain (`RowChain`): what they hold as far as
    /// this run knows, the mark of a start read that failed as a whole, and
    /// the serial writes. Over rows the start could not read, a write reads
    /// them first, so the diff knows what stands there; adopted is nothing
    /// of them: the rows are an image of the servers and this run's fetch is
    /// the newer image.
    private let rowChain: RowChain<LibraryDiskCache> = {
        let chain = RowChain<LibraryDiskCache>(label: "LIBROWS")
        chain.adopt = { _ in }
        return chain
    }()
    /// The cache the last save handed over, taken by the write when it runs.
    private var cacheToWrite: LibraryDiskCache?

    init(
        provider: any AudioProvider,
        database: MaerDatabase = .shared,
        upNext: PlayQueue? = nil,
        heldUnfinished: HeldUnfinished? = nil
    ) {
        self.provider = provider
        self.database = database
        self.upNext = upNext
        self.heldUnfinished = heldUnfinished

        // Important: keep `resolvedSortOption` as a local variable, don't read it
        // back via `self.sortOption`. Swift forbids any access via self on
        // classes before ALL stored properties (here: also the later
        // sortAscending) have a value.
        let resolvedSortOption: SortOption
        if let raw = AppStorageKeys.string(Keys.sortOption), let option = SortOption(rawValue: raw) {
            resolvedSortOption = option
        } else {
            resolvedSortOption = .titel
        }
        sortOption = resolvedSortOption

        if let raw = AppStorageKeys.string(Keys.filterOption), let option = FilterOption(rawValue: raw) {
            filterOption = option
        } else {
            filterOption = .alle
        }
        if AppStorageKeys.exists(Keys.sortAscending) {
            sortAscending = AppStorageKeys.bool(Keys.sortAscending)
        } else {
            sortAscending = resolvedSortOption.defaultAscending
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(choicesAdopted),
            name: .userChoicesAdopted, object: nil)
        // The Continue rows follow every listening event (a local start, a
        // pause, a takeover) at once: a local rebuild from what is loaded,
        // with the queued position layered over the server state. No
        // network, and the rebuild never bumps the revision, so no loop.
        revisionCancellable = ListeningRevision.shared.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in
                    // Nothing built yet (cold start, or a seeded harness
                    // that fills the lists directly): a rebuild before the
                    // first would blank them, so the event is kept and
                    // caught up after the first build. Once built, the rows
                    // follow, also without a server, whose library stays
                    // empty.
                    guard let self, self.catchUp.bump(loaded: self.rebuiltOnce) else { return }
                    await self.refreshContinueRows()
                }
            }
    }

    private var revisionCancellable: AnyCancellable?
    /// A listening event before the first build, caught up after it.
    private var catchUp = RevisionCatchUp()
    #if DEBUG
    /// For a witness: a listening event before the first build was heard
    /// and kept.
    var keepsRevision: Bool { catchUp.pending }
    #endif
    /// Whether the rows were built once in this run (`apply`).
    private var rebuiltOnce = false

    // MARK: - Memoized derived lists

    /// The sorted/grouped lists below are read from `body`. And the body can be
    /// re-evaluated very often (scroll, download ticks, playback state). The
    /// locale-aware sorts are far too expensive to run per evaluation, so both
    /// lists are memoized and recomputed only when one of their inputs changes.
    /// Every build assigns `entries`, so the stamp also counts the builds.
    private(set) var entriesStamp = 0
    /// What a sorted and filtered list was built for.
    nonisolated struct ListChoice: Equatable, Sendable {
        let sort: SortOption
        let ascending: Bool
        let filter: FilterOption
        /// Downloads only affect the result under the "downloaded" filter; the
        /// set hash keeps the choice stable otherwise.
        let downloadsHash: Int

        init(sort: SortOption, ascending: Bool, filter: FilterOption, downloadedIds: Set<String>) {
            self.sort = sort
            self.ascending = ascending
            self.filter = filter
            downloadsHash = filter == .heruntergeladen ? downloadedIds.hashValue : 0
        }
    }
    private struct DerivedKey: Equatable {
        var stamp: Int
        var choice: ListChoice
    }
    private func derivedKey() -> DerivedKey {
        DerivedKey(stamp: entriesStamp,
                   choice: ListChoice(sort: sortOption, ascending: sortAscending, filter: filterOption,
                                      downloadedIds: DownloadManager.shared.downloadedItemIds))
    }
    private var sortedCacheKey: DerivedKey?
    private var sortedCache: [LibraryEntry] = []
    private var groupedCacheKey: DerivedKey?
    private var groupedCache: [GridEntry] = []
    /// Cache key for `downloadedEntries`. Only the library revision and
    /// the downloaded-set identity affect it. Without this the Downloaded
    /// section filtered+sorted the WHOLE library on every render/section mount
    /// (LibraryView observes DownloadManager, so it re-renders often). An
    /// O(library size) cost in the scroll path that hitched on large libraries.
    private struct DownloadedKey: Equatable { var stamp: Int; var downloadsHash: Int }
    private var downloadedCacheKey: DownloadedKey?
    private var downloadedCache: [LibraryEntry] = []

    /// The "All Books" list, prepared by the current sort, direction and filter.
    var sortedFilteredEntries: [LibraryEntry] {
        let key = derivedKey()
        if key == sortedCacheKey { return sortedCache }
        let value = computeSortedFilteredEntries()
        sortedCacheKey = key
        sortedCache = value
        return value
    }

    /// Every book in the current sort and direction, whatever the filter:
    /// the list of a surface that has no filter of its own (All Books in
    /// the car). The stock and the sort are taken here, the sort runs off
    /// the main thread: over a large library it is a visible stall there
    /// (measured 0.4 s at 22,000 books in the simulator).
    func sortedEntriesOffMain() async -> [LibraryEntry] {
        await Self.sortedOffMain(entries: entries, sort: sortOption, ascending: sortAscending)
    }

    /// The sort of every book, off the main thread, as `groupsOffMain`.
    @concurrent nonisolated static func sortedOffMain(entries: [LibraryEntry], sort: SortOption,
                                                      ascending: Bool) async -> [LibraryEntry] {
        sortedFiltered(entries: entries, sort: sort, ascending: ascending, filter: .alle, downloadedIds: [])
    }

    /// Internal (not private) so tests can compare the memoized accessor
    /// against a fresh computation.
    func computeSortedFilteredEntries() -> [LibraryEntry] {
        Self.sortedFiltered(entries: entries, sort: sortOption, ascending: sortAscending,
                            filter: filterOption,
                            downloadedIds: DownloadManager.shared.downloadedItemIds)
    }

    /// Pure sorting/filtering core. Nonisolated so the off-main rebuild
    /// can pre-compute it over a snapshot.
    nonisolated static func sortedFiltered(
        entries: [LibraryEntry], sort: SortOption, ascending: Bool,
        filter: FilterOption, downloadedIds: Set<String>
    ) -> [LibraryEntry] {
        let filtered = entries.filter { matchesFilter($0, filter: filter, downloadedIds: downloadedIds) }

        // Each case deliberately returns the ASCENDING order. The direction is
        // then applied uniformly, instead of reasoning about it per case.
        let ascendingSorted: [LibraryEntry]
        switch sort {
        case .titel:
            ascendingSorted = filtered.sorted {
                $0.item.title.localizedCaseInsensitiveCompare($1.item.title) == .orderedAscending
            }
        case .autor:
            ascendingSorted = filtered.sorted {
                ($0.item.author ?? "").localizedCaseInsensitiveCompare($1.item.author ?? "") == .orderedAscending
            }
        case .serie:
            // The one order by series; its direction turns the series
            // around and nothing else, so no reversal after it.
            return filtered.sorted { a, b in
                seriesOrder(a.item.media?.metadata?.seriesName, a.item.title,
                            b.item.media?.metadata?.seriesName, b.item.title, ascending: ascending)
            }
        case .zuletztHinzugefuegt:
            ascendingSorted = filtered.sorted { ($0.item.addedAt ?? 0) < ($1.item.addedAt ?? 0) }
        case .zuletztGehoert:
            ascendingSorted = filtered.sorted { ($0.progress?.lastUpdate ?? 0) < ($1.progress?.lastUpdate ?? 0) }
        }
        return ascending ? ascendingSorted : ascendingSorted.reversed()
    }

    /// Filter over a downloads SNAPSHOT: non-downloadable sources (local files)
    /// are offline-available by definition. Mirrors
    /// `DownloadManager.isDownloaded` without touching main-actor state.
    nonisolated private static func matchesFilter(
        _ entry: LibraryEntry, filter: FilterOption, downloadedIds: Set<String>
    ) -> Bool {
        switch filter {
        case .alle: return true
        case .unfertig: return !(entry.progress?.countsAsFinished ?? false)
        case .fertig: return entry.progress?.countsAsFinished ?? false
        case .heruntergeladen:
            return ItemNamespace.isLocal(entry.id) || downloadedIds.contains(entry.id)
        }
    }

    /// An entry in the "All Books" grid under series sorting: either a single
    /// book or a series stack.
    nonisolated enum GridEntry: Identifiable {
        case single(LibraryEntry)
        case series(name: String, entries: [LibraryEntry])
        var id: String {
            switch self {
            case .single(let e): return e.id
            case .series(let name, _): return "series-\(name)"
            }
        }
    }

    /// The one order by series, for the list and for the stacks. The
    /// direction turns the series around and nothing else: the volumes of
    /// one series stay first to last (the name carries the sequence, "#2"
    /// before "#10"), and the books without a series stay at the end, by
    /// title.
    nonisolated static func seriesOrder(_ aSeries: String?, _ aTitle: String,
                                        _ bSeries: String?, _ bTitle: String, ascending: Bool) -> Bool {
        switch (aSeries, bSeries) {
        case let (x?, y?):
            let baseX = baseSeriesName(x) ?? x, baseY = baseSeriesName(y) ?? y
            // Case does not part a series: "Saga" and "saga" are one, and
            // their volumes stay in order.
            let byName = baseX.compare(baseY, options: [.caseInsensitive, .numeric], range: nil, locale: .current)
            if byName != .orderedSame { return (byName == .orderedAscending) == ascending }
            return x.localizedStandardCompare(y) == .orderedAscending
        case (_?, nil): return true
        case (nil, _?): return false
        case (nil, nil): return aTitle.localizedCaseInsensitiveCompare(bTitle) == .orderedAscending
        }
    }

    /// ABS series names carry the sequence in the name ("Series #2").
    /// Only the series name before it matters for grouping. Handles the
    /// known ABS quirks:
    /// - multiple series are comma-joined ("A #2, B #7") → use the FIRST
    /// - sequences can be ranges/dotted ("#1-3", "#2.5")
    /// - empty/whitespace names count as "no series"
    nonisolated static func baseSeriesName(_ raw: String?) -> String? {
        guard var name = raw?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return nil }
        // Multi-series: only segments that carry their own "#…" marker are
        // treated as separate series. A plain comma inside ONE series name
        // ("Krieg und Frieden, Band …") must not be split.
        let parts = name.components(separatedBy: ", ")
        if parts.count > 1, parts.dropFirst().allSatisfy({ $0.contains(" #") }) {
            name = parts[0]
        }
        if let range = name.range(of: #" ?#[\d.\-–]+$"#, options: .regularExpression) {
            name = String(name[..<range.lowerBound])
        }
        name = name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    /// Grouping key: case-/diacritic-insensitive so "Foundation" and
    /// "foundation" end up in the same stack; display keeps the original.
    /// The page of one series asks the same key, so it holds every book
    /// its group counted.
    nonisolated static func seriesGroupKey(_ base: String) -> String {
        base.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// sortedFilteredEntries where series with more than one book are grouped
    /// into a stack (order within: volume number, since the list already arrives
    /// sorted that way under "Series" sorting). Memoized like
    /// `sortedFilteredEntries` (two sorts + a regex per entry are far too
    /// expensive per body evaluation).
    var seriesGroupedEntries: [GridEntry] {
        let key = derivedKey()
        if key == groupedCacheKey { return groupedCache }
        let value = computeSeriesGroupedEntries()
        groupedCacheKey = key
        groupedCache = value
        return value
    }

    /// Internal (not private). See `computeSortedFilteredEntries`.
    func computeSeriesGroupedEntries() -> [GridEntry] {
        Self.seriesGrouped(entries: entries, ascending: sortAscending, filter: filterOption,
                           downloadedIds: DownloadManager.shared.downloadedItemIds)
    }

    /// Pure series-grouping core. Nonisolated for the off-main rebuild.
    nonisolated static func seriesGrouped(
        entries: [LibraryEntry], ascending: Bool,
        filter: FilterOption, downloadedIds: Set<String>
    ) -> [GridEntry] {
        var result: [GridEntry] = []
        var indexByName: [String: Int] = [:]
        // Group from the UNFILTERED (but series-sorted) list so stacks always
        // stay complete. A partially filtered stack reads like missing books.
        // The filter afterwards only decides WHICH stacks/singles appear.
        let sortedAll = entries.sorted { a, b in
            seriesOrder(a.item.media?.metadata?.seriesName, a.item.title,
                        b.item.media?.metadata?.seriesName, b.item.title, ascending: ascending)
        }
        for entry in sortedAll {
            guard let name = Self.baseSeriesName(entry.item.media?.metadata?.seriesName) else {
                result.append(.single(entry))
                continue
            }
            let key = Self.seriesGroupKey(name)
            if let idx = indexByName[key], case .series(let existingName, let existing) = result[idx] {
                result[idx] = .series(name: existingName, entries: existing + [entry])
            } else {
                indexByName[key] = result.count
                result.append(.series(name: name, entries: [entry]))
            }
        }
        func matches(_ e: LibraryEntry) -> Bool {
            matchesFilter(e, filter: filter, downloadedIds: downloadedIds)
        }
        // Single-book series render as a normal book; then apply the
        // filter: singles must match, stacks stay if ANY book matches.
        return result.compactMap { item in
            if case .series(let name, let books) = item {
                if books.count == 1 {
                    return matches(books[0]) ? .single(books[0]) : nil
                }
                return books.contains(where: matches) ? .series(name: name, entries: books) : nil
            }
            if case .single(let entry) = item {
                return matches(entry) ? item : nil
            }
            return item
        }
    }

    /// Books grouped by author, alphabetically. For browsing.
    var authorGroups: [(name: String, entries: [LibraryEntry])] { Self.authorGroups(of: entries) }

    /// Books grouped by genre. A book can appear in several genres.
    var genreGroups: [(name: String, entries: [LibraryEntry])] { Self.genreGroups(of: entries) }

    /// Pure grouping cores: static so the search deck can compute them OFF
    /// the main thread. Grouping the full stock with its ICU sorts per body
    /// evaluation freezes the first opening of the search.
    nonisolated static func authorGroups(of entries: [LibraryEntry]) -> [(name: String, entries: [LibraryEntry])] {
        var dict: [String: [LibraryEntry]] = [:]
        for entry in entries {
            dict[authorGroupName(of: entry), default: []].append(entry)
        }
        return dict
            .map { (name: $0.key, entries: $0.value.sorted {
                $0.item.title.localizedCaseInsensitiveCompare($1.item.title) == .orderedAscending
            }) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The author group a book stands in: its whole author field, or the
    /// group of the books without one.
    nonisolated static func authorGroupName(of entry: LibraryEntry) -> String {
        entry.item.author ?? String(localized: "Unknown Author")
    }

    /// Books grouped by series (`baseSeriesName`, key-folded), sorted by
    /// name. A book without a series stands in none.
    nonisolated static func seriesGroups(of entries: [LibraryEntry]) -> [(name: String, entries: [LibraryEntry])] {
        var indexByKey: [String: Int] = [:]
        var groups: [(name: String, entries: [LibraryEntry])] = []
        for entry in entries {
            guard let name = baseSeriesName(entry.item.media?.metadata?.seriesName) else { continue }
            let key = seriesGroupKey(name)
            if let index = indexByKey[key] {
                groups[index].entries.append(entry)
            } else {
                indexByKey[key] = groups.count
                groups.append((name: name, entries: [entry]))
            }
        }
        return groups.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The groups of one kind: the ONE place the books tab's page and the
    /// search deck ask.
    nonisolated static func groups(_ kind: BookGroupKind, of entries: [LibraryEntry]) -> [(name: String, entries: [LibraryEntry])] {
        switch kind {
        case .authors: return authorGroups(of: entries)
        case .series: return seriesGroups(of: entries)
        case .genres: return genreGroups(of: entries)
        }
    }

    /// The books of one group, the list its page shows: a series by the
    /// folded key its group counted under, a genre by name, an author by
    /// its group and by `AuthorMatch`, the question a typed hit asks too (so
    /// the page of an author also holds the books it wrote with others, and
    /// the group of the books without an author holds them).
    nonisolated static func books(of kind: BookGroupKind, named name: String,
                                  in entries: [LibraryEntry]) -> [LibraryEntry] {
        switch kind {
        case .authors:
            return entries.filter { authorGroupName(of: $0) == name || AuthorMatch.field($0.item.author, names: name) }
        case .series:
            let key = seriesGroupKey(name)
            return entries.filter {
                baseSeriesName($0.item.media?.metadata?.seriesName).map(seriesGroupKey) == key
            }
        case .genres:
            return entries.filter { ($0.item.media?.metadata?.genres ?? []).contains(name) }
        }
    }

    /// The same, off the main thread: the grouping and its sorts over the
    /// whole stock are a visible stall there.
    @concurrent nonisolated static func groupsOffMain(_ kind: BookGroupKind,
                                                      of entries: [LibraryEntry]) async -> [(name: String, count: Int)] {
        groups(kind, of: entries).map { (name: $0.name, count: $0.entries.count) }
    }

    nonisolated static func genreGroups(of entries: [LibraryEntry]) -> [(name: String, entries: [LibraryEntry])] {
        var dict: [String: [LibraryEntry]] = [:]
        for entry in entries {
            for genre in entry.item.media?.metadata?.genres ?? [] where !genre.isEmpty {
                dict[genre, default: []].append(entry)
            }
        }
        return dict
            .map { (name: $0.key, entries: $0.value.sorted {
                $0.item.title.localizedCaseInsensitiveCompare($1.item.title) == .orderedAscending
            }) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Pure and tested: the author-portrait tap filters the library only
    /// when the author has MORE than one work here; a single work stays a
    /// plain image without a tap.
    nonisolated static func authorFilterEnabled(workCount: Int) -> Bool {
        workCount > 1
    }

    /// Next unfinished book of the same series, sorted by sequence. Basis
    /// for the auto-play-next setting when a book ends. nil for standalone
    /// books, unknown items, or when the series is finished.
    func nextInSeries(after itemId: String) -> LibraryEntry? {
        guard let current = entry(id: itemId),
              let base = Self.baseSeriesName(current.item.media?.metadata?.seriesName) else { return nil }
        let key = Self.seriesGroupKey(base)
        let books = entries
            .filter { entry in
                Self.baseSeriesName(entry.item.media?.metadata?.seriesName)
                    .map(Self.seriesGroupKey) == key
            }
            // Full series name carries the "#…" sequence; localizedStandard
            // compares numerically ("#2" < "#10").
            .sorted {
                ($0.item.media?.metadata?.seriesName ?? "")
                    .localizedStandardCompare($1.item.media?.metadata?.seriesName ?? "") == .orderedAscending
            }
        guard let idx = books.firstIndex(where: { $0.id == itemId }) else { return nil }
        return books.dropFirst(idx + 1).first { !($0.progress?.countsAsFinished ?? false) }
    }

    /// All downloaded books, alphabetically. Its own section for a quick
    /// overview of "what can I listen to offline right now".
    var downloadedEntries: [LibraryEntry] {
        let downloads = DownloadManager.shared
        let key = DownloadedKey(stamp: entriesStamp,
                                downloadsHash: downloads.downloadedItemIds.hashValue)
        if key == downloadedCacheKey { return downloadedCache }
        // Signpost the (now rare) recompute so its cost + frequency are
        // visible in Instruments. This is the main-thread work that used to run
        // on every section mount/render.
        let signpost = PerfSignpost.downloadedRecompute()
        let value = DownloadKind.audiobooks.ordered(entries.filter { downloads.isDownloaded(itemId: $0.id) },
                                                    item: \.item)
        signpost.end()
        downloadedCacheKey = key
        downloadedCache = value
        return value
    }

    /// Guards against overlapping loads (pull-to-refresh + foreground
    /// refresh + reconnect can fire together → double rebuilds, visible hitch).
    private var loadInFlight = false
    /// A pull that arrives while a load runs must not vanish silently. It
    /// queues exactly one follow-up pass.
    private var reloadQueued = false
    /// True for the whole background reload, even with content on screen.
    /// Drives the subtle toolbar/footer indicator.
    @Published var isRefreshing = false
    /// How many loads began, counted before their first suspension: the
    /// cached render lays its disk state down only when no load of this
    /// process began until then. `loadInFlight` is set after the load's
    /// first suspension, and a load that found an empty library leaves
    /// `entries` empty, so neither tells the cached render that a fresher
    /// state is already there. A load with an available source brings its
    /// own fallback to the cache; a load without one rebuilds empty, counts
    /// all the same, and then the cached render shows nothing for the rest
    /// of the process. That is right when the source is switched off. A
    /// load while the source's access could not be read yet
    /// (`accessUnknown`, before the first unlock after a restart) does not
    /// count: the cached render may still lay its state down, and the load
    /// after the access reads replaces it.
    private var loadsBegun = 0
    /// How many loads reached the point from which they set the list, one
    /// without a source too. A refresh asks whether it moved: `loadInFlight`
    /// is off again after a load that ended meanwhile, and `loadsBegun` had
    /// already counted one that began just before the refresh.
    private var loadsReachedList = 0

    #if DEBUG
    /// Test seam: awaited by a load right after it is counted, before its
    /// first suspension; a witness runs the cached render in between (a
    /// load that began before the cached render and ends after it).
    var testAfterLoadBegan: (@MainActor () async -> Void)?
    #endif

    #if DEBUG
    /// Test seam: awaited by the cached render after its last suspension
    /// and before its second look; a witness runs a load in between.
    var testBeforeCachedApply: (@MainActor () async -> Void)?
    #endif

    #if DEBUG
    /// Test seam: awaited by a write of the rows before it writes; a
    /// witness holds the write there, or lets it fail.
    var testBeforeRowsWrite: (@MainActor () async throws -> Void)?
    #endif

    /// Cache-first (stale-while-revalidate): render the last persisted
    /// library state IMMEDIATELY at cold start, before any network round-trip;
    /// `loadLibrary` then replaces it silently. Deliberately the FULL cached
    /// state (no downloaded-filtering. That belongs to the offline FALLBACK)
    /// and no offline banner (showing the cache at start is not an offline
    /// condition). No-op when entries are already showing or no cache exists.
    /// The disk state lies down only when no load of this process began
    /// until then, asked after the last suspension: a load that ran inside
    /// the read, one that began before it and ends after it, and one that
    /// ran to its end before it (CarPlay at a cold start, then the phone)
    /// all built a fresher state or, with an available source, bring their
    /// own fallback, and the disk state must not lie down over it; a load
    /// without an available source leaves the library empty (`loadsBegun`).
    /// The read itself still runs: it is the start read of the rows.
    /// Books of another library than the chosen one are not shown.
    func showCachedLibraryIfAvailable() async {
        guard entries.isEmpty, !loadInFlight else { return }
        guard let cache = await loadDiskCache(), !cache.items.isEmpty, isOfChosenLibrary(cache) else { return }
        await reloadLocalCache()
        #if DEBUG
        await testBeforeCachedApply?()
        #endif
        guard loadsBegun == 0, entries.isEmpty, !loadInFlight else {
            Logger.library.notice("LIBRARY cached render skipped: a load of this run began loads=\(self.loadsBegun)")
            return
        }
        isShowingOfflineCache = false
        knowsProgress = true
        await rebuild(items: cache.items, progress: cache.progress)
    }

    func loadLibrary() async {
        if !provider.accessUnknown { loadsBegun += 1 }
        #if DEBUG
        await testAfterLoadBegan?()
        #endif
        // The LOCAL sources come first, and they come UNCONDITIONALLY. They
        // used to sit behind the server guard below, so a start without an
        // Audiobookshelf login collected nothing at all. Imported files and a
        // Subsonic set to audiobooks were present, available, and never asked.
        // In the same session after an import everything looked right; only
        // the next launch showed the empty library, which is why it survived
        // this long.
        await reloadLocalCache()
        resolvedOnce = true
        loadsReachedList += 1
        // No signed-in book source (serverless start). No server load,
        // and no fake offline/error state on the aggregation surfaces. What is
        // local still has to reach the list, so the rebuild runs.
        guard provider.isAvailable else {
            awaitsServer = true
            let keep = Self.keepsCacheWhileUnavailable(accessUnknown: provider.accessUnknown)
            if !keep { progressNotice = nil }
            await rebuild(items: keep ? cachedItems : [], progress: keep ? lastProgress : [:])
            return
        }
        if loadInFlight {
            reloadQueued = true
            return
        }
        loadInFlight = true
        awaitsServer = false
        let turn = serverTurn
        isRefreshing = true
        defer {
            loadInFlight = false
            isRefreshing = false
            // A pull that arrived mid-load runs one follow-up pass.
            if reloadQueued {
                reloadQueued = false
                Task { await self.loadLibrary() }
            }
        }
        // Spinner only when there is nothing on screen yet (first install /
        // no cache). With the cache-first render the network load runs silently.
        isLoading = entries.isEmpty
        errorMessage = nil
        defer { isLoading = false }
        let refreshStarted = Date()
        defer {
            // Diagnostic (keep): if the pill class reappears at GT, this line
            // names the actual duration instead of a guess.
            let elapsed = Date().timeIntervalSince(refreshStarted)
            if elapsed > 30 {
                Logger.library.notice("REFRESH long run: \(Int(elapsed))s with stock=\(self.entries.count)")
            }
        }
        do {
            // Skip the first serial round-trip: with a stored library id,
            // start progress/seed/first page immediately and only VALIDATE the
            // library list in parallel. If the stored library vanished, fall
            // back to today's resolve-then-load behavior.
            let storedId = AppStorageKeys.string(AppStorageKeys.selectedLibraryId)
            if let storedId {
                async let validationTask = librariesToValidate()
                do {
                    let full = try await loadContent(libraryId: storedId, turn: turn)
                    // Late validation: the id no longer exists → reload properly.
                    let libraries = await validationTask
                    try holds(turn)
                    if let libraries, !libraries.contains(where: { $0.id == storedId }) {
                        try await resolveAndLoad(libraries: libraries, turn: turn)
                    } else {
                        finishLoad(full: full, bookLibraries: libraries?.count)
                    }
                } catch {
                    // The direct load failed. Maybe the stored library is gone
                    // (e.g. 404). If validation can name a replacement, use it;
                    // a real offline error falls through to the cache fallback.
                    guard let libraries = await validationTask,
                          !libraries.contains(where: { $0.id == storedId }) else { throw error }
                    try await resolveAndLoad(libraries: libraries, turn: turn)
                }
            } else {
                // ONLY book libraries for the audiobook tab. Podcast libraries
                // belong to the podcast provider. The door repeats what is
                // worth repeating (`RequestRetryPolicy`).
                let libraries = try await provider.fetchLibraries()
                    .filter { !$0.isPodcast }
                try await resolveAndLoad(libraries: libraries, turn: turn)
            }
        } catch {
            // The server left while it was asked: its failure says nothing
            // about the one here now, and its stored books are gone.
            guard turn == serverTurn else {
                isLoadingMore = false
                Logger.library.notice("LIBRARY load dropped: the server left while it was asked")
                return
            }
            // Said here for every way below, since the books on screen can
            // hide it. A cancelled load is no failure.
            if !error.isCancellation {
                Logger.library.error("LIBRARY load failed: \(FailureReason.of(error), privacy: .public)")
            }
            // Whose books stand on the screen; the read of the rows sets
            // `stockLibrary` to the library of the rows.
            let shownLibrary = stockLibrary
            // Only treat real network unreachability as "offline". Another
            // error (e.g. server hang, broken format) must not wrongly show the
            // offline hint when there actually is a connection.
            let stored = await loadDiskCache()
            if let stored, !isOfChosenLibrary(stored) {
                // The books kept are those of another library: they do not
                // stand in for the chosen one, also where they were shown
                // until now, and the page says why it is empty. Books of the
                // chosen one stay on the screen: their list broke off, so it
                // was never kept.
                guard turn == serverTurn else { return isLoadingMore = false }
                let standsAlready = shownLibrary.map { isChosen($0) } ?? false
                if standsAlready {
                    // The books on the screen are the stock again, as before the load.
                    stockLibrary = shownLibrary
                    booksNotShown = 0
                }
                isShowingOfflineCache = false
                await rebuild(items: standsAlready ? cachedItems : [], progress: lastProgress)
                guard turn == serverTurn, !error.isCancellation else { return }
                errorMessage = ErrorSentence.of(error)
            } else if NetworkStatus.isOfflineError(error), let cache = stored {
                // Don't race the startup download scan. Playability/dimming of
                // the offline view depends on a complete downloaded set.
                await DownloadManager.shared.ensureScanned()
                // The server may have left during the waits: its books are
                // not the ones of whoever is here now.
                guard turn == serverTurn else { return isLoadingMore = false }
                isShowingOfflineCache = true
                knowsProgress = true
                // Offline shows the WHOLE library (last
                // cached state) + banner; titles that aren't downloaded are
                // dimmed reactively in the cells instead of being filtered out.
                await rebuild(items: cache.items, progress: cache.progress)
            } else if let cache = stored {
                guard turn == serverTurn else { return isLoadingMore = false }
                // Another error, but a cache exists: keep showing the last known
                // state, without a misleading offline hint. Including
                // clearing a leftover hint from an earlier offline load.
                isShowingOfflineCache = false
                knowsProgress = true
                // The books stay, and the page says beside them why they are
                // the kept ones.
                if !error.isCancellation { errorMessage = ErrorSentence.of(error) }
                await rebuild(items: cache.items, progress: cache.progress)
            } else {
                errorMessage = ErrorSentence.of(error)
            }
        }
    }

    /// The server's book libraries, to check the stored id beside the load
    /// over it. Nil when the server did not say; the load keeps its id.
    private func librariesToValidate() async -> [ABSLibrary]? {
        do {
            return try await provider.fetchLibraries()
                .filter { !$0.isPodcast }
        } catch {
            if !error.isCancellation {
                Logger.library.notice("LIBRARY stored id not checked: \(FailureReason.of(error), privacy: .public)")
            }
            return nil
        }
    }

    /// Resolve the library (settings choice wins, else the first) and load it.
    private func resolveAndLoad(libraries: [ABSLibrary], turn: Int) async throws {
        try holds(turn)
        let storedId = AppStorageKeys.string(AppStorageKeys.selectedLibraryId)
        guard let library = libraries.first(where: { $0.id == storedId }) ?? libraries.first else {
            errorMessage = String(localized: "No library found on the server.")
            return
        }
        // Its books stand for the chosen one, also at the next start.
        let inPlace: [String]? = if let storedId, !storedId.isEmpty, storedId != library.id { [storedId, library.id] } else { nil }
        AppStorageKeys.set(inPlace, for: AppStorageKeys.libraryInPlaceOfChosen)
        let full = try await loadContent(libraryId: library.id, turn: turn)
        finishLoad(full: full, bookLibraries: libraries.count)
    }

    /// Ends a load whose server left while it was asked.
    private func holds(_ turn: Int) throws {
        if turn != serverTurn { throw CancellationError() }
    }

    /// The one end of a load, on both ways (stored library and resolved).
    /// A full list sets the books of the device's search to what is on
    /// offer; the fast way over the stored library never did. The pass reads
    /// the rows, so it is asked once the write of this list ended. A write
    /// that failed leaves the rows and with them the search as they were.
    private func finishLoad(full: Set<String>?, bookLibraries: Int?) {
        cleanUpPerBook(full: full, bookLibraries: bookLibraries)
        if full != nil { askSearchOnceWritten() }
    }

    /// The device's search reads the rows, so it is asked once the write of
    /// the list handed over before this call has ended.
    private func askSearchOnceWritten() {
        let turn = serverTurn
        searchAsk = Task { [weak self] in
            await self?.rowChain.awaitPendingWrites()
            // The server left meanwhile: its list asks nothing any more.
            guard let self, turn == self.serverTurn else { return }
            self.fullListLoaded()
        }
    }

    /// The asking after the last list taken; readable so a witness waits for
    /// it instead of a time.
    private(set) var searchAsk: Task<Void, Never>?

    /// What follows a list that was taken: the pass of the device's search.
    /// A witness stands in for it.
    var fullListLoaded: @MainActor () -> Void = {
        if #available(iOS 27, *) { Task { await SpotlightIndex.reconcile() } }
    }

    /// The keys and rows of books that left the library go, only with a
    /// fully loaded list, only when that list is every book library of the
    /// server (`AppStorageKeys.listJudgesEveryBook`), and only by the rule
    /// of `ABSServerScope.cleanup`: on a device that knew one server every
    /// absent id after a full load of the same server, on a device that knew
    /// more only the absent ids this server owns (`ItemOwners`); otherwise a
    /// line and nothing goes. Every full list names its server's ids in the
    /// register first, also one that does not judge every book: without
    /// that, a book from before the register would never get an owner.
    /// A list that names no book cleans nothing, whatever the device held:
    /// it may hold no row of the library and still have places, speeds and
    /// bookmarks of its books, and an empty answer by mistake looks the same
    /// as an emptied library. It is no full load either, so nothing is noted.
    private func cleanUpPerBook(full validIds: Set<String>?, bookLibraries: Int?) {
        #if DEBUG
        // A load that sets off no sweep leaves none of an earlier load behind.
        keySweep = nil
        #endif
        guard let validIds else { return }
        guard !validIds.isEmpty else {
            Logger.library.notice("CLEANUP per book skipped: the list names no book")
            return
        }
        let server = AppStorageKeys.string(AppStorageKeys.absSignedInServer)
        let scope = ABSServerScope.cleanup(
            lastFullLoad: AppStorageKeys.string(AppStorageKeys.absLastFullLoadServer), current: server,
            moreThanOneServer: AppStorageKeys.bool(AppStorageKeys.absMoreThanOneServer, default: false))
        if let server { AppStorageKeys.set(server, for: AppStorageKeys.absLastFullLoadServer) }
        let shelf = ItemOwnerShelf.app
        let read = shelf?.read() ?? .fresh
        var owners = read.value ?? ItemOwners()
        var changed = server.map { owners.noteFullLoad(ids: validIds, server: $0) } ?? false
        defer { if changed { shelf?.write(owners, afterCorruptRead: read.blocksEmptySave) } }
        guard AppStorageKeys.listJudgesEveryBook(bookLibraries: bookLibraries) else {
            Logger.library.notice("CLEANUP per book skipped: book libraries=\(bookLibraries.map(String.init) ?? "unknown", privacy: .public), the list holds one")
            return
        }
        // The ids that go, decided here as a value: a load that notes its
        // ids meanwhile changes nothing a sweep already set off cleans.
        let gone: @Sendable (String) -> Bool
        switch scope {
        case .skip(let reason):
            Logger.library.notice("CLEANUP per book skipped: \(reason, privacy: .public)")
            return
        case .clean:
            gone = { AppStorageKeys.prunedByBookCleanup($0, validItemIds: validIds) }
        case .cleanOwned:
            let cleanable = server.map { owners.cleanable(absentFrom: validIds, server: $0) } ?? []
            guard !cleanable.isEmpty else {
                Logger.library.notice("CLEANUP per book skipped: more than one server signed in, none of this server's books left")
                return
            }
            Logger.library.notice("CLEANUP per book of this server only: more than one server signed in, books=\(cleanable.count)")
            gone = { cleanable.contains($0) }
        }
        // The rows live on the main actor; their entries leave here.
        CarrierRowStores.cleanupPerBookRows(where: gone)
        if owners.drop(where: gone) { changed = true }
        let settings = AppStorageKeys.storeOfThisTask
        // detached because a store sweep after the load must not die with the load's task; off the MainActor
        let sweep = Task.detached(priority: .utility) {
            AppStorageKeys.cleanupPerBookKeys(where: gone, in: settings())
        }
        #if DEBUG
        keySweep = sweep
        #else
        _ = sweep
        #endif
    }

    #if DEBUG
    /// The sweep of per-book keys the last load set off, so a witness waits
    /// for its end instead of for a clock. Nil when the last load set none off.
    private(set) var keySweep: Task<Void, Never>?
    #endif

    /// The last library id that actually loaded. The search endpoint's
    /// fallback when no explicit settings choice is stored.
    static var lastKnownLibraryId: String?

    /// Full progressive content load of one library: progress + seed in
    /// parallel, first page immediately, remaining pages quietly, disk cache
    /// only when complete. Extracted so the fast path (stored library id, no
    /// prior fetchLibraries round-trip) shares one implementation with the
    /// resolve path. Returns the ids of the fully loaded list, nil when the
    /// list stayed partial; the caller cleans up (`cleanUpPerBook`).
    private func loadContent(libraryId id: String, turn: Int) async throws -> Set<String>? {
        Self.lastKnownLibraryId = id
        // What the device held before this load, taken before a page
        // rebuilds it; nil while the rows were not read whole.
        // Books of another library are no stock of this one: its empty
        // answer is taken as it is, as before the rule (a switch to a
        // library that is really empty shows it empty).
        let heldBefore: Int? = if let stockLibrary, stockLibrary != id {
            0
        } else {
            rowsReadAtStart && !rowChain.startIncomplete ? max(cachedItems.count, booksNotShown) : nil
        }
        async let progressTask = provider.fetchAllProgress()
        // Prebuilt "Continue"/"Recently Added" rows from the server (one small
        // request). So the top rows are complete IMMEDIATELY, regardless of
        // which page a started book is on.
        async let seedTask = provider.fetchLibrarySeed(libraryId: id)

        // Progressive loading: show the first page immediately, append the
        // rest page by page in the background. All client-side functions
        // (sort, filter, series stacks, search) work on what is already
        // loaded and complete themselves as more pages arrive.
        let pageSize = 50
        let first = try await provider.fetchLibraryItemsPage(libraryId: id, limit: pageSize, page: 0)
        let fetchedProgress: [String: BookProgress]?
        var wasCancelled = false
        do {
            fetchedProgress = try await progressTask
        } catch {
            Logger.library.error("LIBRARY progress failed, last known kept: \(FailureReason.of(error), privacy: .public)")
            fetchedProgress = nil
            wasCancelled = error.isCancellation
        }
        try holds(turn)
        if fetchedProgress == nil, !knowsProgress {
            await readStoredProgress()
            try holds(turn)
        }
        let progress = ProgressAnswer.of(fetchedProgress, known: lastProgress)
        if !wasCancelled { progressNotice = fetchedProgress == nil ? .of(known: progress) : nil }
        if let fetchedProgress {
            knowsProgress = true
            noteServerAnswer(fetchedProgress)
        }
        let answeredSeed: LibrarySeed
        do {
            answeredSeed = try await seedTask
        } catch {
            // The start rows fall back to the pages; the line says why.
            Logger.library.notice("LIBRARY seed failed, rows from the pages: \(FailureReason.of(error), privacy: .public)")
            answeredSeed = LibrarySeed()
        }
        try holds(turn)
        // The answer's start rows, library and online state are taken over
        // only by a rebuild of this answer: a held empty answer leaves the
        // rows of the shown books for every later rebuild.
        func takeOverAnswer() {
            librarySeed = answeredSeed
            libraryId = id
            stockLibrary = id
            booksNotShown = 0
            isShowingOfflineCache = false
        }
        var accumulated = first.items
        let total = first.total
        var distinct: Int { Set(accumulated.map(\.id)).count }
        // After each page the one rule says whether to ask the next.
        var step = LibraryCompleteness.afterPage(distinctBefore: 0, distinctAfter: distinct,
                                                 pageCount: first.items.count, pageSize: pageSize, total: total)
        // Render partial pages ONLY when nothing is on screen yet (fresh install
        // / no cache). There a fast first page beats a blank wait, and the grid
        // only grows. With a cache already showing the full library, a partial
        // page would SHRINK the grid (221 → 50 → …) and flash: skip the partial
        // rebuilds and publish once at the end instead.
        let renderPartialPages = entries.isEmpty
        if renderPartialPages {
            takeOverAnswer()
            await rebuild(items: accumulated, progress: progress)
            isLoadingMore = step == .askMore
        }
        isLoading = false   // first view is ready — spinner off, rest loads quietly

        // Append the remaining pages (in the same load). A network drop
        // mid-load keeps what is already shown instead of jumping to the
        // offline fallback. Intermediate rebuilds are throttled (only every
        // 3rd page). A guaranteed final rebuild afterwards keeps the result
        // identical but saves intermediate work.
        var page = 1
        do {
            while step == .askMore {
                let next = try await provider.fetchLibraryItemsPage(
                    libraryId: id, limit: pageSize, page: page)
                let before = distinct
                accumulated += next.items
                step = LibraryCompleteness.afterPage(distinctBefore: before, distinctAfter: distinct,
                                                     pageCount: next.items.count, pageSize: pageSize, total: total)
                if step == .stalled {
                    Logger.library.error("LIBRARY page \(page) brought no new book, loading stops ids=\(distinct) total=\(total == LibraryCompleteness.unknownTotal ? -1 : total)")
                }
                page += 1
                if renderPartialPages, page % 3 == 0 {
                    try holds(turn)
                    await rebuild(items: accumulated, progress: progress)
                }
            }
        } catch {
            // Abort while loading more: what came goes over what is shown
            // (`LibraryCompleteness.shown`), and is neither kept nor handed
            // to the cleanup.
            Logger.library.error("LIBRARY page \(page) failed, the list stays partial: \(FailureReason.of(error), privacy: .public)")
        }
        try holds(turn)
        // An empty whole answer over books the device held keeps them
        // shown, and is neither kept nor handed to the cleanup.
        if LibraryCompleteness.isWhole(step),
           LibraryCompleteness.emptyAnswerHolds(listed: distinct, heldBefore: heldBefore) {
            isLoadingMore = false
            Logger.library.notice("LIBRARY whole list empty over held=\(heldBefore ?? -1): not kept, no cleanup")
            return nil
        }
        // The final rebuild. A list that stayed partial goes over the shown
        // stock of this library, never in its place; the books of another
        // library are no stock of this one.
        let ownStock = stockLibrary == nil || stockLibrary == id ? cachedItems : []
        takeOverAnswer()
        await rebuild(items: LibraryCompleteness.shown(step, loaded: accumulated, held: ownStock), progress: progress)
        isLoadingMore = false
        try holds(turn)

        Task { await prefetchAllCovers() }
        // Only persist and hand out ids with a FULLY loaded list. Otherwise
        // a partial list would overwrite the good offline cache, or (cleanup)
        // wrongly delete per-book keys of not-yet-loaded books.
        guard LibraryCompleteness.isWhole(step) else {
            Logger.library.notice("LIBRARY list not whole ids=\(distinct) total=\(total == LibraryCompleteness.unknownTotal ? -1 : total): not kept, no cleanup")
            return nil
        }
        // A progress that neither the server nor the rows gave is not
        // written over the stored one; the next load writes both.
        if knowsProgress {
            saveLibraryDiskCache(items: accumulated, progress: progress)
        } else {
            Logger.library.notice("LIBRARY list not kept: neither the server nor the rows gave a progress")
        }
        return Set(accumulated.map(\.id))
    }

    /// After a restart from the beginning, clear the 'finished' flag in the
    /// LOCAL library state so the grid + detail page stop showing it as played
    /// immediately (the server was already cleared via the player's progress
    /// sync). Progress resumes normally from 0.
    func markUnfinishedLocally(itemId: String) {
        let fresh = BookProgress(fraction: 0, isFinished: false,
                                 lastUpdate: Date().timeIntervalSince1970 * 1000, currentTime: 0)
        func clear(_ list: inout [LibraryEntry]) {
            if let i = list.firstIndex(where: { $0.id == itemId }),
               list[i].progress?.countsAsFinished == true {
                list[i] = LibraryEntry(item: list[i].item, progress: fresh)
            }
        }
        clear(&entries)
        clear(&continueListening)
        clear(&continueAll)
        clear(&recentlyAdded)
    }

    /// Silently refreshes only the progress data (bars, "Continue"), without
    /// reloading the whole book list or showing a spinner. Called e.g. when the
    /// app returns to the foreground.
    func refreshProgress() async {
        guard !cachedItems.isEmpty, !loadInFlight else { return }
        let startLibrary = libraryId
        let turn = serverTurn
        let loads = loadsReachedList
        // Asked before the rebuild and again after it: a load brings a newer
        // list than this answer, and its rows and its search stay.
        func stillHolds() -> Bool {
            let holds = turn == serverTurn
                && Self.refreshStillHolds(startLibrary: startLibrary, nowLibrary: libraryId,
                                          loadInFlight: loadInFlight || loads != loadsReachedList)
            if !holds {
                Logger.library.notice("LIBRARY refresh dropped: the library changed or a load began during its wait")
            }
            return holds
        }
        let progress: [String: BookProgress]
        do {
            // A failure throws to the catch below and keeps the known state;
            // an answer is taken as it is (the rule's fallback has nothing to do here).
            progress = try await provider.fetchAllProgress()
        } catch {
            // Offline/error: keep the last known state instead of wiping it.
            Logger.library.notice("LIBRARY progress refresh failed, last known kept: \(FailureReason.of(error), privacy: .public)")
            if stillHolds(), !error.isCancellation, !NetworkStatus.isOfflineError(error) { progressNotice = .of(known: lastProgress) }
            return
        }
        // Also refresh the item list itself (silently, no spinner): freshly
        // added books and edited metadata (e.g. series) would otherwise only
        // show up after a cold start. refreshProgress used to rebuild from
        // the stale cached items.
        var items = cachedItems
        var tookList = false
        var fresh: [LibraryItem]?
        if let libraryId {
            do {
                fresh = try await provider.fetchLibraryItems(libraryId: libraryId)
            } catch {
                Logger.library.notice("LIBRARY refresh items failed, cached kept: \(FailureReason.of(error), privacy: .public)")
            }
        }
        if let fresh {
            // Plausibility (like loadContent only persisting a COMPLETE load): a
            // foreground refresh must not shrink the visible library on a partial
            // 2xx answer. And this result is even persisted to the disk cache.
            // Accept the fresh list only when it is not smaller than the cache.
            #if DEBUG
            let cachedCount = cachedItems.count
            if fresh.count < cachedCount {
                Logger.library.debug("ABS refreshProgress: fresh=\(fresh.count) < cached=\(cachedCount) → keeping cached (implausible shrink)")
            }
            #endif
            items = Self.plausibleFreshItems(fresh, cached: cachedItems)
            tookList = items == fresh
        }
        guard stillHolds() else { return }
        isShowingOfflineCache = false
        // The list came: the failure of the load before is over.
        if tookList { errorMessage = nil }
        progressNotice = nil
        knowsProgress = true
        noteServerAnswer(progress)
        await rebuild(items: items, progress: progress)
        guard stillHolds() else { return }
        saveLibraryDiskCache(items: items, progress: progress)
        if tookList { askSearchOnceWritten() }
    }

    /// Whether a library without an available source keeps its cache: yes
    /// while the access cannot be read (the client has no token then, and
    /// the books were gone until it read again); a device without a source
    /// builds empty.
    nonisolated static func keepsCacheWhileUnavailable(accessUnknown: Bool) -> Bool { accessUnknown }

    /// Whether a refresh may build and save after its waits: only for the
    /// library it began with and while no full load runs. Otherwise the
    /// answer of the library before went over the new one.
    nonisolated static func refreshStillHolds(startLibrary: String?, nowLibrary: String?, loadInFlight: Bool) -> Bool {
        startLibrary == nowLibrary && !loadInFlight
    }

    /// ABS hardening (pure, tested): accept a silent foreground re-fetch only
    /// when it is not SMALLER than the cache. A partial/hiccuped answer must not
    /// shrink (and then persist) the visible library. Real growth is taken as is.
    /// (A genuine server-side deletion needs an explicit path, not a quiet
    /// foreground shrink. Flagged for a decision, not given a back door here.)
    nonisolated static func plausibleFreshItems(_ fresh: [LibraryItem], cached: [LibraryItem]) -> [LibraryItem] {
        fresh.count >= cached.count ? fresh : cached
    }

    /// A title was taken off (or returned to) the Continue rows.
    /// Purely local. Rebuild from what is already loaded, no server round trip
    /// for a decision the user just made on this device.
    func refreshContinueRows() async {
        // A newer rebuild parked behind a running one keeps its items; the
        // event only merges its progress. Rebuilt from the running one's
        // items, it replaced the parked newer list with the older one.
        if let parked = pendingRebuild {
            pendingRebuild = (parked.items, Self.progressMerged(parked.progress, newer: lastProgress))
            return
        }
        await rebuild(items: cachedItems, progress: lastProgress)
    }

    /// Two states of progress, merged entry by entry, the newer one winning.
    nonisolated static func progressMerged(_ base: [String: BookProgress],
                                           newer other: [String: BookProgress]) -> [String: BookProgress] {
        base.merging(other) { kept, offered in offered.lastUpdate > kept.lastUpdate ? offered : kept }
    }

    /// The stand this device holds for a book now: what the player wrote at
    /// its last play, pause or stop (a switch to another book stops it), or
    /// the server's answer. The rows show it only after their next rebuild.
    func knownStand(of itemId: String) -> Double? { lastProgress[itemId]?.currentTime }

    /// A position this device just wrote (to the server or into the queue):
    /// the Continue rows learn the moment NOW, not at the next server
    /// refresh. Only the held state changes here; the rebuild follows the
    /// listening revision (play, pause, stop), never a tick.
    func noteLocalProgress(itemId: String, currentTime: Double, duration: Double, isFinished: Bool) {
        guard cachedItems.contains(where: { $0.id == itemId }) else { return }
        let known = lastProgress[itemId]
        let fraction: Double
        if isFinished {
            fraction = 1
        } else if duration > 0 {
            fraction = min(1, max(0, currentTime / duration))
        } else {
            fraction = known?.fraction ?? 0
        }
        let written = BookProgress(fraction: fraction, isFinished: isFinished,
                                   lastUpdate: Date().timeIntervalSince1970 * 1000,
                                   currentTime: currentTime)
        lastProgress[itemId] = written
        // What this device wrote is the baseline too: a book finished here
        // is not taken out again by the next answer that says the same.
        answeredProgress[itemId] = written
    }

    /// A server item + (server/local) progress + queued updates → a
    /// display-ready `LibraryEntry`. Extracted so both the full list and the
    /// seed rows (Continue/Recently Added) are prepared exactly the same way.
    nonisolated static func makeEntry(item: LibraryItem,
                                      progress: [String: BookProgress],
                                      queued: [String: SyncQueue.PendingUpdate]) -> LibraryEntry {
        var p = progress[item.id]
        // For MULTI-FILE books the client deliberately sends no server
        // `progress`/`duration` (an explicit 0 would clobber existing server
        // progress). So the server fraction FREEZES while `currentTime` keeps
        // advancing. The authoritative value is `currentTime` over the LOCALLY
        // known total duration. Recompute it whenever both are known and the
        // book is not finished. Previously this only ran for a ~0 server
        // fraction, so a frozen non-zero fraction (e.g. 0.10) was shown stale.
        // Non-regression: single-file books have currentTime/duration equal to
        // the server fraction (unchanged); `isFinished` is preserved (no
        // un-finish); no local duration → keep the server fraction (not 0).
        if let existing = p, !existing.isFinished,
           let time = existing.currentTime, time > 0,
           let duration = item.media?.duration, duration > 0 {
            let recomputed = min(max(time / duration, 0), 1)
            #if DEBUG
            if abs(existing.fraction - recomputed) > 0.02 {
                Logger.library.log("TF1 progress \(LogId.of(item.id), privacy: .public): server=\(existing.fraction) currentTime=\(time) duration=\(duration) → \(recomputed)")
            }
            #endif
            p = BookProgress(
                fraction: recomputed,
                isFinished: existing.isFinished,
                lastUpdate: existing.lastUpdate,
                currentTime: time
            )
        }
        // Layer not-yet-sent (queued) updates OVER the server state. Otherwise
        // the library shows the old state until the flush, which looks like
        // progress loss. An update the flush drops because the server is
        // further ahead is not shown (`SyncRules.queuedFate`).
        if let q = queued[item.id],
           SyncRules.queuedFate(queuedTime: q.currentTime, queuedIsFinished: q.isFinished,
                                duration: q.duration, server: progress[item.id], queuedAtMs: q.queuedAt,
                                sent: SyncRules.DeviceStand(ListeningStore.flushed(item.id)),
                                overFinished: q.overFinished == true,
                                goesOver: q.goesOver) != .drop {
            let duration = q.duration > 0 ? q.duration : (item.media?.duration ?? 0)
            p = BookProgress(
                fraction: duration > 0 ? min(max(q.currentTime / duration, 0), 1) : (p?.fraction ?? 0),
                isFinished: q.isFinished,
                lastUpdate: q.queuedAt ?? p?.lastUpdate ?? 0,
                currentTime: q.currentTime
            )
        }
        // The person's "counts as played" tail, answered against this book's
        // duration. Read only; the server flag and the fraction stay as they are.
        return LibraryEntry(item: item, progress: p?.judged(duration: item.media?.duration,
                                                            tail: PlayedTail.seconds(forItemId: item.id)))
    }

    /// Progress used by the last rebuild, and what a rebuild without a fresh
    /// server answer keeps (otherwise all bars and Continue would blank out).
    private var lastProgress: [String: BookProgress] = [:]
    /// Whether `lastProgress` rests on an answer of the server or on the
    /// rows. Before, it may hold nothing or only what played since the
    /// start, and is written over no stored progress.
    private var knowsProgress = false
    /// What the server's last answer of this run said, with what this device
    /// wrote since: the baseline a new answer is compared with. A rebuild
    /// from the disk cache never sets it, since the cache knows no account.
    private var answeredProgress: [String: BookProgress] = [:]

    /// The Up Next a book finished on the server leaves; none for a model
    /// built without one.
    private let upNext: PlayQueue?
    /// The books the last answer named as not finished, across starts; a
    /// model built without it compares only within its run.
    private let heldUnfinished: HeldUnfinished?

    /// The server left the device (`AuthViewModel.forgetFormerServer`): the
    /// books it held unfinished are no baseline for the next server or
    /// account, neither the set kept across starts nor this run's answer.
    func forgetHeldUnfinished() {
        heldUnfinished?.forget()
        lastProgress = [:]
        progressNotice = nil
        // The rows are of the one who left: nothing in them is missing here.
        knowsProgress = true
        answeredProgress = [:]
    }

    /// Counts the servers and accounts that left (`forgetServer`). What was
    /// asked for before one left names the former account's books and is
    /// neither shown nor kept.
    private var serverTurn = 0
    /// No server answered for the books since the last one left, or since
    /// a load found none signed in (`loadIfServerCame`).
    private var awaitsServer = false

    /// The server left the device: its books leave the lists, the start
    /// rows and the stored stock, and with them what a rebuild would show
    /// again. The books of the other sources stay.
    func forgetServer() async {
        serverTurn += 1
        awaitsServer = true
        let former = Set((cachedItems + librarySeed.continueListening + librarySeed.recentlyAdded).map(\.id))
        forgetHeldUnfinished()
        cachedItems = []
        librarySeed = LibrarySeed()
        libraryId = nil
        stockLibrary = nil
        booksNotShown = 0
        pendingRebuild = nil
        Self.lastKnownLibraryId = nil
        isShowingOfflineCache = false
        // At once, not when a scroll rests: these books are no one's here.
        entries.removeAll { former.contains($0.id) }
        continueListening.removeAll { former.contains($0.id) }
        continueAll.removeAll { former.contains($0.id) }
        recentlyAdded.removeAll { former.contains($0.id) }
        // On its way until it landed, so the next server's list is written
        // even when it equals the former.
        saveLibraryDiskCache(items: [], progress: [:])
        await rebuild(items: [], progress: [:])
    }

    /// Loads the library of a server that came while the app runs: after a
    /// sign-in within the app nothing else asks it. Nothing to do while no
    /// server is signed in, or when a load asked meanwhile.
    func loadIfServerCame() async {
        guard awaitsServer, provider.isAvailable else { return }
        await loadLibrary()
    }

    /// Started titles outside the server library. Resolved
    /// HERE because the item lookup is main-actor bound, then handed to the
    /// off-main rebuild as plain data.
    @MainActor
    static func continueExtras() -> [LibraryEntry] {
        ContinueSources.started(positions: ListeningStore.positions(),
                                serverKnows: [])
            .compactMap { extra in
                guard let item = AppSession.shared.playableItem(forId: extra.id) else { return nil }
                // `isStarted` reads the FRACTION, so it needs a duration.
                // With one from the mark it is exact, without one the entry
                // counts as barely started instead of silently dropping out.
                let fraction = extra.duration > 0
                    ? min(max(extra.position / extra.duration, 0), 1) : 0.01
                return LibraryEntry(
                    item: item,
                    progress: BookProgress(fraction: fraction, isFinished: false,
                                           lastUpdate: extra.updatedAtMs,
                                           currentTime: extra.position))
            }
    }

    /// Everything the off-main rebuild computation needs, as a value snapshot.
    nonisolated struct RebuildInput: Sendable {
        let items: [LibraryItem]
        let progress: [String: BookProgress]
        let queued: [String: SyncQueue.PendingUpdate]
        let localCache: [LibraryEntry]
        let seedContinue: [LibraryItem]
        let seedRecent: [LibraryItem]
        let sort: SortOption
        let ascending: Bool
        let filter: FilterOption
        let downloadedIds: Set<String>
        /// Per-item "not under Continue any more" markers.
        var hiddenMarkers: [String: Double] = [:]
        /// Started titles OUTSIDE the server library.
        /// Local sideloads and catalog works, resolved by the caller (their
        /// item lookup is main-actor bound).
        var continueExtras: [LibraryEntry] = []
    }

    nonisolated struct RebuildOutput: Sendable {
        let entries: [LibraryEntry]
        let continueListening: [LibraryEntry]
        /// EVERY started title, including the ones the age cutoff removes from
        /// the row above. Rediscover's "paused" source feeds from this. It
        /// draws exactly the entries Continue drops, so the cutoff MOVES a
        /// title from one row to the other instead of erasing it from both.
        let continueAll: [LibraryEntry]
        let recentlyAdded: [LibraryEntry]
        let sorted: [LibraryEntry]
        let grouped: [GridEntry]
        /// What `sorted` and `grouped` were built for: the choice of the
        /// input, which may have moved since.
        let choice: ListChoice
    }

    /// The order of the rows by a moment, newest first, and at the same
    /// moment by id: the rows sort the values of a dictionary, and two
    /// titles with one moment came in a changing order.
    nonisolated static func newestFirst(_ aTime: Double, _ aId: String, _ bTime: Double, _ bId: String) -> Bool {
        aTime != bTime ? aTime > bTime : aId < bId
    }

    /// The expensive part of a rebuild. makeEntry over every item, the
    /// Continue/Recently unions and sorts, AND the memoized derived lists. Runs
    /// OFF the main actor over the snapshot; the main actor only assigns.
    nonisolated static func computeRebuild(_ input: RebuildInput) -> RebuildOutput {
        let combined = input.items.map {
            makeEntry(item: $0, progress: input.progress, queued: input.queued)
        }
        // Always mix in local files (preloaded via their provider). Regardless
        // of server status, they are offline available by definition.
        let entries = combined + input.localCache

        // Continue/Recently as the union of the already-loaded pages AND the
        // server seed. So both rows are complete immediately and never get
        // shorter while loading progressively. Already-loaded entries win
        // (fresher progress).
        let byId = Dictionary(combined.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        var continueById: [String: LibraryEntry] = [:]
        // Ask the won source, not the raw one. A frozen cached zero
        // must not delete a book from the row it belongs in.
        func started(_ e: LibraryEntry) -> Bool {
            ContinueSources.isStarted(
                serverSaysStarted: e.progress?.isStarted ?? false,
                flushed: ListeningStore.flushed(e.id),
                finished: e.progress?.countsAsFinished ?? false)
        }
        for e in combined where started(e) { continueById[e.id] = e }
        for item in input.seedContinue where byId[item.id] == nil {
            let e = makeEntry(item: item, progress: input.progress, queued: input.queued)
            if started(e) { continueById[e.id] = e }
        }
        // The row takes the OTHER classes too: locally sideloaded books and
        // catalog works keep their position in the same second-backup. One
        // collection, so the next class plugs in.
        // Dedupe: the SERVER identity leads. A downloaded ABS book stays one
        // entry, local sideloads are their own identity.
        for extra in input.continueExtras where byId[extra.id] == nil && continueById[extra.id] == nil {
            continueById[extra.id] = extra
        }
        let continueAll = continueById.values
            .sorted { newestFirst($0.progress?.lastUpdate ?? 0, $0.id, $1.progress?.lastUpdate ?? 0, $1.id) }
        // Continue is the row of ALL started books. A book left lying
        // for four weeks is exactly what is to be continued, not "gone from
        // Continue". Capping (display) and culling (stock) are two different
        // operations. This row caps and never culls.
        // Rediscover keeps feeding from continueAll with its own
        // threshold. The overlap is WANTED (one row answers "what did I
        // start?", the other "what did I forget?").
        // The manual hide gesture (ContinueHidden) stays untouched.
        let continueListening = continueAll
            .filter { entry in
                !ContinueHidden.isHidden(id: entry.id,
                                         lastUpdate: entry.progress?.lastUpdate ?? 0,
                                         markers: input.hiddenMarkers)
            }

        var recentById = byId
        for item in input.seedRecent where recentById[item.id] == nil {
            recentById[item.id] = makeEntry(item: item, progress: input.progress, queued: input.queued)
        }
        let recentlyAdded = recentById.values
            .sorted { newestFirst($0.item.addedAt ?? 0, $0.id, $1.item.addedAt ?? 0, $1.id) }
            .prefix(15)
            .map { $0 }

        // Pre-compute the memoized derived lists for the new state so the first
        // body evaluation after the assignment hits a warm cache.
        let sorted = sortedFiltered(entries: entries, sort: input.sort,
                                    ascending: input.ascending, filter: input.filter,
                                    downloadedIds: input.downloadedIds)
        let grouped = seriesGrouped(entries: entries, ascending: input.ascending,
                                    filter: input.filter, downloadedIds: input.downloadedIds)
        return RebuildOutput(entries: entries, continueListening: continueListening,
                             continueAll: continueAll,
                             recentlyAdded: recentlyAdded, sorted: sorted, grouped: grouped,
                             choice: ListChoice(sort: input.sort, ascending: input.ascending, filter: input.filter,
                                                downloadedIds: input.downloadedIds))
    }

    /// A server's answer of the books' progress, before the rebuild takes it:
    /// a book it finished that the answer before held as unfinished, in this
    /// run or the last answer of an earlier one, leaves Up Next, as with a
    /// mark set here. Only a real answer asks this, so the set kept across
    /// starts moves with the server's answers alone, never with a rebuild
    /// from the cache, from known progress or without a source.
    /// `ownTitle`: the title the person chose in this run, asked only where
    /// an old one is about to leave the view. `titleLeft`: the pointer went,
    /// and the player lets the title go with it.
    func noteServerAnswer(_ progress: [String: BookProgress],
                          ownTitle: () -> String? = { AppSession.shared.playerCoordinator.ownTitle },
                          titleLeft: () -> Void = { Task { await AppSession.shared.playerCoordinator.refreshStandbyFromTruth() } }) {
        let waited = AppStorageKeys.lastPlayedItemIdValue
        HeldStands(defaults: AppStorageKeys.store).judgeOld(answer: progress, except: ownTitle)
        if waited != nil, AppStorageKeys.lastPlayedItemIdValue == nil { titleLeft() }
        let finished = heldUnfinished?.adopt(before: answeredProgress, after: progress)
            ?? HeardElsewhere.newlyFinished(before: answeredProgress, after: progress)
        answeredProgress = progress
        if !finished.isEmpty { upNext?.markedPlayed(finished) }
    }

    /// Coalescing: while one off-main rebuild runs, later calls just replace the
    /// pending snapshot (merge to latest) instead of queuing up.
    private var rebuildRunning = false
    private var pendingRebuild: (items: [LibraryItem], progress: [String: BookProgress])?

    #if DEBUG
    /// Witness only: runs while a rebuild is under way, where a load and a
    /// listening event meet it in the app.
    var _testDuringRebuild: (@MainActor () async -> Void)?
    #endif

    private func rebuild(items: [LibraryItem], progress: [String: BookProgress]) async {
        if rebuildRunning {
            pendingRebuild = (items, progress)
            return
        }
        rebuildRunning = true
        // The line that says what the library was rebuilt FROM: without it
        // an empty library and a wiped one look the same.
        Logger.library.notice("LIBRARY rebuild items=\(items.count) progress=\(progress.count) local=\(self.localCache.count) before=\(self.entries.count)")
        cachedItems = items
        lastProgress = progress
        let turn = serverTurn
        let input = rebuildInput(items: items, progress: progress)
        // detached because the rebuild is CPU work and the view model is MainActor by default
        let output = await Task.detached(priority: .userInitiated) {
            // Regression guard: the library rebuild must stay off the main actor
            // (it used to hitch scrolling). Fires if it ever drifts back.
            #if DEBUG
            dispatchPrecondition(condition: .notOnQueue(.main))
            #endif
            return Self.computeRebuild(input)
        }.value
        #if DEBUG
        await _testDuringRebuild?()
        #endif
        // Layout-shift fix: a progressive page landing mid-scroll used to grow
        // the grid under the finger. Non-initial applies wait for the shared
        // calm gate (BottomBarState). The initial fill (empty library) applies
        // immediately; queued applies flush in order, so the newest state wins.
        // Lists built for a server that left meanwhile are not shown.
        if turn == serverTurn {
            if entries.isEmpty {
                apply(output)
            } else {
                ScrollCalm.run { [self] in if turn == serverTurn { apply(output) } }
            }
        }
        rebuildRunning = false
        if catchUp.loaded() { await refreshContinueRows() }
        if let pending = pendingRebuild {
            pendingRebuild = nil
            await rebuild(items: pending.items, progress: pending.progress)
        }
    }

    /// Everything a rebuild reads beside the server copy, gathered once so
    /// the harness door below builds from exactly the same input.
    private func rebuildInput(items: [LibraryItem], progress: [String: BookProgress]) -> RebuildInput {
        let extras = Self.continueExtras()
        nameUnnamedCatalogTitles(extras)
        return RebuildInput(
            items: items, progress: progress,
            queued: SyncQueue.shared.allPending(),
            localCache: localCache,
            seedContinue: librarySeed.continueListening,
            seedRecent: librarySeed.recentlyAdded,
            sort: sortOption, ascending: sortAscending, filter: filterOption,
            downloadedIds: DownloadManager.shared.downloadedItemIds,
            hiddenMarkers: ContinueHiddenStore.markers(),
            continueExtras: extras
        )
    }

    /// Catalog titles in Continue that name no title on this device yet are
    /// resolved once in the background; the provider keeps what it resolves
    /// (`CatalogKeptItems`), and the rebuild after it names them.
    private var namingInFlight: Set<String> = []
    private func nameUnnamedCatalogTitles(_ extras: [LibraryEntry]) {
        let ids = extras.map(\.item)
            .filter { item in ItemNamespace.isCatalog(item.id) }
            .filter { !BookPageItem.namesItself($0) && !namingInFlight.contains($0.id) }
            .map(\.id)
        guard !ids.isEmpty else { return }
        namingInFlight.formUnion(ids)
        Task { [weak self] in
            var named = false
            for id in ids {
                do {
                    let detail = try await AppSession.shared.provider(for: id).fetchItemDetail(itemId: id)
                    named = named || !(detail.media.metadata?.title ?? "").isEmpty
                } catch {
                    // The next rebuild asks again.
                    self?.namingInFlight.remove(id)
                    Logger.library.notice("CONTINUE catalog title unnamed, detail failed: \(FailureReason.of(error), privacy: .public)")
                }
            }
            if named { await self?.refreshContinueRows() }
        }
    }

    private func apply(_ output: RebuildOutput) {
        rebuiltOnce = true
        entries = output.entries   // didSet bumps entriesStamp
        continueListening = output.continueListening
        continueAll = output.continueAll
        recentlyAdded = output.recentlyAdded
        // Warm the memo caches (stamp read AFTER the entries assignment),
        // under the choice the lists were built for: one made meanwhile
        // misses them and builds its own.
        let key = DerivedKey(stamp: entriesStamp, choice: output.choice)
        sortedCacheKey = key
        sortedCache = output.sorted
        groupedCacheKey = key
        groupedCache = output.grouped
    }

    #if DEBUG
    /// The harness's door into the library. The seeded entries become the
    /// SERVER COPY, so every later rebuild (a listening event, a hidden
    /// marker, a source change) keeps them; a seed that only set `entries`
    /// would not survive the first one. The lists come out of the same rule
    /// as a load, on the main actor because the seed runs before the first
    /// frame.
    func _seedForUITest(_ seeded: [LibraryEntry]) {
        var progress: [String: BookProgress] = [:]
        for entry in seeded { if let p = entry.progress { progress[entry.id] = p } }
        cachedItems = seeded.map(\.item)
        lastProgress = progress
        apply(Self.computeRebuild(rebuildInput(items: cachedItems, progress: progress)))
    }
    #endif

    /// Query the local source ONLY via its provider (items + progress). The
    /// core knows neither LocalLibrary nor the `local:` prefix. Called at the
    /// start of every load (in-memory, never an error).
    private func reloadLocalCache(from providers: [any AudioProvider]? = nil) async {
        // Generalized (Booksonic): EVERY secondary audiobook-typed source
        // merges here via its provider. Local files and a Subsonic source the
        // user set to audiobooks. The core still knows no concrete provider
        // and no id namespace; the main (ABS) provider stays the primary path.
        let session = AppSession.shared
        let providers = providers ?? session.allProviders
        let sources = providers
            .filter { provider in
                Self.mixesIn(isMain: provider === session.provider,
                             servesBooks: provider.mediaTypes.contains(.audiobooks), available: provider.isAvailable)
            }
            .map { provider in
                SecondaryShelf.Source(key: provider.providerId,
                                      items: { try await provider.fetchLibraryItems(for: .audiobooks) },
                                      progress: { try await provider.fetchAllProgress() })
            }
        // What a source failed to answer, it keeps from the round before.
        let owners = Dictionary(localCache.map { ($0.id, session.provider(for: $0.id).providerId) },
                                uniquingKeysWith: { first, _ in first })
        // Read before the sources answer: what they serve by then may be
        // another library than the one they were asked for.
        let asked = Self.signature(of: providers)
        localCacheRound += 1
        let round = localCacheRound
        let answered = await SecondaryShelf.entries(of: sources, previous: localCache, owners: owners)
        // A round that began later and landed asked the newer state.
        guard round > localCacheLanded else { return }
        localCacheLanded = round
        localCache = answered
        secondarySignature = asked
    }

    /// Counts the rounds over the secondary sources (`reloadLocalCache`): a
    /// load and a source change can overlap, and an answer stands until that
    /// of a later round lands.
    private var localCacheRound = 0
    private var localCacheLanded = 0

    /// Which source the audiobook shelf mixes in beside the main one: a
    /// source that serves audiobooks and is available, never the main
    /// source itself.
    nonisolated static func mixesIn(isMain: Bool, servesBooks: Bool, available: Bool) -> Bool {
        !isMain && servesBooks && available
    }

    /// Which sources feed the audiobook shelf besides the main one, and out
    /// of WHAT, as ONE comparable value. A source that starts or stops
    /// serving books changes it, and so does one that keeps serving them out
    /// of a different library; a plain announcement (a client rebuilt with
    /// the same answer) does not, and that difference is what keeps a start
    /// from listing twice.
    ///
    /// `serving` is carried in the mapped value and NOT in the filter, and
    /// the filter still asks `servesBooks`. Both halves matter: without
    /// `serving` a library that becomes a different one is invisible here
    /// and the shelf keeps ids nobody serves any more; and if `serving` were
    /// allowed to decide WHICH sources count, a source that only serves
    /// music would move this value, and the audiobook shelf would re-fetch
    /// every secondary source over the network for a change that cannot
    /// reach it. `serving` therefore answers for the audiobook type alone.
    nonisolated static func secondarySignature(
        of sources: [(id: String, servesBooks: Bool, available: Bool, serving: String)]) -> String {
        sources.filter { $0.servesBooks && $0.available }
            .map { "\($0.id)|\($0.serving)" }.sorted().joined(separator: ",")
    }

    private static func signature(of providers: [any AudioProvider]) -> String {
        secondarySignature(of: providers.map {
            ($0.providerId, $0.mediaTypes.contains(.audiobooks), $0.isAvailable,
             $0.servingSignature(for: .audiobooks))
        })
    }

    /// A source changed WHAT IT SERVES: a toggle, or a server library this app
    /// only just learned about. The second case is the one that needs this
    /// door: a Jellyfin books library is a server answer that arrives a moment
    /// AFTER the start, and the shelf had already been mixed without it, so
    /// the books showed up only at the next launch.
    ///
    /// The secondary sources are asked again and the list is re-mixed from what
    /// is already loaded; the main provider is not queried, because nothing
    /// about it changed. An unchanged set costs no request at all.
    func refreshSecondarySources(from providers: [any AudioProvider]) async {
        let step = Self.secondaryRefreshStep(
            signatureChanged: Self.signature(of: providers) != secondarySignature,
            running: secondaryRefreshRunning)
        switch step {
        case .skip: return
        case .queue: secondaryRefreshPending = true; return
        case .run: break
        }
        secondaryRefreshRunning = true
        defer { secondaryRefreshRunning = false }
        repeat {
            secondaryRefreshPending = false
            await reloadLocalCache(from: providers)
            await rebuild(items: cachedItems, progress: lastProgress)
        } while secondaryRefreshPending
    }

    /// Whether a runner is inside the two awaits above.
    private var secondaryRefreshRunning = false
    /// An announcement that arrived while one was: the run repeats once at
    /// the end instead of being dropped.
    private var secondaryRefreshPending = false

    /// What a second announcement does while the first is still running.
    ///
    /// The signature gate alone does not hold it: `secondarySignature` is
    /// written once the sources answered (`reloadLocalCache`), so every
    /// announcement that arrives before still sees the old value and passes.
    /// One toggle can produce three of them, and then three runs ask every
    /// secondary source over the network at once.
    ///
    /// Dropping them instead would be the opposite mistake: an announcement
    /// during the flight can be the one that matters (a server library that
    /// only just arrived), and the run it came too late for was built on the
    /// state before it. So it is remembered and the run repeats once.
    ///
    /// `rebuild` carries the same pair (`rebuildRunning` plus
    /// `pendingRebuild`).
    nonisolated enum SecondaryRefreshStep: Equatable {
        /// Nothing changed about what the sources serve.
        case skip
        /// Nobody is inside: go.
        case run
        /// Somebody is inside: remember it, the runner repeats.
        case queue
    }

    nonisolated static func secondaryRefreshStep(signatureChanged: Bool,
                                                 running: Bool) -> SecondaryRefreshStep {
        guard signatureChanged else { return .skip }
        return running ? .queue : .run
    }

    #if DEBUG
    /// Harness seam: hands the seeded entries to the rows (measurement of
    /// the fallback path); the same save the load uses.
    func _testPersistCache() {
        var progress: [String: BookProgress] = [:]
        for entry in entries { if let p = entry.progress { progress[entry.id] = p } }
        saveLibraryDiskCache(items: entries.map(\.item), progress: progress)
    }

    /// Test seam: returns once the handed-over cache write has landed.
    func _testAwaitCacheWrite() async {
        await rowChain.awaitPendingWrites()
    }
    #endif

    private func saveLibraryDiskCache(items: [LibraryItem], progress: [String: BookProgress]) {
        // Only write if something actually changed, whatever it is. A write
        // that failed or found the rows closed is tried again for the same
        // state.
        let cache = LibraryDiskCache(items: items, progress: progress, libraryId: libraryId)
        guard !rowChain.holds(cache) else { return }

        // Only the rows a refresh changed go to the database, off the main
        // actor and in order, through the rows' one chain: each write waits
        // for the one before it and takes the newest cache handed over.
        cacheToWrite = cache
        rowChain.write(read: { [weak self] in
            guard let self, let rows = await self.openRows() else { throw RowsNotOpen() }
            let read = try await rows.loadAllCounted()
            return (read.cache, read.skipped)
        }, take: { [weak self] in self?.cacheToWrite }, apply: { [weak self] cache, base, _ in
            guard let self, let rows = await self.openRows() else { return .skipped }
            #if DEBUG
            try await self.testBeforeRowsWrite?()
            #endif
            let started = Date()
            // Against what landed; without a known base against nothing,
            // which upserts and removes nothing. The one store that does not
            // remove what it read under an unknown base, by name: the rows
            // are an image of the servers, a row that stays is replaced or
            // dropped by the next fetch, never a loss.
            let diff = LibraryRowDiff.compute(previous: base.knownValue, current: cache)
            guard !diff.isEmpty else { return .unchanged }
            let removed = diff.itemsRemoved.count + diff.progressRemoved.count
            let counts = try await rows.apply(diff)
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            Logger.library.notice("LIBROWS save: items=\(counts.items) progress=\(counts.progress) removed=\(removed) plan=\(String(describing: base.plan), privacy: .public) ms=\(ms)")
            return .landed
        })
    }

    /// The rows could not be opened; a read after a failed start holds.
    private struct RowsNotOpen: Error {}


    private func openRows() async -> LibraryRowStore? {
        // An opening that gave nothing is asked again; before, it stayed and
        // every later call got nothing for the rest of the process.
        if let rowsOpening, let rows = await rowsOpening.value { return rows }
        let database = database
        let opening = Task<LibraryRowStore?, Never> {
            do {
                return try await LibraryRowStore(connection: try database.connection())
            } catch {
                Logger.library.error("LIBROWS open failed reason=\(String(describing: error), privacy: .public)")
                return nil
            }
        }
        rowsOpening = opening
        let rows = await opening.value
        if rows == nil { rowsOpening = nil }
        return rows
    }

    /// The cache from the rows, off-main: on an offline cold start this is
    /// the whole library. A failed read leaves the rows unknown, and then
    /// no write replaces them whole.
    private func loadDiskCache() async -> LibraryDiskCache? {
        // Nothing of the rows goes into memory on a read after a failed
        // start: this run's fetch is the newer image (`rowChain`, whose
        // adoption is set where it is built).
        guard let rows = await openRows() else {
            rowChain.startReadFailedAsAWhole(reason: "rows not open")
            return nil
        }
        do {
            let (cache, skipped) = try await rows.loadAllCounted()
            // Rows that did not decode make the rows unknown, never fresh.
            rowChain.started(rows: cache, skipped: skipped)
            rowsReadAtStart = true
            // The rows' own library first: a selection changed before the
            // first load of the new library does not make the old rows its
            // stock. Rows that do not say it are held as the selected one.
            stockLibrary = cache?.libraryId ?? AppStorageKeys.string(AppStorageKeys.selectedLibraryId)
            return cache
        } catch {
            rowChain.startReadFailedAsAWhole(reason: String(describing: error))
            return nil
        }
    }

    /// Whether kept books may be shown for the chosen library. Those of
    /// another one are counted, so an empty answer of theirs is still held.
    private func isOfChosenLibrary(_ cache: LibraryDiskCache) -> Bool {
        let shows = isChosen(cache.libraryId)
        booksNotShown = shows ? 0 : cache.items.count
        if !shows { Logger.library.notice("LIBRARY kept books are of another library: not shown count=\(cache.items.count)") }
        return shows
    }

    /// Whether the books of `library` stand for the chosen one.
    private func isChosen(_ library: String?) -> Bool {
        LibraryChoice.shows(booksOf: library, selected: AppStorageKeys.string(AppStorageKeys.selectedLibraryId),
                            inPlace: AppStorageKeys.stringArray(AppStorageKeys.libraryInPlaceOfChosen) ?? [])
    }

    /// Takes the stored progress for one that did not load while nothing is
    /// known yet, the newer stand of each book holding. Rows that do not
    /// read leave the progress unknown. Which library the shown books
    /// belong to stays as it was.
    private func readStoredProgress() async {
        await rowChain.awaitPendingWrites()
        let (turn, library) = (serverTurn, stockLibrary)
        let stored = await loadDiskCache()
        guard turn == serverTurn else { return }
        if let library { stockLibrary = library }
        guard !rowChain.startReadFailed else { return }
        lastProgress = Self.progressMerged(stored?.progress ?? [:], newer: lastProgress)
        knowsProgress = true
    }

    /// Prefetches only the RELEVANT covers in the background (sequentially, easy
    /// on the often internet-reached server): the top rows (Continue, Recently)
    /// plus the first visible entries of the list. The rest loads lazily on
    /// scroll via `CachedAsyncImage`. This saves hundreds of unnecessary
    /// requests with large libraries. Already-cached covers are skipped (see
    /// `ImageCache.preload`), so repeats are cheap.
    func prefetchAllCovers() async {
        var ids: [String] = []
        var seen = Set<String>()
        func add(_ id: String) { if seen.insert(id).inserted { ids.append(id) } }
        for e in continueListening { add(e.id) }
        for e in recentlyAdded { add(e.id) }
        for item in cachedItems.prefix(40) { add(item.id) }

        for id in ids {
            // The source that owns the id: Continue holds titles of every
            // source, and the library's own server has no cover for them.
            guard let url = AppSession.shared.provider(for: id).coverURL(forItemId: id) else { continue }
            await Artwork.preload(url)
        }
    }
}
