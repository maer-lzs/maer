// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog
import Synchronization

/// The one place every request to a server passes before it is sent and
/// after its answer: at most `HostCourtesyRule.concurrent` requests at once
/// to a foreign host, the MusicBrainz group one per second, and a whole
/// host rests after a 429 or 503 for as long as it asked, and for
/// `HostCourtesyRule.refusalRest` after it turned the connection away. It
/// is the ONE ledger of a host's rest: every way to the host reads it, so a
/// cover or a runtime no longer knocks where a catalog query was just
/// turned away. The rule itself is pure (`HostCourtesyRule`); this actor
/// only keeps the state per group.
///
/// The person's own servers (the addresses in `KnownServers`) have no cap
/// and no spacing, and a refused connection does not rest them; a rest
/// they ask for with 429 or 503 is kept like any other. The
/// device itself (loopback) is no service and passes untouched.
///
/// A question a person just pressed for (`LookupOccasion.isDeliberate`: "test
/// connection", a sign-in) passes the rest after a refused connection: an
/// address that is not remembered yet is a foreign host, and the press must
/// get the answer of now, not the one from thirty seconds ago; an answer it
/// brings back ends that rest for everyone. A 429 or 503 holds it like
/// everything else. The copy of the own hosts is dropped
/// whenever `KnownServers` change, so a just-remembered address is own at
/// once.
///
/// A slot is handed on by continuation, so waiting for a slot sleeps
/// nowhere; only a rest and the group spacing wait on the clock, in one
/// place. A rest longer than `HostCourtesyRule.longestWait` ends the
/// request without asking (`Resting`).
actor HostCourtesy {
    static let shared = HostCourtesy()

    /// What `enter` hands out and `leave` takes back.
    struct Pass: Sendable {
        let group: String
        let counted: Bool
        var ownServer = false
    }

    /// A request that met a long rest and was not sent.
    struct Resting: EndedUnasked {
        let host: String
        let remaining: Duration
    }

    private struct State {
        var inFlight = 0
        var waiting: [CheckedContinuation<Void, Never>] = []
        var nextStart: ContinuousClock.Instant?
        var restUntil: ContinuousClock.Instant?
        /// Whether the rest comes from a refused connection (a deliberate
        /// question passes it) rather than from a 429 or 503 (nothing does).
        var restsForRefusal = false
        var restsInARow = 0
        var asked = 0
        var held = 0
        var refused = 0

        /// Takes a rest, but never shortens one the host asked for: of
        /// requests sent together, a later answer without `Retry-After` or
        /// a refused connection must not end the hour an earlier one named.
        /// A rest after a refusal gives way to one the host asks for.
        mutating func rest(until: ContinuousClock.Instant, forRefusal: Bool, now: ContinuousClock.Instant) {
            if let restUntil, !restsForRefusal, restUntil > now, forRefusal || restUntil >= until { return }
            restUntil = until
            restsForRefusal = forRefusal
        }
    }

    private var states: [String: State] = [:]
    private let ownHosts: @Sendable () -> Set<String>
    private var knownOwn: (hosts: Set<String>, readAt: ContinuousClock.Instant)?
    private var watchesKnownServers = false
    /// The clock of every rest and spacing, and the wait on it.
    private nonisolated let time: @Sendable () -> ContinuousClock.Instant
    private let sleep: @Sendable (ContinuousClock.Instant) async throws -> Void

    /// `ownHosts` gives a witness its own set; the app reads `KnownServers`.
    /// Either way the copy is dropped when `KnownServers` announce a change.
    /// `time` and `sleep` give a witness a clock it moves by hand.
    init(ownHosts: @escaping @Sendable () -> Set<String> = { HostCourtesy.knownServerHosts() },
         time: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now },
         sleep: @escaping @Sendable (ContinuousClock.Instant) async throws -> Void = {
             try await Task.sleep(until: $0, clock: .continuous)
         }) {
        self.ownHosts = ownHosts
        self.time = time
        self.sleep = sleep
    }

    /// Registered with the first question about an own host, not in `init`:
    /// an actor cannot hand itself to a closure before it exists. The
    /// observer holds the actor weakly and is never removed; the app's
    /// instance lives as long as the app.
    private func watchKnownServersIfNeeded() {
        guard !watchesKnownServers else { return }
        watchesKnownServers = true
        NotificationCenter.default.addObserver(
            forName: KnownServers.didChange, object: nil, queue: nil) { [weak self] _ in
            Task { await self?.forgetOwnHosts() }
        }
    }

    /// Whether the host of an address rests now, readable without awaiting
    /// for the ways that pass the gate by (AVFoundation builds its items at
    /// once). The same rests as the gate's, written where they are set.
    nonisolated func rests(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        let group = HostCourtesyRule.group(of: host)
        let now = time()
        return board.withLock { ($0[group]).map { $0 > now } ?? false }
    }

    private nonisolated let board = Mutex<[String: ContinuousClock.Instant]>([:])

    nonisolated static func knownServerHosts() -> Set<String> {
        KnownServers.ownHosts()
    }

    static let loopback = PodcastFeedAddress.loopback

    // MARK: - The two calls

    func enter(_ url: URL?) async throws -> Pass {
        guard let host = url?.host()?.lowercased(), !Self.loopback.contains(host) else {
            return Pass(group: "", counted: false)
        }
        let group = HostCourtesyRule.group(of: host)
        let own = isOwn(host)
        let allowance = HostCourtesyRule.allowance(group: group, isOwnServer: own)
        var heldOnce = false
        while true {
            let now = time()
            var until: ContinuousClock.Instant?
            if let rest = states[group]?.restUntil, rest > now,
               !(states[group]?.restsForRefusal == true && LookupOccasion.isDeliberate) {
                let remaining = now.duration(to: rest)
                if remaining > HostCourtesyRule.longestWait {
                    states[group, default: State()].held += 1
                    throw Resting(host: host, remaining: remaining)
                }
                until = rest
            }
            if allowance.spacing != nil, let next = states[group]?.nextStart, next > now {
                until = max(until ?? next, next)
            }
            if let until {
                if !heldOnce { heldOnce = true; states[group, default: State()].held += 1 }
                try await sleep(until)
                continue
            }
            if let cap = allowance.concurrent, states[group, default: State()].inFlight >= cap {
                if !heldOnce { heldOnce = true; states[group, default: State()].held += 1 }
                await withCheckedContinuation { states[group, default: State()].waiting.append($0) }
                continue
            }
            break
        }
        states[group, default: State()].inFlight += 1
        states[group, default: State()].asked += 1
        if let spacing = allowance.spacing { states[group, default: State()].nextStart = time() + spacing }
        return Pass(group: group, counted: true, ownServer: own)
    }

    /// `status` nil is a request that ended without an answer; `refused`
    /// says the host turned the connection away.
    func leave(_ pass: Pass, status: Int?, retryAfter: String?, refused: Bool = false) {
        guard pass.counted, var state = states[pass.group] else { return }
        state.inFlight = max(0, state.inFlight - 1)
        // Every waiter wakes and asks again: a woken one that meets a long
        // rest gives up, and a wake spent on it alone left the others
        // parked with nothing in flight to free them.
        let woken = state.waiting
        state.waiting = []
        for waiter in woken { waiter.resume() }
        if refused, HostCourtesyRule.restsAfterRefusal(isOwnServer: pass.ownServer) {
            let now = time()
            state.rest(until: now + HostCourtesyRule.refusalRest, forRefusal: true, now: now)
            state.refused += 1
            Logger.library.notice("COURTESY rest group=\(pass.group, privacy: .public) reason=refused seconds=\(HostCourtesyRule.refusalRest.components.seconds)")
        } else if let status, HostCourtesyRule.asksToRest(status: status) {
            let rest = HostCourtesyRule.rest(retryAfter: retryAfter, restsInARow: state.restsInARow, now: Date())
            let now = time()
            state.rest(until: now + rest, forRefusal: false, now: now)
            state.restsInARow += 1
            state.refused += 1
            Logger.library.notice("COURTESY rest group=\(pass.group, privacy: .public) status=\(status) seconds=\(rest.components.seconds)")
        } else if let status, (200..<400).contains(status) {
            state.restsInARow = 0
            // An answer out of a refusal rest says the host is back: the
            // rest ends for everyone. A 429 or 503 rest lets no answer
            // through, so there is nothing to end there.
            if state.restsForRefusal { state.restUntil = nil }
        }
        states[pass.group] = state
        let restUntil = state.restUntil
        board.withLock { $0[pass.group] = restUntil }
    }

    /// One line per group for the session so far: asked, held, refused.
    /// Written when the app goes to the background, so a device run brings
    /// the numbers.
    func report() {
        for (group, state) in states.sorted(by: { $0.key < $1.key }) where state.asked + state.held > 0 {
            Logger.library.notice("COURTESY group=\(group, privacy: .public) asked=\(state.asked) held=\(state.held) refused=\(state.refused)")
        }
    }

    /// The numbers for a witness.
    func counts(group: String) -> (inFlight: Int, asked: Int, held: Int, refused: Int) {
        let state = states[group] ?? State()
        return (state.inFlight, state.asked, state.held, state.refused)
    }

    /// How long a group still rests; nil when it does not. For a witness.
    func restRemaining(group: String) -> Duration? {
        let now = time()
        guard let rest = states[group]?.restUntil, rest > now else { return nil }
        return now.duration(to: rest)
    }

    /// Whether the host is one of the person's own servers, from a copy that
    /// is at most a minute old and dropped when the servers change. Not
    /// private, so a witness can watch the copy being dropped.
    func isOwn(_ host: String) -> Bool {
        watchKnownServersIfNeeded()
        let now = time()
        if let known = knownOwn, known.readAt.duration(to: now) < .seconds(60) {
            return known.hosts.contains(host)
        }
        let hosts = ownHosts()
        knownOwn = (hosts, now)
        return hosts.contains(host)
    }

    private func forgetOwnHosts() {
        knownOwn = nil
    }
}
