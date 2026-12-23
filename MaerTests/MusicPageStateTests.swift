// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// No music surface says "none" without a server having been asked. One
/// decision (`MusicPageState`), one way to load (`MusicPageLoad`), one body
/// (`MusicPageBody`), and a fence over every view that asks the device's
/// music server.
@MainActor
struct MusicPageStateTests {
    private struct Boom: Error {}

    @Test("without a server never empty and never an error, a failure on an empty page is the error, a full page stays")
    func theDecision() {
        #expect(MusicPageState.of(serverMissing: true, asked: true, isEmpty: true, isLoading: false, failure: nil) == .missing)
        #expect(MusicPageState.of(serverMissing: true, asked: true, isEmpty: true, isLoading: true, failure: "x") == .missing)
        #expect(MusicPageState.of(serverMissing: true, asked: true, isEmpty: false, isLoading: false, failure: nil) == .missing,
                "a server that went away replaces a full page with the way out")
        #expect(MusicPageState.of(serverMissing: false, asked: true, isEmpty: false, isLoading: false, failure: "x") == .content,
                "stale beats empty: a later failure keeps the page")
        #expect(MusicPageState.of(serverMissing: false, asked: true, isEmpty: true, isLoading: true, failure: nil) == .loading)
        #expect(MusicPageState.of(serverMissing: false, asked: true, isEmpty: true, isLoading: false, failure: "x") == .failed("x"))
        #expect(MusicPageState.of(serverMissing: false, asked: true, isEmpty: true, isLoading: false, failure: nil) == .empty)
    }

    @Test("a change of the sources always asks reachability, loads only where there was no server before")
    func theSourcesChange() {
        #expect(MusicPageState.onSourcesChange(reachableNow: false, wasMissing: false, asked: true) == .showMissing)
        #expect(MusicPageState.onSourcesChange(reachableNow: false, wasMissing: true, asked: true) == .keep)
        #expect(MusicPageState.onSourcesChange(reachableNow: true, wasMissing: true, asked: true) == .reload)
        #expect(MusicPageState.onSourcesChange(reachableNow: true, wasMissing: false, asked: true) == .keep,
                "a page with its server is not asked again")
        #expect(MusicPageState.onSourcesChange(reachableNow: true, wasMissing: false, asked: false) == .reload,
                "a page that never asked and whose server came loads")
        #expect(MusicPageState.onSourcesChange(reachableNow: false, wasMissing: false, asked: false) == .showMissing)
        // Another account answers: a full page starts over.
        #expect(MusicPageState.onSourcesChange(reachableNow: true, wasMissing: false, asked: true, accountChanged: true) == .startOver)
        #expect(MusicPageState.onSourcesChange(reachableNow: false, wasMissing: false, asked: true, accountChanged: true) == .showMissing)
    }

    @Test("after an account switch the music page discards the lists of the former account, even if loading the new one fails")
    @MainActor
    func anAccountSwitchDropsTheFormerLists() async throws {
        @MainActor final class Server { var account = "a"; var fails = false }
        let server = Server()
        let source = MusicSource(
            albumsPage: { _, _, _ in [] },
            shelf: { _, _ in [] },
            artists: { [] },
            playlists: {
                if server.fails { throw Boom() }
                // A name of its own: a playlist named by its id is junk and
                // never shown (`PlaylistPresentation.realPlaylists`).
                return [MusicPlaylist(id: server.account, itemId: server.account, name: "Playlist of \(server.account)",
                                      songCount: 1, duration: nil, changedAt: nil)]
            })
        let model = MusicViewModel(source: source)
        await model.loadIfNeeded()
        #expect(model.playlists.map(\.id) == ["a"])
        // Another user at the same server; the new account's lists fail.
        server.account = "b"
        server.fails = true
        MusicAccountSwitch.generation += 1
        await model.sourcesChanged()
        #expect(model.playlists.isEmpty, "the former account's playlists stayed: \(model.playlists.map(\.id))")
        // The next change loads the new account's.
        server.fails = false
        MusicAccountSwitch.generation += 1
        await model.sourcesChanged()
        #expect(model.playlists.map(\.id) == ["b"])
    }

    @Test("the load path asks the server first, a failure becomes the sentence of the page, a cancellation decides nothing")
    func theLoad() async {
        var asked = 0
        let current = { true }
        let missing = await MusicPageLoad.run("probe", reachable: false, isCurrent: current) { asked += 1; return [1] }
        #expect(missing.isMissing && missing.value == nil && missing.failure == nil)
        #expect(asked == 0, "without a server nothing is asked")

        let loaded = await MusicPageLoad.run("probe", reachable: true, isCurrent: current) { asked += 1; return [1, 2] }
        #expect(loaded.value == [1, 2] && !loaded.isMissing && loaded.failure == nil)
        #expect(asked == 1)

        let failed = await MusicPageLoad.run("probe", reachable: true, isCurrent: current) { () async throws -> [Int] in
            throw Boom()
        }
        #expect(failed.failure == ErrorSentence.of(Boom()), "a failure is the page's sentence, never an empty list")
        #expect(failed.value == nil && !failed.isMissing && !failed.isCancelled)

        let cancelled = await MusicPageLoad.run("probe", reachable: true, isCurrent: current) { () async throws -> [Int] in
            throw CancellationError()
        }
        #expect(cancelled.isCancelled && cancelled.failure == nil && cancelled.value == nil)
    }

    // MARK: - Superseded runs

    @Test("a reset during a run: the old run is overtaken, a new one begins, the late end of the old one does not release the new one")
    func thePageRuns() throws {
        var runs = PageRuns()
        let begun = runs.begin()
        let first = try #require(begun)
        #expect(runs.isRunning && runs.begin() == nil, "one page at a time within a generation")
        runs.reset()
        #expect(!runs.isCurrent(first) && !runs.isRunning, "the old run is past its page")
        let begunAgain = runs.begin()
        let second = try #require(begunAgain, "the new generation loads right away")
        runs.end(first)
        #expect(runs.isRunning && runs.begin() == nil, "the late end of the old run leaves the new one running")
        runs.end(second)
        #expect(!runs.isRunning && runs.isCurrent(second))
        let whole = runs.reset()
        let newer = runs.reset()
        #expect(!runs.isCurrent(whole) && runs.isCurrent(newer), "a whole load is a new generation each time, the newest wins")
    }

    /// The fetch answers only after the page was reset: the answer, value
    /// or failure, decides nothing.
    @Test("a fetcher that answers after the reset decides nothing")
    func aSupersededRunDecidesNothing() async {
        final class Page { var runs = PageRuns() }
        let page = Page()
        let run = page.runs.reset()
        let late = await MusicPageLoad.run("probe", reachable: true, isCurrent: { page.runs.isCurrent(run) }) {
            // The reload happens while this answer is on its way.
            page.runs.reset()
            return [7, 8]
        }
        #expect(late.isCancelled && late.value == nil, "the old answer does not land on the new list")

        let run2 = page.runs.reset()
        let lateFailure = await MusicPageLoad.run("probe", reachable: true, isCurrent: { page.runs.isCurrent(run2) }) {
            () async throws -> [Int] in
            page.runs.reset()
            throw Boom()
        }
        #expect(lateFailure.isCancelled && lateFailure.failure == nil,
                "nor does its failure become the new page's sentence")

        let run3 = page.runs.reset()
        let onTime = await MusicPageLoad.run("probe", reachable: true, isCurrent: { page.runs.isCurrent(run3) }) { [9] }
        #expect(onTime.value == [9], "the precondition: an answer of the current run lands")
    }

    // MARK: - Fence

    /// Every view that asks the device's music server (`musicProvider`
    /// without `(for:` or `(serving:`, which name another source) draws
    /// `MusicPageBody` and listens to the sources, or stands in the stock
    /// with its reason.
    nonisolated static let stock: [String: String] = [
        "HomeView": "its music rows hide themselves when empty and never say none; the rows are their own point",
    ]

    /// The views in one file that ask the device's music server, each with
    /// whether it draws the body and listens to the sources.
    nonisolated static func surfaces(in raw: String) -> [(name: String, drawsBody: Bool, listens: Bool)] {
        musicViews(in: raw).map { view in
            (view.name, view.body.contains("MusicPageBody("),
             view.body.contains(".onMusicSourcesChange") || view.body.contains(".reasksOnSourcesChange("))
        }
    }

    /// The views in one file that ask the device's music server, with the
    /// code of each, found by structure (the view declaration up to the next
    /// type), not by how a call is wrapped.
    nonisolated static func musicViews(in raw: String) -> [(name: String, body: String)] {
        let code = SyncContractFenceTests.stripped(raw)
        let start = #/(?m)^(?:private |fileprivate )?struct (\w+)(?:<[^>\n]*>)?\s*:\s*View\b/#
        let next = #/(?m)^(?:private |fileprivate |final |@MainActor )*(?:struct|class|enum|extension|actor) /#
        let asks = #/(?:^|[^A-Za-z0-9_])musicProvider(?![A-Za-z0-9_(])/#
        var found: [(String, String)] = []
        var rest = code[...]
        while let head = rest.firstMatch(of: start) {
            let afterHead = rest[head.range.upperBound...]
            let end = afterHead.firstMatch(of: next)?.range.lowerBound ?? afterHead.endIndex
            let body = String(afterHead[..<end])
            if body.contains(asks) { found.append((String(head.1), body)) }
            rest = afterHead[end...]
        }
        return found
    }

    /// Before its first run a page has asked nothing: an empty page loads,
    /// it says neither "none" nor an error.
    @Test("before the first run no page says empty, it loads")
    func beforeTheFirstRunThePageLoads() {
        #expect(MusicPageState.of(serverMissing: false, asked: false, isEmpty: true, isLoading: false, failure: nil) == .loading,
                "the first frame said none before the server was asked")
        #expect(MusicPageState.of(serverMissing: false, asked: false, isEmpty: true, isLoading: false, failure: "x") == .loading)
        #expect(MusicPageState.of(serverMissing: true, asked: false, isEmpty: true, isLoading: false, failure: nil) == .missing)
        var runs = PageRuns()
        #expect(!runs.hasStarted)
        runs.reset()
        #expect(runs.hasStarted, "a whole load counts as asked")
        var paged = PageRuns()
        _ = paged.begin()
        #expect(paged.hasStarted, "a paged load counts as asked")
    }
}
#endif
