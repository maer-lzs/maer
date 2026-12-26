// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Synchronization
@testable import Maer

/// Pull-to-refresh bug regression: a cancelled reload must not surface as an
/// error, and a real error must never displace the loaded library.
@MainActor
struct MusicViewModelTests {

    /// Switchable failure for the album load.
    final class Controls {
        var albumsError: Error?
        var pageRequests: [Int] = []
        var reachable = true
    }

    private func album(_ id: String) -> LibraryItem {
        LibraryItem(
            id: "sub:album:\(id)",
            media: LibraryItemMedia(
                metadata: LibraryItemMetadata(title: id, authorName: nil, narratorName: nil,
                                              seriesName: nil, genres: nil, publishedYear: nil,
                                              description: nil),
                duration: 100, chapters: nil, tracks: nil
            ),
            addedAt: nil
        )
    }

    private func makeVM(_ controls: Controls) -> MusicViewModel {
        let albums = [album("a1"), album("a2")]
        return MusicViewModel(source: MusicSource(
            albumsPage: { _, offset, _ in
                if let error = controls.albumsError { throw error }
                controls.pageRequests.append(offset)
                return MusicPage(offset == 0 ? albums : [])   // one partial page → done
            },
            shelf: { _, _ in [] },
            artists: { [] },
            playlists: { [] },
            reachable: { controls.reachable }
        ))
    }

    /// A server that takes the request and never answers: the first page
    /// ends at its deadline with the sentence of a server that takes too
    /// long, the bar goes, and the retry surface has its sentence.
    @Test("the first album page ends at its deadline with the sentence of a server that is too slow instead of loading endlessly", .timeLimit(.minutes(1)))
    func theFirstPageEndsAtItsDeadline() async {
        let vm = MusicViewModel(source: MusicSource(
            albumsPage: { _, _, _ in
                try await Task.sleep(for: .seconds(3600))
                return []
            },
            shelf: { _, _ in [] },
            artists: { [] },
            playlists: { [] },
            reachable: { true }
        ))
        vm.firstPageDeadline = .milliseconds(300)
        let started = ContinuousClock.now
        await vm.reload()
        let took = ContinuousClock.now - started
        #expect(took < .seconds(10), "the first page did not end at its deadline: \(took)")
        #expect(!vm.isLoading, "the bar stayed")
        #expect(vm.albums.isEmpty)
        #expect(vm.errorText == ErrorSentence.of(URLError(.timedOut)), "no sentence for the retry surface: \(vm.errorText ?? "nil")")
    }

    /// A server that does not hear its cancellation and answers by hand.
    private final class DeafServer {
        private var waiting: [CheckedContinuation<Void, Never>] = []
        private var isOpen = false

        func answer() async {
            if !isOpen { await withCheckedContinuation { waiting.append($0) } }
        }

        func open() {
            isOpen = true
            for one in waiting { one.resume() }
            waiting = []
        }
    }

    @Test("a page waits for a server that does not hear its cancellation no longer than its deadline, and not at all once the page is left",
          arguments: [false, true])
    func aDeafServerHoldsNoPage(isLeft: Bool) async {
        let server = DeafServer()
        let page = Task<(any Error)?, Never> {
            do {
                _ = try await MusicPageLoad.withDeadline(isLeft ? .seconds(3_600) : .milliseconds(50)) {
                    await server.answer()
                    return 1
                }
                return nil
            } catch {
                return error
            }
        }
        if isLeft { page.cancel() }
        let ended = await TaskWait.ends(page, within: 10)
        server.open()
        #expect(ended, "the page waits for a server that does not answer")
        let error = await page.value
        if isLeft {
            #expect(error?.isCancellation == true, "\(String(describing: error))")
        } else {
            #expect((error as? URLError)?.code == .timedOut, "\(String(describing: error))")
        }
    }

