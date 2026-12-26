// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import SwiftUI
import Combine
import OSLog

/// Data source of the Music tab as injectable closures. The live wiring hits
/// the Subsonic provider; tests inject failing/stubbed ones.
struct MusicSource {
    // `@MainActor @Sendable` closures → `MusicSource` is Sendable (so it can feed
    // the parallel `async let` shelves/artists/playlists loads) while the closure
    // bodies still run on the main actor. That matches reality. The live wiring
    // only awaits the @MainActor Subsonic provider. And lets the injected test
    // closures capture their @MainActor observation state without a data race.
    /// One page of the album catalog for a given SORT (offset, size). The live
    /// wiring maps the semantic MusicSortOption to the Subsonic getAlbumList2
    /// type here (provider-level mapping. A future provider translates or
    /// reports a case unavailable).
    var albumsPage: @MainActor @Sendable (_ sort: MusicSortOption, _ offset: Int, _ size: Int) async throws -> MusicPage<LibraryItem>
    var shelf: @MainActor @Sendable (_ shelf: MusicShelf, _ size: Int) async throws -> [LibraryItem]
    var artists: @MainActor @Sendable () async throws -> [MusicArtist]
    var playlists: @MainActor @Sendable () async throws -> [MusicPlaylist]
    /// The sentence when one of two music servers did not answer the last
    /// list question; nil with one server, or when every server answered.
    var failureSentence: @MainActor @Sendable () -> String? = { nil }
    /// Whether a music server can be asked on this device. Music can be on
    /// while the server's address and account are missing here (the switch
    /// travels between devices, the access does not), and then every list
    /// is empty without a server having said so.
    var reachable: @MainActor @Sendable () -> Bool = { true }
    /// Which music account answers now, as a count of its switches.
    var account: @MainActor @Sendable () -> Int = { MusicAccountSwitch.generation }
    /// Fires when the server's lists changed (a sync, a playlist renamed,
    /// deleted or filled here).
    var changed: @MainActor @Sendable () -> PassthroughSubject<Void, Never> = { MusicSource.music.librarySynced }

    /// The library's lists ask the device's music provider: none of them
    /// names a title, so there is no id that could answer instead.
    private static var music: any MusicProvider { AppSession.shared.musicProvider }

    static let live = MusicSource(
        albumsPage: { try await music.albumPage(sort: $0, offset: $1, size: $2) },
        shelf: { try await music.albumShelf(shelf: $0, size: $1) },
        artists: { try await music.allArtists() },
        playlists: { try await music.allPlaylists() },
        failureSentence: {
            MusicSourceFailure.sentence(failed: music.failedSources, all: music.sourceIds,
                                        names: music.sourceNames)
        },
        reachable: { music.isAvailable }
    )
}

#if DEBUG
extension MusicSource {
    /// UI-test wiring: the seeded source under `-uitest`, else the live one.
    static var uitestOrLive: MusicSource { UITestSeed.isActive ? .uitestSeed : .live }

    /// Serves the seeded albums without a server (see UITestSeed), so the Music
    /// tab (and its background behind the bar) are harness-visible.
    static let uitestSeed = MusicSource(
        albumsPage: { _, offset, _ in MusicPage(offset == 0 ? UITestSeed.seedAlbums : []) },
        shelf: { _, _ in Array(UITestSeed.seedAlbums.prefix(3)) },
        artists: { UITestSeed.seedArtists },
        playlists: { UITestSeed.seedPlaylists }
    )
}
#endif

