// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// An index of the system as slow as a case says: each call is numbered in
/// the order it comes in, and a held one does its work when it is answered.
/// Books and shows share one, so the calls stand in one order.
@MainActor
private final class SlowIndex {
    enum Kind: String { case books, shows }

    private(set) var calls: [String] = []
    /// What the search shows, by kind.
    private(set) var holding: [Kind: Set<String>] = [:]
    /// The calls that are answered only by `answer`, by their number.
    var held: Set<Int> = []
    /// The calls that fail when they are answered, by their number.
    var failing: Set<Int> = []
    /// The calls that do their work when they come in, by their number: only
    /// their answer is late.
    var workedAtOnce: Set<Int> = []
    /// Whether the app waits for a held call too.
    var isWaitedFor = false
    /// Runs when a call comes in, with its number.
    var arrived: (Int) -> Void = { _ in }
    private var waiting: [Int: CheckedContinuation<Void, Never>] = [:]

    init(holding: [Kind: Set<String>] = [:]) { self.holding = holding }

    /// The limit of the next call: a held one has none left, any other has
    /// more than it can need. No case waits a limit out.
    var limit: Duration { held.contains(calls.count) && !isWaitedFor ? .zero : .seconds(60) }

    func isWaiting(_ call: Int) -> Bool { waiting[call] != nil }

    func answer(_ call: Int) {
        held.remove(call)
        waiting.removeValue(forKey: call)?.resume()
    }

    private func run(_ call: String, _ work: () -> Void) async throws {
        let number = calls.count
        calls.append(call)
        arrived(number)
        if workedAtOnce.contains(number) { work() }
        if held.contains(number) { await withCheckedContinuation { waiting[number] = $0 } }
        if failing.contains(number) { throw URLError(.cannotWriteToFile) }
        if !workedAtOnce.contains(number) { work() }
    }

    @available(iOS 27, *)
    func index<Entity>(_ kind: Kind, naming name: @escaping @Sendable (Entity) -> String) -> SpotlightIndex.Index<Entity> {
        SpotlightIndex.Index(
            removeAll: {
                try await self.run("\(kind.rawValue) out") { self.holding[kind] = [] }
            },
            add: { entities in
                let names = entities.map(name).sorted()
                try await self.run("\(kind.rawValue) in " + names.joined(separator: ",")) {
                    self.holding[kind, default: []].formUnion(names)
                }
            })
    }

    /// The stand of one process of the app over this index.
    @available(iOS 27, *)
    func stand(debt: SpotlightIndex.Debt = .ofTheStand()) -> SpotlightIndex.Stand {
        let stand = SpotlightIndex.Stand(books: index(.books, naming: \.itemId), shows: index(.shows, naming: \.id), debt: debt)
        stand.limit = { self.limit }
        return stand
    }
}

/// The system's index may leave a call unanswered. The line of the search
/// goes on without it, and no book of a server left stays in the search.
@MainActor
@Suite(.timeLimit(.minutes(2)))
struct SearchIndexLimitTests {
    private func book(_ id: String) -> BookEntity {
        BookEntity(id: "r-\(id)", itemId: id, title: id, author: nil, narrator: nil, series: nil, genres: [])
    }

    @available(iOS 27, *)
    private func passOfBooks(_ ids: [String]) async {
        let books = ids.map(book)
        await SpotlightIndex.reconcile(books: { books }, signedIn: { true })
    }

    @available(iOS 27, *)
    private func passOfShows(_ ids: [String], signedIn: Bool = true) async {
        let shows = ids.map { PodcastShowEntity(id: $0, title: $0) }
        await SpotlightIndex.reconcileShows(shows: { shows }, showsRead: { true }, signedIn: { signedIn })
    }

    /// Runs `work`, in which the held call `call` gets no answer, to its
    /// end. When the app waits for the answer without a limit, the call is
    /// answered so the case ends, and the case fails here.
    private func withoutAnswer(_ slow: SlowIndex, to call: Int, _ work: @escaping @MainActor () async -> Void) async throws {
        let running = Task { @MainActor in await work() }
        let ended = await TaskWait.ends(running, within: 5)
        if !ended {
            slow.answer(call)
            await running.value
        }
        try #require(ended, "the line waits without end for call \(call): \(slow.calls)")
        await eventually("the precondition: call \(call) came in and is not answered") { slow.isWaiting(call) }
    }

