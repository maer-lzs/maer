// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Synchronization
import Testing
@testable import Maer

/// The reading of the Musopen page, at its run: every answer in turn, a
/// failure kept beside what was read, and "Try Again" reading on from
/// where it stood.
@MainActor
struct MusopenPageReadingTests {
    private typealias Cursor = MusopenCatalog.Cursor
    private func item(_ id: String) -> LibraryItem { LibraryItem(id: MusopenCatalog.prefix + id, media: nil, addedAt: nil) }

    /// Answers in order; records where each read started.
    private final class Script {
        var answers: [MusopenPageReading.Answer]
        var asked: [Cursor] = []
        init(_ answers: [MusopenPageReading.Answer]) { self.answers = answers }
        func fetch(_ from: Cursor) -> MusopenPageReading.Answer {
            asked.append(from)
            return answers.isEmpty ? (.failed(reason: "script ran out"), from) : answers.removeFirst()
        }
    }

    @Test("a failure in the middle keeps what was read, stays where it stood and shows a line below the rows")
    func failureInTheMiddle() async {
        let second = Cursor(category: 0, token: "b")
        let script = Script([(.loaded(items: [item("1"), item("2")], fetched: 2), second),
                             (.failed(reason: "offline"), second)])
        var shown = 0
        let state = await MusopenPageReading.readAll(MusopenPageReading(), fetch: { script.fetch($0) }, show: { _ in shown += 1 })
        #expect(state.items.map(\.id) == [item("1").id, item("2").id])
        #expect(state.failed)
        #expect(state.cursor == second)
        #expect(shown == 2, "the page shows what it has after every answer")
        #expect(state.showsFailedLine, "a failure below rows already read stays without a visible state")
    }

    @Test("Try Again reads on from where it stood, and the failure is gone")
    func tryAgainReadsOn() async {
        let second = Cursor(category: 0, token: "b")
        var failed = MusopenPageReading()
        failed.items = [item("1")]
        failed.cursor = second
        failed.failed = true
        let script = Script([(.loaded(items: [item("3")], fetched: 1), nil)])
        let state = await MusopenPageReading.readAll(failed, fetch: { script.fetch($0) }, show: { _ in })
        #expect(script.asked == [second], "Try Again never read")
        #expect(state.items.map(\.id) == [item("1").id, item("3").id])
        #expect(!state.failed)
        #expect(state.cursor == nil)
        #expect(!state.showsFailedLine)
    }

    @Test("a failure with nothing read is the page's own failed state, not a line")
    func failureWithNothingRead() async {
        let script = Script([(.failed(reason: "offline"), Cursor())])
        let state = await MusopenPageReading.readAll(MusopenPageReading(), fetch: { script.fetch($0) }, show: { _ in })
        #expect(state.failed && state.items.isEmpty)
        #expect(!state.showsFailedLine)
    }

    @Test("answers whose files all stay out are read past; a reader that does not move stops")
    func edges() async {
        let b = Cursor(category: 0, token: "b"), c = Cursor(category: 1, token: nil)
        let script = Script([(.loaded(items: [], fetched: 50), b), (.loaded(items: [item("9")], fetched: 50), c),
                             (.loaded(items: [], fetched: 0), c)])
        let state = await MusopenPageReading.readAll(MusopenPageReading(), fetch: { script.fetch($0) }, show: { _ in })
        #expect(state.items.map(\.id) == [item("9").id])
        #expect(state.cursor == c, "the reader stopped where it no longer moved")
        #expect(!state.failed)
    }

    @Test("the loader of the page reads every answer within its limit, tells the page after each, and notes the catalog as read only when nothing failed")
    func thePageReadsThroughIt() async {
        let before = MusopenLoader.musopenReadToEnd
        defer { MusopenLoader.musopenReadToEnd = before }
        let asked = Mutex(0)
        var clients = CatalogClients.live
        // A source that always points on: only the limit ends the reading.
        clients.musopen = MusopenSeam(row: { _, _ in MusopenCatalog.Page() }, next: { _ in
            let count = asked.withLock { $0 += 1; return $0 }
            return (MusopenCatalog.Page(), Cursor(category: 0, token: "t\(count)"))
        })
        var shown = 0
        MusopenLoader.musopenReadToEnd = false
        let whole = await MusopenLoader.readAll(using: clients) { _ in shown += 1 }
        #expect(asked.withLock { $0 } == MusopenCatalog.readingLimit, "the loader reads past its limit")
        #expect(shown > 1 && !whole.failed, "the page is not told between the answers")
        #expect(MusopenLoader.musopenReadToEnd, "a reading to its limit does not count as read")

        clients.musopen = MusopenSeam(row: { _, _ in MusopenCatalog.Page() }, next: { _ in throw URLError(.notConnectedToInternet) })
        let failed = await MusopenLoader.readAll(using: clients)
        #expect(failed.failed)
        #expect(!MusopenLoader.musopenReadToEnd, "a failed reading counts as read, so the end of a movement never reads again")
    }

    /// The switch of the source goes off while a request waits: the request
    /// ends as cancelled, the task that reads lives on.
    @Test("a reading its source refused does not count as read, and the next movement reads again")
    func aRefusedReadingIsNoReading() async {
        let before = MusopenLoader.musopenReadToEnd
        defer { MusopenLoader.musopenReadToEnd = before }
        let asked = Mutex(0)
        var refusing = CatalogClients.live
        refusing.musopen = MusopenSeam(row: { _, _ in MusopenCatalog.Page() }, next: { _ in
            asked.withLock { $0 += 1 }
            throw CancellationError()
        })
        let clients = refusing
        MusopenLoader.musopenReadToEnd = false
        #expect(await !MusopenLoader.readAll(using: clients).failed, "the precondition: a refusal is no failure")
        #expect(!MusopenLoader.musopenReadToEnd, "nothing was read, and the catalog counts as read until the next start")

        MusopenLoader.musopenReadToEnd = false
        asked.withLock { $0 = 0 }
        let prefetch = MusopenPrefetch()
        for round in 1...2 {
            prefetch.begin(title: MusopenPrefetchTests.movement, readToEnd: MusopenLoader.musopenReadToEnd) {
                await MusopenLoader.readsToEnd(using: clients)
            }
            await eventually("movement \(round) reads the catalog and lets the refused reading go") {
                asked.withLock { $0 } == round && !prefetch.isReading
            }
        }
    }

    /// Left in the middle of the reading, the page stands half read when it
    /// appears again; it reads on from where it stood. A failure waits for
    /// Try Again, the end reads nothing more.
    @Test("a page that appears again reads on while its reading is open and not failed")
    func readsOnWhenItAppearsAgain() {
        var halfway = MusopenPageReading()
        halfway.items = [item("1")]
        halfway.cursor = Cursor(category: 0, token: "b")
        #expect(halfway.readsOnAppear, "the page left in the middle stays half read")
        #expect(MusopenPageReading().readsOnAppear, "a new page reads")
        var failed = halfway
        failed.failed = true
        #expect(!failed.readsOnAppear, "a failure waits for Try Again")
        var done = halfway
        done.cursor = nil
        #expect(!done.readsOnAppear, "a page read to its end reads nothing more")
    }
}
#endif