/// Loads the Music tab from the music server: two shelves (recently added,
/// recently played), the full album list, plus artists and playlists for
/// browsing. Album loading is critical (drives the error page); of the rest a
/// failure leaves the albums standing and is said in the line above them.
///
/// Error policy: a REAL error never discards loaded content (stale beats empty,
/// like the book library), and a cancellation is not an error at all.
/// `.refreshable` cancels its task when the bounce settles, which must not
/// surface as a fake network failure.
@MainActor
final class MusicViewModel: ObservableObject {
    @Published var newest: [LibraryItem] = []
    /// The "Recently Played" shelf (server-side `recent`).
    @Published var recent: [LibraryItem] = []
    @Published var albums: [LibraryItem] = []
    @Published var artists: [MusicArtist] = []
    @Published var playlists: [MusicPlaylist] = []
    @Published var isLoading = false
    @Published var errorText: String?
    /// Music is on, and this device has no server to ask: the page says
    /// that instead of "your server reported an empty library".
    @Published private(set) var serverMissingHere = false
    /// A later album page failed: the grid holds the pages read so far and
    /// is not the whole library. The page says so below the grid.
    @Published private(set) var albumsIncomplete = false
    /// How many albums the library holds, once every page came; nil while
    /// pages are on their way, after one that failed or was cancelled, and
    /// for a server that repeats its first page.
    @Published private(set) var albumTotal: Int?

    private let source: MusicSource
    /// The attempt gate, in the CatalogLoadGate form: it counts ATTEMPTS, and
    /// a CANCELLED first run is no attempt. Counted as one, a first load
    /// cancelled by a tab switch would be final, and the tab would show
    /// "No music" until the app starts again.
    private var gate = CatalogLoadGate()
    /// Each reload is a new generation (`PageRuns`): a run that a new sort or
    /// reload has moved past decides nothing, so a page of the old sort never
    /// lands in the new grid.
    private var runs = PageRuns()
    /// Whether the tab has started its first load (`MusicPageState.of`).
    /// A reload sets `isLoading` right after the reset, so the change shows.
    var hasAsked: Bool { runs.hasStarted }
    /// Active album-grid sort (server-side). Shelves stay fixed.
    var sort: MusicSortOption = .nameAZ
    /// How long the first album page may take before the page says the
    /// server takes too long, with its retry. With the session's limits
    /// alone, a server that never answers would keep the bar for minutes.
    var firstPageDeadline: Duration = .seconds(15)

    /// The switch of the music account the page loaded under.
    private var loadedUnder: Int

    init(source: MusicSource = .live) {
        self.source = source
        loadedUnder = source.account()
    }

    /// The titles whose covers a pull to refresh fetches anew: every shelf
    /// of the tab, once the server answered the last run. A server that did
    /// not answer gives no new picture either, and the kept one stays.
    func coversToRenew() -> [LibraryItem] { lastRunAnswered ? albums + newest + recent : [] }

    /// Pull to refresh: the lists first, then every cover the server can
    /// give anew. The other way round, a server that does not answer took
    /// the covers and gave none.
    func refresh(renewing renew: (LibraryItem) -> Void) async {
        await reload()
        coversToRenew().forEach(renew)
    }

    /// Switch the album sort and re-query from the first page. Paging reset is
    /// inherent. `reload()` always starts at offset 0.
    func setSort(_ newSort: MusicSortOption) async {
        guard newSort != sort else { return }
        sort = newSort
        await reload()
    }

    func loadIfNeeded() async {
        guard gate.startIfNeeded(connected: true) else { return }
        defer { gate.finish() }
        await reload()
        // One quiet retry before surfacing the error state on first entry.
        // The sporadic failure resolves itself on immediate re-request. An
        // empty library whose albums were answered is not asked again for
        // the sake of a list beside them.
        if errorText != nil, !lastRunAnswered, albums.isEmpty, !Task.isCancelled {
            // bearable, because a wait cut short is the cancellation read next
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if !Task.isCancelled {
                Logger.music.info("first music load failed — retrying once")
                await reload()
            }
        }
        reopenIfUndecided()
    }

    /// A cancelled run decided nothing. The next appearance starts fresh
    /// instead of inheriting an empty forever. Both faces of the abort are
    /// covered: the task itself cancelled (tab switch) and the source
    /// throwing its cancellation into reload's silent exit. No server here
    /// decided nothing either: the next appearance asks again, after the
    /// address may have been added.
    private func reopenIfUndecided() {
        if Task.isCancelled || lastRunCancelled || serverMissingHere { gate.reopen() }
    }

