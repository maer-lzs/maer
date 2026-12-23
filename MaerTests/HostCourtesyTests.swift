// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import os
@testable import Maer

/// Courtesy toward third-party services: at most four requests
/// at once per host, MusicBrainz and the Cover Art Archive together
/// at most one per second, and after 429 or 503 the whole host rests as
/// long as it asks, an own server too. The cases wait for the courtesy's own
/// counter of held requests and move its clock by hand; the limit makes a
/// request that is never held fail instead of hang.
@Suite(.timeLimit(.minutes(1)))
struct HostCourtesyTests {
    /// Turns until the courtesy counts at least `count` held requests of
    /// the group of `host`.
    private static func held(_ courtesy: HostCourtesy, host: String, atLeast count: Int) async {
        let group = HostCourtesyRule.group(of: host)
        while await courtesy.counts(group: group).held < count { await Task.yield() }
    }

    // MARK: - The rule, pure

    @Test("Rule: MusicBrainz and the Cover Art Archive are one group, Wikidata and Commons a second, every other host its own")
    func groups() {
        #expect(HostCourtesyRule.group(of: "musicbrainz.org") == "musicbrainz")
        #expect(HostCourtesyRule.group(of: "coverartarchive.org") == "musicbrainz")
        #expect(HostCourtesyRule.group(of: "beta.MusicBrainz.org") == "musicbrainz")
        #expect(HostCourtesyRule.group(of: "www.wikidata.org") == "wikimedia")
        #expect(HostCourtesyRule.group(of: "commons.wikimedia.org") == "wikimedia")
        #expect(HostCourtesyRule.group(of: "notmusicbrainz.org") == "notmusicbrainz.org", "a suffix is a domain, not a string")
        #expect(HostCourtesyRule.group(of: "archive.org") == "archive.org")
    }