    @Test("a call without an answer ends its turn: the other kind goes on, and the next pass sets the same books anew")
    @available(iOS 27, *)
    func aCallWithoutAnswerHoldsNobody() async throws {
        let slow = SlowIndex()
        slow.held = [0]
        try await SpotlightIndex.$ownStand.withValue(slow.stand()) {
            try await withoutAnswer(slow, to: 0) { await passOfBooks(["a"]) }
            await passOfShows(["s1"])
            #expect(slow.holding[.shows] == ["s1"], "the shows wait for the books: \(slow.calls)")
            await passOfBooks(["a"])
            #expect(slow.holding[.books] == ["a"], "a kind without an answer counts as set: \(slow.calls)")
            await passOfBooks(["a"])
            #expect(slow.calls == ["books out", "shows out", "shows in s1", "books out", "books in a"], "a known kind is set again")

            // The removal given up lands after the books came in.
            slow.answer(0)
            await eventually("the late removal did its work") { slow.holding[.books] == [] }
            await SpotlightIndex.settled()
            await passOfBooks(["a"])
            #expect(slow.holding[.books] == ["a"], "a late removal leaves the search empty: \(slow.calls)")
        }
    }

    @Test("a late add of an old pass puts no book back after a sign out, and the removal is owed until it answered")
    @available(iOS 27, *)
    func aLateAddPutsNothingBack() async throws {
        let slow = SlowIndex()
        slow.held = [1]
        let debt = SpotlightIndex.Debt.ofTheStand()
        try await SpotlightIndex.$ownStand.withValue(slow.stand(debt: debt)) {
            try await withoutAnswer(slow, to: 1) { await passOfBooks(["a"]) }
            SpotlightIndex.forgetInLine()
            await SpotlightIndex.settled()
            #expect(slow.calls == ["books out", "books in a", "books out"], "the sign out does not remove: \(slow.calls)")
            #expect(debt.read(), "the add still open can put the books back, and the next start knows nothing of it")

            slow.answer(1)
            await eventually("the books are taken out once more") { slow.calls.count == 4 }
            await SpotlightIndex.settled()
            #expect(slow.calls.last == "books out" && slow.holding[.books] == [], "books of the account left: \(slow.holding)")
            #expect(!debt.read(), "a removal that succeeded stays owed")
        }
    }

    /// The late removal empties the search after the add of the pass did its
    /// work and before that add is answered.
    @Test("a late removal that lands while a pass adds leaves the kind unknown: the next pass sets the books again")
    @available(iOS 27, *)
    func aLateRemovalDuringAPass() async throws {
        let slow = SlowIndex()
        slow.held = [0, 2]
        slow.workedAtOnce = [2]
        try await SpotlightIndex.$ownStand.withValue(slow.stand()) {
            try await withoutAnswer(slow, to: 0) { await passOfBooks(["a"]) }
            slow.isWaitedFor = true
            let pass = Task { @MainActor in await passOfBooks(["a"]) }
            await eventually("the add waits for its answer") { slow.isWaiting(2) }
            slow.answer(0)
            await eventually("the late removal did its work") { slow.holding[.books] == [] }
            slow.answer(2)
            await pass.value
            await SpotlightIndex.settled()
            await passOfBooks(["a"])
            #expect(slow.holding[.books] == ["a"], "the pass counts as set, the search is empty: \(slow.calls)")
        }
    }

    /// The add lands while the removal of the sign out still waits for its
    /// answer: the removal that follows for it is the one that counts.
    @Test("a removal asked once more for a late add stays owed when it fails")
    @available(iOS 27, *)
    func theRepeatedRemovalStaysOwed() async throws {
        let slow = SlowIndex()
        slow.held = [1, 2]
        slow.workedAtOnce = [2]
        slow.failing = [3]
        let debt = SpotlightIndex.Debt.ofTheStand()
        try await SpotlightIndex.$ownStand.withValue(slow.stand(debt: debt)) {
            try await withoutAnswer(slow, to: 1) { await passOfBooks(["a"]) }
            slow.isWaitedFor = true
            SpotlightIndex.forgetInLine()
            await eventually("the removal of the sign out waits for its answer") { slow.isWaiting(2) }
            slow.answer(1)
            await eventually("the late add put the book back") { slow.holding[.books] == ["a"] }
            slow.answer(2)
            await eventually("the removal is asked once more") { slow.calls.count == 4 }
            await SpotlightIndex.settled()
            #expect(slow.holding[.books] == ["a"], "the precondition: the repeated removal failed")
            #expect(debt.read(), "the book put back is not owed: neither a pass nor the next start takes it out")
            await passOfShows([], signedIn: false)
            #expect(slow.holding[.books] == [], "a book of the account left stays: \(slow.calls)")
            #expect(!debt.read(), "a removal that succeeded stays owed")
        }
    }