    /// Loads for another server or account than before. A first run still on
    /// its way holds the gate until its server answers, but it has lost its
    /// standing, so this load does not wait for it.
    private func loadAnew() async {
        guard gate.loading else {
            gate.reopen()
            return await loadIfNeeded()
        }
        await reload()
        reopenIfUndecided()
    }

    /// Nothing of the server or account before stays, and nothing of it that
    /// is still on its way lands.
    private func dropLists() {
        runs.reset()
        newest = []; recent = []; albums = []; artists = []; playlists = []
        isLoading = false
        errorText = nil
        albumsIncomplete = false
        albumTotal = nil
    }

    /// Whether the LAST run ended in a cancellation. `reload`'s silent exit
    /// is right for the UI (no fake error), but the attempt gate must know:
    /// a cancelled run decided nothing, a completed empty one did.
    private(set) var lastRunCancelled = false
    /// Whether the server answered the last run's albums.
    private(set) var lastRunAnswered = false

    /// The sources changed (an address or account added or removed here):
    /// the reachability is asked again on every change, a page that said
    /// "no server here" loads at once, so does a tab that never loaded (it
    /// was mounted without a server), a server that went away shows the way
    /// out, and a full page is not asked again.
    func sourcesChanged() async {
        switch MusicPageState.onSourcesChange(reachableNow: source.reachable(), wasMissing: serverMissingHere,
                                              asked: hasAsked,
                                              accountChanged: loadedUnder != source.account()) {
        case .showMissing:
            serverMissingHere = true
            dropLists()
            // As in `loadIfNeeded`: a page without its server decided
            // nothing, so the attempt gate opens again and the server's
            // return (`.reload`) loads it.
            gate.reopen()
            Logger.music.notice("music server went away on this device")
        case .reload:
            await loadAnew()
        case .startOver:
            // The lists are the former account's: none of them stays, also
            // when the new account's load fails.
            loadedUnder = source.account()
            dropLists()
            Logger.music.notice("music account switched: the page drops its lists and loads anew")
            await loadAnew()
        case .keep:
            break
        }
    }