    @Test("past the deadline the request is told to stop")
    func theDeadlineCancelsTheRequest() async {
        let server = DeafServer(), told = Mutex(false)
        await #expect(throws: URLError.self) {
            _ = try await MusicPageLoad.withDeadline(.milliseconds(50)) {
                await withTaskCancellationHandler {
                    await server.answer()
                } onCancel: {
                    told.withLock { $0 = true }
                    Task { @MainActor in server.open() }
                }
                return 1
            }
        }
        #expect(told.withLock { $0 }, "the request runs on past the deadline")
    }

    /// Music on, no server to ask on this device (measured on a device: the
    /// music switch arrived over sync, the server's access did not). The
    /// page said "your server reported an empty library" about a server it
    /// never asked.
    @Test("without a server on this device: nothing is asked, the page says so, and the next appearance asks anew")
    func noServerHereAsksNothingAndSaysSo() async {
        let controls = Controls()
        controls.reachable = false
        let vm = MusicViewModel(source: MusicSource(
            albumsPage: { _, offset, _ in controls.pageRequests.append(offset); return [] },
            shelf: { _, _ in [] },
            artists: { [] },
            playlists: { [] },
            reachable: { controls.reachable }
        ))
        await vm.loadIfNeeded()
        #expect(vm.serverMissingHere, "the page does not say that the server is missing here")
        #expect(controls.pageRequests.isEmpty, "a server that is not there was asked")
        #expect(vm.errorText == nil && !vm.isLoading)

        // The address is added: the next appearance asks.
        controls.reachable = true
        await vm.loadIfNeeded()
        #expect(!vm.serverMissingHere)
        #expect(controls.pageRequests == [0], "the next appearance did not ask again")
    }

    /// The address is added while the page stands (tabs stay mounted): a
    /// change of the sources asks again at once, without a new appearance;
    /// a page that has its albums is left as it is.
    @Test("a change of the sources asks a page without a server again at once, a full one not")
    func aChangeOfTheSourcesAsksAgain() async {
        let controls = Controls()
        controls.reachable = false
        let vm = MusicViewModel(source: MusicSource(
            albumsPage: { _, offset, _ in controls.pageRequests.append(offset); return [] },
            shelf: { _, _ in [] },
            artists: { [] },
            playlists: { [] },
            reachable: { controls.reachable }
        ))
        await vm.loadIfNeeded()
        #expect(vm.serverMissingHere, "the precondition: no server here")
        controls.reachable = true
        await vm.sourcesChanged()
        #expect(!vm.serverMissingHere, "the page still says no server after the sources changed")
        #expect(controls.pageRequests == [0])
        await vm.sourcesChanged()
        #expect(controls.pageRequests == [0], "a page with its server was asked again on the next change")
    }

    /// The server goes away while a full page stands: the change asks the
    /// reachability again and the page shows the way out, without a load.
    @Test("a full page asks reachability anew on a change of the sources and shows the way out when the server is gone")
    func aFullPageAsksTheReachabilityAgain() async {
        let controls = Controls()
        let vm = makeVM(controls)
        await vm.loadIfNeeded()
        #expect(!vm.albums.isEmpty && !vm.serverMissingHere, "the precondition: a full page with its server")
        let requests = controls.pageRequests
        controls.reachable = false
        await vm.sourcesChanged()
        #expect(vm.serverMissingHere, "the full page did not notice that the server went away")
        #expect(controls.pageRequests == requests, "asking the reachability is no load")
    }

    /// The way back: a full page, the server goes away, the server comes
    /// back. The page loads by itself; the attempt gate of the first run
    /// stood and refused the load, and "no server" stood over a server that
    /// was there until the person tapped retry.
    @Test("a source that comes back loads by itself: full, gone, back again")
    func aServerThatComesBackLoadsByItself() async {
        let controls = Controls()
        let vm = makeVM(controls)
        await vm.loadIfNeeded()
        #expect(!vm.albums.isEmpty && !vm.serverMissingHere, "the precondition: a full page with its server")
        controls.reachable = false
        await vm.sourcesChanged()
        #expect(vm.serverMissingHere, "the precondition: the page shows the way out")
        let requests = controls.pageRequests
        controls.reachable = true
        await vm.sourcesChanged()
        #expect(!vm.serverMissingHere, "no server stands over a server that is back")
        #expect(controls.pageRequests.count == requests.count + 1, "the page did not load when its server came back")
    }

    /// The tab mounted without a server never loads (its task waits for a
    /// configured server), and before its first run an empty tab shows the
    /// loading state. When the server is entered, the change of the sources
    /// loads it; no loading state stands without a run.
    @Test("the tab mounted without a server loads as soon as a server is entered, and does not spin without a run")
    func aTabMountedWithoutAServerLoadsWhenOneComes() async {
        let controls = Controls()
        controls.reachable = false
        let vm = makeVM(controls)
        let before = MusicPageState.of(serverMissing: vm.serverMissingHere, asked: vm.hasAsked,
                                       isEmpty: vm.albums.isEmpty, isLoading: vm.isLoading, failure: vm.errorText)
        #expect(before == .loading && !vm.isLoading, "the precondition: the tab shows loading without a run")
        controls.reachable = true
        await vm.sourcesChanged()
        #expect(vm.hasAsked, "the tab did not load when its server came")
        #expect(controls.pageRequests == [0])
        let after = MusicPageState.of(serverMissing: vm.serverMissingHere, asked: vm.hasAsked,
                                      isEmpty: vm.albums.isEmpty, isLoading: vm.isLoading, failure: vm.errorText)
        #expect(after == .content, "the tab still shows loading without a run")
    }

    /// The measured hang: a first load CANCELLED by a tab switch used to set
    /// `loaded` before the run and made the empty state final. "No music"
    /// until a hard restart. A cancelled run is no attempt: the next
    /// appearance loads fresh.
    @Test("a cancelled first load stays retryable")
    func cancelledFirstLoadStaysRetryable() async {
        let controls = Controls()
        let albums = [album("a1")]
        let vm = MusicViewModel(source: MusicSource(
            albumsPage: { _, _, _ in
                controls.pageRequests.append(0)
                if controls.pageRequests.count == 1 { throw CancellationError() }
                return MusicPage(controls.pageRequests.count <= 2 ? albums : [])
            },
            shelf: { _, _ in [] },
            artists: { [] },
            playlists: { [] }
        ))
        // First appearance: the load is cancelled mid-run. Silent, no error.
        await vm.loadIfNeeded()
        #expect(vm.albums.isEmpty)
        #expect(vm.errorText == nil)
        // Second appearance: the gate reopened, the tab loads instead of
        // showing the dead "No music" forever.
        await vm.loadIfNeeded()
        #expect(vm.albums.count == 1)
    }

    @Test("pages the catalog until a partial page arrives")
    func pagesUntilPartial() async {
        let controls = Controls()
        let vm = MusicViewModel(source: MusicSource(
            albumsPage: { _, offset, size in
                controls.pageRequests.append(offset)
                // Two full pages, then a partial one ends the loop.
                if offset < 200 { return MusicPage((0..<size).map { self.album("p\(offset)-\($0)") }) }
                return [self.album("last")]
            },
            shelf: { _, _ in [] },
            artists: { [] },
            playlists: { [] }
        ))
        await vm.reload()
        #expect(controls.pageRequests == [0, 100, 200])
        #expect(vm.albums.count == 201)
        #expect(vm.errorText == nil)
        #expect(!vm.albumsIncomplete, "a library read to its end is whole")
    }

    @Test("a page that lost an album for want of an id is no end, and the next asks behind what came")
    func theGridAsksOnAfterALostAlbum() async {
        let controls = Controls()
        let vm = MusicViewModel(source: MusicSource(
            albumsPage: { _, offset, size in
                controls.pageRequests.append(offset)
                // A full page, then one that came full and lost an album,
                // then the last forty.
                if offset == 0 { return MusicPage((0..<size).map { self.album("p0-\($0)") }) }
                if offset == 100 { return MusicPage(items: (0..<(size - 1)).map { self.album("p1-\($0)") }, received: size) }
                return MusicPage((0..<40).map { self.album("p2-\($0)") })
            },
            shelf: { _, _ in [] },
            artists: { [] },
            playlists: { [] }
        ))
        await vm.reload()
        #expect(controls.pageRequests == [0, 100, 200], "the grid ended or drifted at a page that lost an album: \(controls.pageRequests)")
        #expect(vm.albums.count == 239)
    }

    /// A later page fails: the pages read stay, and the page says the list
    /// is not whole (before, the loop broke silently and a cut library
    /// looked complete).
    @Test("a later album page fails: the pages read stay, and the list is marked as incomplete")
    func aLaterFailedPageMarksTheListIncomplete() async {
        let controls = Controls()
        controls.albumsError = URLError(.timedOut)
        let vm = MusicViewModel(source: MusicSource(
            albumsPage: { _, offset, size in
                controls.pageRequests.append(offset)
                if offset == 0 { return MusicPage((0..<size).map { self.album("p0-\($0)") }) }
                if let error = controls.albumsError { throw error }
                return [self.album("last")]
            },
            shelf: { _, _ in [] },
            artists: { [] },
            playlists: { [] }
        ))
        await vm.reload()
        #expect(controls.pageRequests == [0, 100], "the second page was not asked")
        #expect(vm.albums.count == 100, "the page read before the failure is gone")
        #expect(vm.albumsIncomplete, "a cut library is not marked as cut")
        #expect(vm.errorText == nil, "a later page is not the page's full-screen error")

        // The server answers again: the retry reads to the end and the mark goes.
        controls.albumsError = nil
        await vm.reload()
        #expect(vm.albums.count == 101)
        #expect(!vm.albumsIncomplete, "a library read to its end still says it is cut")
    }

    @Test("CancellationError: no errorText, albums stay, isLoading resets")
    func cancellationIsNotAnError() async {
        let controls = Controls()
        let vm = makeVM(controls)
        await vm.reload()
        #expect(vm.albums.count == 2)

        controls.albumsError = CancellationError()
        await vm.reload()
        #expect(vm.errorText == nil, "a refreshable-cancelled reload must not report an error")
        #expect(vm.albums.count == 2, "loaded library must survive a cancellation")
        #expect(!vm.isLoading)
    }

    @Test func urlCancelledIsNotAnErrorEither() async {
        let controls = Controls()
        let vm = makeVM(controls)
        await vm.reload()
        controls.albumsError = URLError(.cancelled)
        await vm.reload()
        #expect(vm.errorText == nil)
        #expect(vm.albums.count == 2)
    }

    @Test("Real error: errorText set, but the loaded library is KEPT")
    func realErrorKeepsLibrary() async {
        let controls = Controls()
        let vm = makeVM(controls)
        await vm.reload()
        #expect(vm.albums.count == 2)

        controls.albumsError = URLError(.notConnectedToInternet)
        await vm.reload()
        #expect(vm.errorText != nil)
        #expect(vm.albums.count == 2, "stale beats empty — the view shows the full error page only when albums are empty")
        #expect(!vm.isLoading)
    }

    @Test("Real error on FIRST load: error is reported (empty library → error page)")
    func firstLoadErrorReports() async {
        let controls = Controls()
        controls.albumsError = URLError(.notConnectedToInternet)
        let vm = makeVM(controls)
        await vm.reload()
        #expect(vm.errorText != nil)
        #expect(vm.albums.isEmpty)
    }

    // MARK: - Part 2: server-side sort

    final class SortRec { var calls: [(sort: MusicSortOption, offset: Int)] = [] }

    @Test("switching the album sort re-queries from offset 0 with the new sort")
    func sortResetsPaging() async {
        let rec = SortRec()
        let vm = MusicViewModel(source: MusicSource(
            albumsPage: { sort, offset, _ in
                rec.calls.append((sort, offset))
                return offset == 0 ? [self.album("x")] : []   // one partial page
            },
            shelf: { _, _ in [] }, artists: { [] }, playlists: { [] }
        ))
        vm.sort = .nameAZ
        await vm.loadIfNeeded()
        #expect(rec.calls.contains { $0.sort == .nameAZ && $0.offset == 0 })
        // Switching sort re-queries from the FIRST page with the new sort.
        await vm.setSort(.meistgespielt)
        #expect(rec.calls.contains { $0.sort == .meistgespielt && $0.offset == 0 })
        // Same sort again → no-op, no extra query.
        let before = rec.calls.count
        await vm.setSort(.meistgespielt)
        #expect(rec.calls.count == before)
    }

    /// The sort changes while a later page of the old sort is on its way:
    /// that page does not land in the new grid, and the run it belonged to
    /// leaves the loading state to the new one.
    @Test("a sort change while a page of the old sort is in flight: it does not land in the new grid")
    func aPageOfTheOldSortDoesNotLand() async {
        final class Hook { var vm: MusicViewModel?; var oldLateAsked = false }
        let hook = Hook()
        let vm = MusicViewModel(source: MusicSource(
            albumsPage: { sort, offset, size in
                guard sort == .nameAZ else { return [self.album("new")] }
                if offset == 0 { return MusicPage((0..<size).map { self.album("old-\($0)") }) }
                // The second page of the old sort: the sort changes while it is on its way.
                hook.oldLateAsked = true
                await hook.vm?.setSort(.meistgespielt)
                return [self.album("old-late")]
            },
            shelf: { _, _ in [] }, artists: { [] }, playlists: { [] }
        ))
        hook.vm = vm
        vm.sort = .nameAZ
        await vm.reload()
        #expect(hook.oldLateAsked, "the precondition: the old sort's second page was on its way")
        #expect(vm.albums.map(\.id) == ["sub:album:new"], "only the new sort's grid: \(vm.albums.count) albums")
        #expect(!vm.isLoading)
    }

    /// A first run is waiting when a second one finds no server: the second
    /// is the page's run now and must clear the loading state, because the
    /// first one no longer does.
    @Test("a second run without a server while the first waits: the loading indicator goes off")
    func aRunWithoutAServerClearsTheLoadingState() async {
        final class Hook { var vm: MusicViewModel?; var reachable = true; var secondRan = false }
        let hook = Hook()
        let vm = MusicViewModel(source: MusicSource(
            albumsPage: { _, _, _ in
                // The server goes away while the first page is on its way,
                // and the page asks again.
                hook.reachable = false
                await hook.vm?.reload()
                hook.secondRan = true
                return [self.album("late")]
            },
            shelf: { _, _ in [] }, artists: { [] }, playlists: { [] },
            reachable: { hook.reachable }
        ))
        hook.vm = vm
        await vm.reload()
        #expect(hook.secondRan, "the precondition: the second run happened while the first waited")
        #expect(vm.serverMissingHere, "the page says no server")
        #expect(!vm.isLoading, "the loading state is cleared, not left spinning")
    }

    @Test("the sort maps to the expected neutral shelf")
    func sortTypeMapping() {
        #expect(MusicSortOption.nameAZ.shelf == .alphabetical)
        #expect(MusicSortOption.kuenstler.shelf == .byArtist)
        #expect(MusicSortOption.neu.shelf == .newest)
        #expect(MusicSortOption.zuletztGespielt.shelf == .recent)
        #expect(MusicSortOption.meistgespielt.shelf == .frequent)
    }

    /// A server that ignores the offset sends the same full page again and
    /// again; the walk stops at the first page that brings no album the
    /// list does not hold, and nothing stands twice.
    @Test("the album pages stop at a page that brings nothing new, and no album stands twice", .timeLimit(.minutes(1)))
    func thePagesStopWhenNothingIsNew() async {
        let full = (0..<100).map { album("r\($0)") }
        let controls = Controls()
        let vm = MusicViewModel(source: MusicSource(
            albumsPage: { _, offset, _ in
                controls.pageRequests.append(offset)
                // The fake ends by itself, so a walk without a bound still stops.
                return MusicPage(controls.pageRequests.count > 50 ? [] : full)
            },
            shelf: { _, _ in [] },
            artists: { [] },
            playlists: { [] },
            reachable: { true }
        ))
        await vm.reload()
        #expect(vm.albums.count == 100, "the same albums stand again: \(vm.albums.count)")
        #expect(controls.pageRequests.count == 2,
                "the walk asked \(controls.pageRequests.count) pages of a server that ignores the offset")
    }
}
#endif
