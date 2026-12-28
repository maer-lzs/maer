// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Asks how the streams of a title's tracks are asked, for a server with
/// headers (`ServerHeaders.stream`) and for a source that attaches a
/// sign-in (`SignInStream.plan`): the track a start begins with before the
/// start, and then only the tracks playback will need soon (`window`). The
/// asks ahead run at most `limit` at a time, in the order they are handed
/// in; a plan wanted now is asked at once. Each plan is kept for the title:
/// every load of a title makes a planner of its own.
@MainActor
final class StreamPlanner {
    typealias Ask = @Sendable (URL) async -> ServerHeaders.Stream

    private let ask: Ask
    let limit: Int
    private(set) var plans: [URL: ServerHeaders.Stream] = [:]
    /// The asks on their way, one per address: a plan wanted while its
    /// address is asked waits for that ask, from a jump, a start or a
    /// window alike.
    private var asking: [URL: Task<ServerHeaders.Stream, Never>] = [:]
    /// The waits of the windows for their plans, each until it is done.
    private var ahead: [UUID: Task<Void, Never>] = [:]
    #if DEBUG
    /// The tasks a stop let go, for a witness that waits until none of
    /// them can ask or land any more (`_testSettled`).
    private var stoppedTasks: [Task<Void, Never>] = []
    #endif
    /// How many asks run now, and the asks waiting for their turn, first
    /// in first out (`TurnLine`).
    private var line: TurnLine<URL, CheckedContinuation<Void, Never>>
    /// Set by `stop()`: nothing is asked or kept after it.
    private var stopped = false

    /// How many tracks after the one playing are asked ahead: enough that
    /// the switch to the next track does not wait for its plan.
    nonisolated static let tracksAhead = 2

    /// The tracks to plan while the track at `index` plays: that one and the
    /// next `tracksAhead`, never past the last. A start of a title of many
    /// files asks a few of them, not all; the others are asked as playback
    /// nears them.
    nonisolated static func window(from index: Int, count: Int) -> [Int] {
        guard index >= 0, index < count else { return [] }
        return Array(index...min(count - 1, index + tracksAhead))
    }

    init(limit: Int = 4, ask: @escaping Ask) {
        self.limit = limit
        self.ask = ask
        line = TurnLine(width: limit)
    }

    /// The plan of one address: held, or the ask on its way, or asked now.
    /// A plan wanted now (a start, a jump, a rebuild) never waits behind
    /// the asks ahead: its ask starts at once, also one of this address
    /// that still waits for its turn.
    func plan(_ url: URL) async -> ServerHeaders.Stream {
        if let held = plans[url] { return held }
        return await asked(url, now: true).value
    }

    /// The one ask of an address, started when none is on its way. An ask
    /// ahead waits for its turn (at most `limit` run at once, in the order
    /// they were started); an ask wanted now takes one at once. It keeps
    /// its plan unless the planner stopped meanwhile.
    private func asked(_ url: URL, now: Bool) -> Task<ServerHeaders.Stream, Never> {
        if let running = asking[url] {
            if now { startAtOnce(url) }
            return running
        }
        let ask = self.ask
        let task = Task { [weak self] () -> ServerHeaders.Stream in
            guard let self else { return .plain }
            await self.turn(for: url, now: now)
            defer { self.release() }
            guard !self.stopped else { return .plain }
            let plan = await ask(url)
            if !self.stopped { self.plans[url] = plan }
            self.asking[url] = nil
            return plan
        }
        asking[url] = task
        return task
    }

    private func turn(for url: URL, now: Bool) async {
        if line.take(force: now) { return }
        await withCheckedContinuation { line.wait(url, $0) }
    }

    /// An ask of this address that waits for its turn starts now, beside
    /// the ones running.
    private func startAtOnce(_ url: URL) {
        line.jump(url)?.resume()
    }

    /// Hands the turn to the next ask waiting, or frees it.
    private func release() {
        line.leave()?.resume()
    }

    /// Lets the plan of one address go, so the next `plan` asks it anew: a
    /// stream built from it failed to load, and the end it names may have
    /// lapsed.
    func forget(_ url: URL) { plans[url] = nil }

    /// An ask that brought no plan (nobody answered, or the sign-in could
    /// not be read, or the server sends it where the sign-in may not go)
    /// holds nothing for the next one who needs the address: it is asked
    /// again.
    func askAgainIfUnplanned(_ url: URL) {
        switch plans[url] {
        case .unanswered, .waiting, .refused: plans[url] = nil
        default: break
        }
    }

    /// Asks the plans of these addresses ahead, at most `limit` at a time
    /// and in the order handed in; an address whose plan is held or on its
    /// way is not asked again, so two windows that overlap ask each track
    /// once. `landed` runs after each one is kept.
    func planAhead(_ urls: [URL], landed: @escaping @MainActor () -> Void) {
        guard !stopped else { return }
        let pending = urls.filter { plans[$0] == nil && asking[$0] == nil }
        guard !pending.isEmpty else { return }
        for url in pending {
            let task = asked(url, now: false)
            let id = UUID()
            ahead[id] = Task { [weak self] in
                _ = await task.value
                guard let self else { return }
                self.ahead[id] = nil
                guard !self.stopped, !Task.isCancelled else { return }
                landed()
            }
        }
    }

    #if DEBUG
    /// For witnesses: whether the ask of `url` stands in the line, waiting
    /// for its turn.
    func _testWaitsForTurn(_ url: URL) -> Bool { line.isWaiting(url) }

    /// For witnesses: returns once every plan asked ahead has landed (its
    /// `landed` ran) or ended, and every ask on its way has ended, so a
    /// witness reads the queue after the plans instead of after a time.
    func _testSettled() async {
        while !ahead.isEmpty || !asking.isEmpty {
            for task in Array(ahead.values) { await task.value }
            for task in Array(asking.values) { _ = await task.value }
        }
        // And every task a stop let go: after a stop the lists are empty,
        // but an ask resumed from its turn may still be on its way.
        for task in stoppedTasks { await task.value }
    }
    #endif

    /// Ends the asking ahead: an ask waiting for its turn asks nothing, an
    /// ask on its way keeps nothing, and no plan lands after it. The plans
    /// held stay with this planner, and the next title's planner starts
    /// without them.
    func stop() {
        stopped = true
        #if DEBUG
        stoppedTasks += Array(ahead.values) + asking.values.map { ask in Task { _ = await ask.value } }
        #endif
        for task in ahead.values { task.cancel() }
        ahead = [:]
        for task in asking.values { task.cancel() }
        asking = [:]
        for waiting in line.drain() { waiting.resume() }
    }
}