    @Test("a late add of the former server leaves only the books of the new one")
    @available(iOS 27, *)
    func aLateAddOfTheFormerServer() async throws {
        let slow = SlowIndex()
        slow.held = [1]
        try await SpotlightIndex.$ownStand.withValue(slow.stand()) {
            try await withoutAnswer(slow, to: 1) { await passOfBooks(["a"]) }
            SpotlightIndex.forgetInLine()
            await passOfBooks(["b"])
            #expect(slow.holding[.books] == ["b"], "the precondition: the new server's books are in")
            slow.answer(1)
            await eventually("the pass of the new server runs once more") { slow.calls.count == 7 }
            await SpotlightIndex.settled()
            #expect(slow.holding[.books] == ["b"], "books of the server left: \(slow.calls)")
        }
    }

    @Test("a late answer of the last call counts: nothing is asked again", arguments: [0, 1])
    @available(iOS 27, *)
    func aLateAnswerOfTheLastCallCounts(call: Int) async throws {
        let slow = SlowIndex()
        slow.held = [call]
        let debt = SpotlightIndex.Debt.ofTheStand()
        try await SpotlightIndex.$ownStand.withValue(slow.stand(debt: debt)) {
            if call == 0 {
                try await withoutAnswer(slow, to: 0) { await SpotlightIndex.forget() }
                #expect(debt.read(), "a removal without an answer is not owed")
            } else {
                try await withoutAnswer(slow, to: 1) { await passOfBooks(["a"]) }
            }
            slow.answer(call)
            let names: Set<String> = call == 0 ? [] : ["a"]
            await eventually("the call did its work") { slow.holding[.books] == names }
            await SpotlightIndex.settled()
            #expect(!debt.read(), "a removal answered late stays owed")
            await passOfBooks(call == 0 ? [] : ["a"])
            #expect(slow.calls.count == call + 1, "what the late answer says is asked again: \(slow.calls)")
        }
    }

    /// The end of the app between two stands: only the debt outlives it.
    @Test("a removal that did not succeed is asked at the next start, once")
    @available(iOS 27, *)
    func aRemovalOutlivesTheApp() async throws {
        let debt = SpotlightIndex.Debt.ofTheStand()
        let before = SlowIndex(holding: [.books: ["a"]])
        before.held = [0]
        try await SpotlightIndex.$ownStand.withValue(before.stand(debt: debt)) {
            try await withoutAnswer(before, to: 0) { await SpotlightIndex.forget() }
        }
        #expect(before.holding[.books] == ["a"], "the precondition: the books are still in the search")

        let after = SlowIndex(holding: before.holding)
        await SpotlightIndex.$ownStand.withValue(after.stand(debt: debt)) {
            SpotlightIndex.removeOwedAtStart(signedIn: { false })
            await SpotlightIndex.settled()
            #expect(after.holding[.books] == [], "the books of the account left outlive the start: \(after.calls)")
        }
        let later = SlowIndex()
        await SpotlightIndex.$ownStand.withValue(later.stand(debt: debt)) {
            SpotlightIndex.removeOwedAtStart(signedIn: { false })
            await SpotlightIndex.settled()
            #expect(later.calls.isEmpty, "a start without a debt asks the search: \(later.calls)")
        }
        before.answer(0)
    }

    nonisolated enum NextPass: CaseIterable, Sendable { case shows, showsUnread, booksSignedOut, booksUnread }