    func reload() async {
        let run = runs.reset()
        let isCurrent = { [self] in runs.isCurrent(run) }
        // Every exit of the current run clears the loading state, the early
        // one without a server too: an older run it moved past no longer
        // clears it, so the newest run must.
        defer { if isCurrent() { isLoading = false } }
        errorText = nil
        albumsIncomplete = false
        lastRunCancelled = false
        lastRunAnswered = false
        serverMissingHere = !source.reachable()
        guard !serverMissingHere else {
            dropLists()
            Logger.music.notice("music on, but no server to ask on this device")
            return
        }
        isLoading = true

        // Parallel extras. Assigned as they arrive; on failure/cancellation
        // the previous state stays instead of blanking with [].
        async let newestTask = source.shelf(.newest, 20)
        async let recentTask = source.shelf(.recent, 20)
        async let artistsTask = source.artists()
        async let playlistsTask = source.playlists()

        let pageSize = 100
        let start = ContinuousClock.now
        do {
            let sort = sort
            let source = source
            let first = try await MusicPageLoad.withDeadline(firstPageDeadline) {
                try await source.albumsPage(sort, 0, pageSize)
            }
            MusicPageLoad.logStep("albums first page", since: start, count: first.count)
            if MusicPageLoad.superseded("albums", isCurrent()) { return }
            albums = first.items
            albumTotal = nil
            lastRunAnswered = true
            isLoading = false   // grid is on screen, the rest arrives silently
            // Remaining pages: append quietly; an abort keeps the partial list,
            // and a failed page says the list is not whole.
            // Pages end and move on by what CAME (`MusicPage.received`): a
            // page that lost an album for want of an id is no end, and the
            // next one starts behind it.
            var offset = first.received
            var lastCount = first.received
            var seen = Set(first.items.map(\.id))
            var isWhole = lastCount != pageSize
            while lastCount == pageSize {
                let page = await FetchAnswer.of("album page offset=\(offset)", logger: .music) {
                    try await source.albumsPage(sort, offset, pageSize)
                }
                if MusicPageLoad.superseded("albums offset=\(offset)", isCurrent()) { return }
                if page.failed { albumsIncomplete = true }
                guard let next = page.value else { break }
                isWhole = next.received != pageSize
                guard next.received > 0 else { break }
                // A page that brings no album the list holds not yet is a
                // server that ignores the offset: the walk ends there, and
                // nothing stands twice.
                let fresh = next.items.filter { seen.insert($0.id).inserted }
                guard !fresh.isEmpty else {
                    Logger.music.notice("MUSIC album pages end at offset=\(offset): the page brought nothing new")
                    break
                }
                // Layout-shift fix: silent page appends grow the grid. Apply
                // through the shared calm gate, never mid-scroll. The gate may
                // run it later, so it asks again then.
                ScrollCalm.run { [self] in if isCurrent() { albums += fresh } }
                offset += next.received
                lastCount = next.received
            }
            if isWhole { albumTotal = seen.count }
        } catch where MusicPageLoad.superseded("albums", isCurrent()) {
            // A failure of a run the page moved past is not the page's sentence.
            return
        } catch is CancellationError {
            // Refreshable settled/was cancelled. Not an error, keep everything.
            lastRunCancelled = true
            return
        } catch let error as URLError where error.code == .cancelled {
            lastRunCancelled = true
            return
        } catch {
            // Real error: report it, but KEEP the already-loaded library
            // (the view shows the full-screen error page only when empty).
            // No client-type cast in the UI: the one sentence rule keeps the
            // text of a SubsonicError and names any other error by its kind.
            // The deadline of the first page ends here as a timeout.
            MusicPageLoad.logStep("albums first page", since: start, failure: error)
            errorText = ErrorSentence.of(error)
            // Said now: leaving waits for the lists beside the albums, and one
            // that does not hear its cancellation would hold the page in its
            // loading state.
            if isCurrent() { isLoading = false }
            Logger.music.error("album page load failed: \(FailureReason.of(error), privacy: .public)")
            return
        }

        // Late arrivals reshape the shelves. Same calm gate, and only while
        // this run is the page's. A failure keeps the previous state, says so
        // in its step line, and the first one becomes the page's sentence: a
        // list that did not come is not an empty one.
        var failures: [any Error] = []
        do {
            let value = try await newestTask
            MusicPageLoad.logStep("shelf newest", since: start, count: value.count)
            ScrollCalm.run { [self] in if isCurrent() { newest = value } }
        } catch { MusicPageLoad.logStep("shelf newest", since: start, failure: error); failures.append(error) }
        do {
            let value = try await recentTask
            MusicPageLoad.logStep("shelf recent", since: start, count: value.count)
            ScrollCalm.run { [self] in if isCurrent() { recent = value } }
        } catch { MusicPageLoad.logStep("shelf recent", since: start, failure: error); failures.append(error) }
        do {
            let value = try await artistsTask
            MusicPageLoad.logStep("artists", since: start, count: value.count)
            ScrollCalm.run { [self] in if isCurrent() { artists = value } }
        } catch { MusicPageLoad.logStep("artists", since: start, failure: error); failures.append(error) }
        // Filter junk playlists (name == id / nameless, 0 songs) at THE one
        // feed, so both the playlist card row and the Playlists browse page are clean.
        do {
            let value = try await playlistsTask
            MusicPageLoad.logStep("playlists", since: start, count: value.count)
            ScrollCalm.run { [self] in if isCurrent() { playlists = PlaylistPresentation.realPlaylists(value) } }
        } catch { MusicPageLoad.logStep("playlists", since: start, failure: error); failures.append(error) }
        // With two music servers, a list may carry only one server's half.
        // The inline hint names who did not answer.
        if MusicPageLoad.superseded("music shelves", isCurrent()) { return }
        if let sentence = source.failureSentence() {
            errorText = sentence
            Logger.music.notice("music source down, half shown")
        } else if let failure = failures.first(where: { !$0.isCancellation }) {
            errorText = ErrorSentence.of(failure)
        }
    }
}