    @Test("Rule: third-party four at once, MusicBrainz one per second, Wikimedia one after the other, own servers without a cap")
    func allowances() {
        #expect(HostCourtesyRule.allowance(group: "archive.org", isOwnServer: false)
                == .init(concurrent: 4, spacing: nil))
        #expect(HostCourtesyRule.allowance(group: "musicbrainz", isOwnServer: false)
                == .init(concurrent: 1, spacing: .seconds(1)))
        #expect(HostCourtesyRule.allowance(group: "wikimedia", isOwnServer: false)
                == .init(concurrent: 1, spacing: nil))
        #expect(HostCourtesyRule.allowance(group: "abs.home", isOwnServer: true)
                == .init(concurrent: nil, spacing: nil))
        #expect(HostCourtesyRule.asksToRest(status: 429) && HostCourtesyRule.asksToRest(status: 503))
        #expect(!HostCourtesyRule.asksToRest(status: 500) && !HostCourtesyRule.asksToRest(status: 404))
    }

    @Test("Rule: Retry-After in seconds or as a date, otherwise 2, 4, 8 up to 60 seconds, at most one hour")
    func rests() {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        #expect(HostCourtesyRule.rest(retryAfter: "120", restsInARow: 0, now: now) == .seconds(120))
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        let inThirty = formatter.string(from: now.addingTimeInterval(30))
        #expect(HostCourtesyRule.rest(retryAfter: inThirty, restsInARow: 0, now: now) == .seconds(30))
        #expect(HostCourtesyRule.rest(retryAfter: "999999", restsInARow: 0, now: now) == .seconds(3600))
        #expect(HostCourtesyRule.rest(retryAfter: nil, restsInARow: 0, now: now) == .seconds(2))
        #expect(HostCourtesyRule.rest(retryAfter: nil, restsInARow: 1, now: now) == .seconds(4))
        #expect(HostCourtesyRule.rest(retryAfter: "soon", restsInARow: 2, now: now) == .seconds(8))
        #expect(HostCourtesyRule.rest(retryAfter: nil, restsInARow: 9, now: now) == .seconds(60))
    }

    @Test("Rule: only a refused connection lets the host rest, 30 seconds, within the wait limit")
    func onlyARefusalRests() {
        #expect(HostCourtesyRule.isRefusal(URLError(.cannotConnectToHost)))
        // A dropped connection (-1005) also comes from the device's network
        // change; timeout, cancellation, foreign errors say nothing
        // about an overrun host.
        #expect(!HostCourtesyRule.isRefusal(URLError(.networkConnectionLost)))
        #expect(HostCourtesyRule.restsAfterRefusal(isOwnServer: false))
        #expect(!HostCourtesyRule.restsAfterRefusal(isOwnServer: true))
        #expect(!HostCourtesyRule.isRefusal(URLError(.timedOut)))
        #expect(!HostCourtesyRule.isRefusal(URLError(.cancelled)))
        #expect(!HostCourtesyRule.isRefusal(CancellationError()))
        #expect(!HostCourtesyRule.isRefusal(NSError(domain: "x", code: 1)))
        #expect(HostCourtesyRule.refusalRest == .seconds(30))
        #expect(HostCourtesyRule.refusalRest <= HostCourtesyRule.longestWait, "a refusal is waited out, not failed")
    }

    @Test("Rule: a request that ends unasked is no failure, no holdback and no sentence")
    func anUnaskedEndIsNoFailure() {
        let resting = HostCourtesy.Resting(host: "archive.org", remaining: .seconds(60))
        for error in [resting as Error, FetchHeldBack()] {
            #expect(error.endedUnasked)
            #expect(!FetchHoldback.starts(after: error), "no holdback for a question never asked")
            #expect(FreeCatalog.logReason(error) == nil, "logs as held, not as failed")
            #expect(FreeCatalog.failureReason(error, online: true) == nil)
        }
        #expect(!URLError(.timedOut).endedUnasked)
        #expect(FetchHoldback.starts(after: URLError(.timedOut)))
    }

    // MARK: - The actor, own instance

    /// A clock the case moves: a wait on it ends when the clock reaches its
    /// end, by `advance` or, with `passes`, at once, and is written down.
    nonisolated final class HandInstant: Sendable {
        private struct State {
            var now = ContinuousClock.now
            var waited: [Duration] = []
        }
        private let state = OSAllocatedUnfairLock(initialState: State())
        private let passes: Bool

        init(passes: Bool = false) { self.passes = passes }

        var now: ContinuousClock.Instant { state.withLock { $0.now } }
        /// Every wait so far, by its length.
        var waited: [Duration] { state.withLock { $0.waited } }
        func advance(_ step: Duration) { state.withLock { $0.now += step } }

        func sleep(until end: ContinuousClock.Instant) async throws {
            state.withLock { state in
                state.waited.append(state.now.duration(to: end))
                if passes { state.now = max(state.now, end) }
            }
            while now < end {
                try Task.checkCancellation()
                await Task.yield()
            }
        }

        func courtesy(ownHosts: Set<String> = []) -> HostCourtesy {
            HostCourtesy(ownHosts: { ownHosts }, time: { [self] in now }, sleep: { [self] in try await sleep(until: $0) })
        }
    }

    @Test("Actor: a refused connection lets the whole host rest, for every path, and the rest ends after its time")
    func aRefusalRestsTheHost() async throws {
        let clock = HandInstant()
        let courtesy = clock.courtesy()
        let pass = try await courtesy.enter(Self.url("archive.org"))
        await courtesy.leave(pass, status: nil, retryAfter: nil, refused: true)
        #expect(await courtesy.restRemaining(group: "archive.org") == .seconds(30))
        #expect(courtesy.rests(Self.url("archive.org")), "the ways past the gate do not see the rest")
        #expect(await courtesy.counts(group: "archive.org").refused == 1)
        #expect(await courtesy.restRemaining(group: "ia800.us.archive.org") == nil,
                "a file server is a machine of its own")
        clock.advance(.seconds(30))
        #expect(await courtesy.restRemaining(group: "archive.org") == nil)
        #expect(!courtesy.rests(Self.url("archive.org")))
    }

    @Test("Actor: a refused connection does NOT let an own server rest, the next request goes at once")
    func aRefusalDoesNotRestAnOwnServer() async throws {
        let clock = HandInstant(passes: true)
        let courtesy = clock.courtesy(ownHosts: ["abs.home.example", "sync.home.example"])
        for host in ["abs.home.example", "sync.home.example"] {
            let first = try await courtesy.enter(Self.url(host))
            await courtesy.leave(first, status: nil, retryAfter: nil, refused: true)
            #expect(await courtesy.restRemaining(group: host) == nil, "\(host) rests after a refusal")
            let second = try await courtesy.enter(Self.url(host))
            await courtesy.leave(second, status: 200, retryAfter: nil)
            #expect(await courtesy.counts(group: host).asked == 2, "both requests went out")
        }
        #expect(clock.waited.isEmpty, "an own server was waited for after a refusal: \(clock.waited)")
        // A 429 from an own server still rests it.
        let pass = try await courtesy.enter(Self.url("abs.home.example"))
        await courtesy.leave(pass, status: 429, retryAfter: "5")
        #expect(await courtesy.restRemaining(group: "abs.home.example") == .seconds(5))
    }

    @Test("Actor: after a refused connection a deliberate question goes at once, an unmarked one waits, a 429 holds both")
    func aDeliberateQuestionPassesTheRefusalRest() async throws {
        let clock = HandInstant()
        let courtesy = clock.courtesy()
        let host = "new.example"
        let first = try await courtesy.enter(Self.url(host))
        await courtesy.leave(first, status: nil, retryAfter: nil, refused: true)
        #expect(await courtesy.restRemaining(group: host) != nil, "the refusal rests the host")
        let pressed = try await LookupOccasion.deliberate { try await courtesy.enter(Self.url(host)) }
        #expect(clock.waited.isEmpty, "the press waited out the rest")
        // The server is still down: the press is refused too, the rest stands.
        await courtesy.leave(pressed, status: nil, retryAfter: nil, refused: true)
        #expect(await courtesy.counts(group: host).asked == 2, "the press did not go out")
        let unmarked = Task { try await courtesy.enter(Self.url(host)) }
        await Self.held(courtesy, host: host, atLeast: 1)
        #expect(await courtesy.counts(group: host).asked == 2, "an unmarked question went out during the rest")
        unmarked.cancel()
        _ = await unmarked.result
        // A 429 holds the press like everything else.
        let asked = try await LookupOccasion.deliberate { try await courtesy.enter(Self.url(host)) }
        await courtesy.leave(asked, status: 429, retryAfter: "5")
        let held = Task { try await LookupOccasion.deliberate { try await courtesy.enter(Self.url(host)) } }
        await Self.held(courtesy, host: host, atLeast: 2)
        #expect(await courtesy.counts(group: host).asked == 3, "the press was asked during a 429 rest")
        clock.advance(.seconds(5))
        await courtesy.leave(try await held.value, status: 200, retryAfter: nil)
        #expect(await courtesy.counts(group: host).asked == 4)
    }

    @Test("Actor: an answer from a refusal rest ends it, the next unmarked question goes at once")
    func anAnswerEndsTheRefusalRest() async throws {
        let clock = HandInstant(passes: true)
        let courtesy = clock.courtesy()
        let first = try await courtesy.enter(Self.url("back.example"))
        await courtesy.leave(first, status: nil, retryAfter: nil, refused: true)
        #expect(await courtesy.restRemaining(group: "back.example") != nil, "the refusal rests the host")
        let pressed = try await LookupOccasion.deliberate { try await courtesy.enter(Self.url("back.example")) }
        await courtesy.leave(pressed, status: 200, retryAfter: nil)
        #expect(await courtesy.restRemaining(group: "back.example") == nil, "the answer left the rest standing")
        let unmarked = try await courtesy.enter(Self.url("back.example"))
        #expect(clock.waited.isEmpty, "an unmarked question waited after the host answered")
        await courtesy.leave(unmarked, status: 200, retryAfter: nil)
        #expect(await courtesy.counts(group: "back.example").asked == 3)
    }

    @Test("Actor: an address just remembered counts at once as an own server, not only after a minute")
    func aJustRememberedAddressIsOwnAtOnce() async throws {
        let own = OwnHosts()
        let courtesy = HostCourtesy(ownHosts: { own.current })
        #expect(await courtesy.isOwn("mine.example") == false, "the host is own before it is remembered")
        own.set(["mine.example"])
        NotificationCenter.default.post(name: KnownServers.didChange, object: nil)
        // The copy is dropped on the actor's next turn.
        await eventually("the copy ends with the change of the servers") { await courtesy.isOwn("mine.example") }
        let pass = try await courtesy.enter(Self.url("mine.example"))
        await courtesy.leave(pass, status: nil, retryAfter: nil, refused: true)
        #expect(await courtesy.restRemaining(group: "mine.example") == nil, "a refusal rested the just-remembered server")
    }

    /// The own servers of a witness, changeable from outside.
    nonisolated final class OwnHosts: Sendable {
        private let lock = NSLock()
        nonisolated(unsafe) private var hosts: Set<String> = []
        var current: Set<String> { lock.withLock { hosts } }
        func set(_ new: Set<String>) { lock.withLock { hosts = new } }
    }

    /// Counts how many `enter` have already returned.
    actor Passed {
        var count = 0
        func add() { count += 1 }
    }

    private static func url(_ host: String) -> URL { URL(string: "https://\(host)/x")! }

    @Test("Actor: never more than four at once to a third-party host, the fifth waits for a slot")
    func capOfFour() async throws {
        let courtesy = HostCourtesy(ownHosts: { [] })
        var passes: [HostCourtesy.Pass] = []
        for _ in 0..<4 { passes.append(try await courtesy.enter(Self.url("a.example"))) }
        let passed = Passed()
        let fifth = Task {
            let pass = try await courtesy.enter(Self.url("a.example"))
            await passed.add()
            return pass
        }
        await Self.held(courtesy, host: "a.example", atLeast: 1)
        #expect(await passed.count == 0, "the fifth request went out beside four")
        #expect(await courtesy.counts(group: "a.example").inFlight == 4)
        await courtesy.leave(passes[0], status: 200, retryAfter: nil)
        let fifthPass = try await fifth.value
        #expect(await passed.count == 1, "a slot that frees goes to the one waiting")
        #expect(await courtesy.counts(group: "a.example").inFlight == 4)
        #expect(await courtesy.counts(group: "a.example").held == 1)
        for pass in passes.dropFirst() + [fifthPass] { await courtesy.leave(pass, status: 200, retryAfter: nil) }
        #expect(await courtesy.counts(group: "a.example").inFlight == 0)
    }

    @Test("Actor: an own server has no cap, the device itself does not go through the rule")
    func ownServerAndLoopback() async throws {
        let courtesy = HostCourtesy(ownHosts: { ["abs.home.example"] })
        for _ in 0..<10 { _ = try await courtesy.enter(Self.url("abs.home.example")) }
        #expect(await courtesy.counts(group: "abs.home.example").inFlight == 10)
        let loop = try await courtesy.enter(URL(string: "http://127.0.0.1:8811/v1")!)
        #expect(!loop.counted)
    }

    @Test("Actor: MusicBrainz and the Cover Art Archive share the one second")
    func musicBrainzSpacing() async throws {
        let clock = HandInstant(passes: true)
        let courtesy = clock.courtesy()
        for host in ["musicbrainz.org", "coverartarchive.org"] {
            await courtesy.leave(try await courtesy.enter(Self.url(host)), status: 200, retryAfter: nil)
        }
        #expect(clock.waited == [.seconds(1)], "two starts in the group stood apart by \(clock.waited)")
        #expect(await courtesy.counts(group: "musicbrainz").asked == 2)
    }

    @Test("Actor: a 429 with Retry-After holds ALL requests to the host for that long, also to an own server")
    func retryAfterHoldsTheWholeHost() async throws {
        let clock = HandInstant()
        let courtesy = clock.courtesy(ownHosts: ["own.example"])
        for host in ["far.example", "own.example"] {
            let pass = try await courtesy.enter(Self.url(host))
            await courtesy.leave(pass, status: host == "own.example" ? 503 : 429, retryAfter: "7")
            let waiting = (0..<2).map { _ in Task { try await courtesy.enter(Self.url(host)) } }
            await Self.held(courtesy, host: host, atLeast: 2)
            clock.advance(.seconds(6))
            #expect(await courtesy.restRemaining(group: host) == .seconds(1))
            #expect(await courtesy.counts(group: host).asked == 1, "\(host) was asked during its rest")
            clock.advance(.seconds(1))
            for waiter in waiting { await courtesy.leave(try await waiter.value, status: 200, retryAfter: nil) }
            #expect(await courtesy.counts(group: host).asked == 3)
            #expect(await courtesy.counts(group: host).refused == 1)
        }
    }

    @Test("Actor: a freed slot reaches every waiter, so one that wakes into a long rest and gives up leaves none behind")
    func aWakeIsNotSpentOnOneWhoGivesUp() async throws {
        let courtesy = HostCourtesy(ownHosts: { [] })
        let first = try await courtesy.enter(Self.url("www.wikidata.org"))
        let ended = Passed()
        let waiters = (0..<2).map { _ in
            Task {
                defer { Task { await ended.add() } }
                return try await courtesy.enter(Self.url("www.wikidata.org"))
            }
        }
        await Self.held(courtesy, host: "www.wikidata.org", atLeast: 2)
        #expect(await ended.count == 0, "both wait behind the one slot")
        await courtesy.leave(first, status: 429, retryAfter: "120")
        // Both wake into the long rest and give up; a waiter left waiting
        // for a leave that never comes holds this until the time limit.
        for waiter in waiters {
            if case .success = await waiter.result { Issue.record("a waiter was asked during the long rest") }
        }
        for waiter in waiters { waiter.cancel() }
    }

    @Test("Actor: a long rest sends nothing, the request ends unasked")
    func aLongRestSendsNothing() async throws {
        let courtesy = HostCourtesy(ownHosts: { [] })
        let pass = try await courtesy.enter(Self.url("busy.example"))
        await courtesy.leave(pass, status: 429, retryAfter: "120")
        await #expect(throws: HostCourtesy.Resting.self) {
            _ = try await courtesy.enter(Self.url("busy.example"))
        }
        #expect(await courtesy.counts(group: "busy.example").asked == 1, "the resting host was asked again")
    }

    // MARK: - The fence over the ways outward

    private static func code(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return SyncContractFenceTests.stripped(try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8))
    }

}
#endif