    @Test("a removal that failed is asked again by the next pass that sets no books itself", arguments: NextPass.allCases)
    @available(iOS 27, *)
    func aFailedRemovalIsAskedAgain(next: NextPass) async {
        let slow = SlowIndex(holding: [.books: ["a"]])
        slow.failing = [0]
        await SpotlightIndex.$ownStand.withValue(slow.stand()) {
            await SpotlightIndex.forget()
            #expect(slow.holding[.books] == ["a"], "the precondition: the removal failed")
            for _ in 0..<2 {
                switch next {
                case .shows: await passOfShows([], signedIn: false)
                case .showsUnread: await SpotlightIndex.reconcileShows(shows: { [] }, showsRead: { false }, signedIn: { false })
                case .booksSignedOut: await SpotlightIndex.reconcile(books: { [] }, signedIn: { false })
                case .booksUnread: await SpotlightIndex.reconcile(books: { nil }, signedIn: { true })
                }
            }
            #expect(slow.holding[.books] == [], "the books of the account left stay: \(slow.calls)")
            #expect(slow.calls.filter { $0 == "books out" }.count == 2, "asked again after it succeeded: \(slow.calls)")
        }
    }

    /// Known books of the server signed in now are not taken out for a debt
    /// of the one before.
    @Test("the books of a new server end the debt of the one before")
    @available(iOS 27, *)
    func theNewServersBooksEndTheDebt() async {
        let slow = SlowIndex(holding: [.books: ["a"]])
        slow.failing = [0]
        let debt = SpotlightIndex.Debt.ofTheStand()
        await SpotlightIndex.$ownStand.withValue(slow.stand(debt: debt)) {
            await SpotlightIndex.forget()
            #expect(debt.read(), "a removal that failed is not owed")
            await passOfBooks(["b"])
            await passOfShows(["s1"])
            #expect(slow.holding[.books] == ["b"], "\(slow.calls)")
            #expect(!debt.read(), "the next start takes the new server's books out")
        }
    }

    /// The new server's pass has no answer yet while the removal for the
    /// former one is owed: a change of the shows leaves the books alone.
    @Test("with someone signed in a pass of the shows takes no books out for a debt")
    @available(iOS 27, *)
    func aPassOfTheShowsLeavesTheNewServersBooks() async throws {
        let slow = SlowIndex(holding: [.books: ["a"]])
        slow.failing = [0]
        slow.held = [2]
        let debt = SpotlightIndex.Debt.ofTheStand()
        try await SpotlightIndex.$ownStand.withValue(slow.stand(debt: debt)) {
            await SpotlightIndex.forget()
            try await withoutAnswer(slow, to: 2) { await passOfBooks(["b"]) }
            #expect(debt.read(), "the precondition: the removal is still owed")
            await passOfShows(["s1"])
            slow.answer(2)
            await eventually("the new server's books came in") { slow.holding[.books] == ["b"] }
            await SpotlightIndex.settled()
            #expect(slow.holding[.books] == ["b"], "the new server's books went out: \(slow.calls)")
            #expect(slow.calls == ["books out", "books out", "books in b", "shows out", "shows in s1"], "\(slow.calls)")
            #expect(!debt.read(), "known books of the new server leave the debt open")
        }
    }

    /// Signed out under a build that kept no debt: the books may still be in
    /// the search, and nothing says so.
    @Test("the first start with no one signed in removes the books once, a start with someone signed in never", .ownStores)
    @available(iOS 27, *)
    func anOldSignOutIsOwedOnce() async {
        let slow = SlowIndex(holding: [.books: ["a"]])
        func start(signedIn: Bool) async {
            await SpotlightIndex.$ownStand.withValue(slow.stand(debt: .kept)) {
                SpotlightIndex.removeOwedAtStart(signedIn: { signedIn })
                await SpotlightIndex.settled()
            }
        }
        await start(signedIn: true)
        #expect(slow.calls.isEmpty, "the books of the one signed in go out: \(slow.calls)")
        await start(signedIn: false)
        #expect(slow.holding[.books] == [], "the books of an old sign out stay: \(slow.calls)")
        await start(signedIn: false)
        #expect(slow.calls == ["books out"], "asked at every start: \(slow.calls)")
    }

    /// The launch as the app asks it: the answer comes from the keychain, and
    /// one that is locked says nothing about a sign out.
    @Test("the launch reads the sign-in from the keychain: stored or locked, nothing goes; gone, the books go", .ownStores)
    @available(iOS 27, *)
    func theLaunchAsksTheKeychain() async throws {
        let own = try #require(OwnStores.current)
        let slow = SlowIndex(holding: [.books: ["a"]])
        func launch() async {
            await SpotlightIndex.$ownStand.withValue(slow.stand(debt: .kept)) {
                SpotlightIndex.removeOwedAtStart()
                await SpotlightIndex.settled()
            }
        }
        KeychainStore.save("https://abs.example", forKey: KeychainKey.serverURL)
        KeychainStore.save("token", forKey: KeychainKey.apiToken)
        await launch()
        #expect(slow.calls.isEmpty, "the books of the one signed in go out: \(slow.calls)")
        KeychainStore.delete(forKey: KeychainKey.apiToken)
        own.keychain.lock()
        await launch()
        #expect(slow.calls.isEmpty, "a locked keychain counts as signed out: \(slow.calls)")
        own.keychain.lock(false)
        await launch()
        #expect(slow.calls == ["books out"] && slow.holding[.books] == [], "the books of an old sign out stay: \(slow.calls)")
    }

    /// A sign out while a pass writes: its removal waits in line, and the
    /// end of the pass is no end of the debt.
    @Test("a removal is owed from the moment it is asked until it ran")
    @available(iOS 27, *)
    func aRemovalIsOwedFromTheAsking() async {
        let slow = SlowIndex()
        slow.held = [0]
        slow.isWaitedFor = true
        let debt = SpotlightIndex.Debt.ofTheStand()
        var owed: [Int: Bool] = [:]
        slow.arrived = { owed[$0] = debt.read() }
        await SpotlightIndex.$ownStand.withValue(slow.stand(debt: debt)) {
            let pass = Task { @MainActor in await passOfBooks(["a"]) }
            await eventually("the pass is under way") { slow.isWaiting(0) }
            SpotlightIndex.forgetInLine()
            #expect(debt.read(), "an end of the app now loses the removal")
            slow.answer(0)
            await pass.value
            await SpotlightIndex.settled()
            #expect(slow.calls == ["books out", "books in a", "books out"], "\(slow.calls)")
            #expect(owed == [0: false, 1: true, 2: true], "the pass before it ended the debt: \(owed)")
            #expect(!debt.read(), "a removal that ran stays owed")
        }
    }

    @Test("what a late answer does")
    @available(iOS 27, *)
    func theLateAnswerAsATable() {
        let rows: [(outcome: Set<String>, failed: Bool, isLast: Bool, wanted: Set<String>, step: SpotlightIndex.Late)] = [
            ([], false, true, [], .counts), (["a"], false, true, ["a"], .counts), ([], false, true, ["a"], .counts),
            ([], true, true, [], .nothing), (["a"], true, true, ["a"], .nothing),
            ([], false, false, [], .nothing), (["a"], false, false, ["a"], .nothing),
            ([], false, false, ["a"], .unknown),
            (["a"], false, false, [], .again), (["a"], false, false, ["b"], .again), (["a"], true, false, [], .again),
        ]
        for row in rows {
            let step = SpotlightIndex.late(leaving: row.outcome, failed: row.failed, isLast: row.isLast, wanted: row.wanted)
            #expect(step == row.step, "\(row)")
        }
    }

    @Test("the app gives an answer longer than the slowest one measured")
    @available(iOS 27, *)
    func theLimitIsBeyondASlowAnswer() {
        let stand = SpotlightIndex.Stand(books: SlowIndex().index(.books, naming: \.itemId), shows: SlowIndex().index(.shows, naming: \.id))
        #expect(stand.limit() > .seconds(37), "a slow answer under load is given up")
    }

    @Test("the app keeps what is owed in the settings of the device, from the asking on", .ownStores)
    @available(iOS 27, *)
    func theAppKeepsTheDebt() async throws {
        let own = try #require(OwnStores.current)
        #expect(!SpotlightIndex.Debt.kept.read(), "the precondition: nothing is owed")
        SpotlightIndex.forgetInLine()
        #expect(own.reopened.bool(forKey: AppStorageKeys.searchBooksOwed), "a removal asked is gone with the app")
        #expect(SpotlightIndex.Debt.kept.read())
        await SpotlightIndex.settled()
        SpotlightIndex.Debt.kept.write(false)
        #expect(own.reopened.object(forKey: AppStorageKeys.searchBooksOwed) == nil, "a debt paid leaves its key")
    }
}
#endif
