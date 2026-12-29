// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Synchronization

/// The title that plays, as whoever takes another device's stand in asks it.
/// A further place that arrives after the start was written later than the
/// place this play began at, and loses to the stamp of the seconds heard
/// here all the same. So while the title plays on, that place is held: it
/// goes into the stock and the pot, and no write of the player goes over it,
/// until the title passes it, the person chooses a place, or ten minutes
/// were heard here. A pause and a further play begin nothing anew, and a
/// title that was left keeps its play while the app runs: what arrives only
/// then was written no later for it. What it needs for that outlives the app
/// on this device (`RunningPlayRow`). Only for a title whose stand lives in
/// the pot; a server that keeps places has `MissedPlace`.
///
/// Read and written under one lock, because the merge of gpodder runs off
/// the main actor.
nonisolated final class RunningPlay: Sendable {
    /// So much heard here makes the place here count.
    static let ownPlaceAfter: Double = 600
    /// Closer than this two places are the same.
    static let tolerance: Double = 2

    /// So many titles that were left keep their play.
    static let leftKept = 20

    private struct Plays {
        /// The play of this device; nil while no title of the pot was started.
        var now: RunningPlay?
        /// The titles left before, the latest last, one play each.
        var left: [RunningPlay] = []

        /// Another device can name the episode outward (`OutwardEpisodeName`);
        /// it is the same title.
        func of(_ itemId: String) -> RunningPlay? {
            ((now.map { [$0] } ?? []) + left.reversed()).first {
                $0.itemId == itemId || OutwardEpisodeName.isName(itemId) && OutwardEpisodeName.of($0.itemId) == itemId
            }
        }
    }
    private static let plays = Mutex(Plays())
    /// The titles that have a word of their own.
    static var titles: Set<String> { plays.withLock { Set($0.left.map(\.itemId) + [$0.now?.itemId].compactMap { $0 }) } }

    /// The play `itemId` was left with, for a start at the place where it
    /// was left; nil when the title moved since.
    static func left(_ itemId: String, at place: Double, epoch: Int) -> RunningPlay? {
        plays.withLock { $0.left.last { $0.itemId == itemId } }.flatMap { play in
            play.state.withLock { $0.epoch == epoch && !$0.holds && abs($0.place - place) <= tolerance } ? play : nil
        }
    }

    /// What was heard between two writes of the row while the title plays.
    static let rowEvery: Double = 60

    /// The plays of an earlier run of the app come back as titles that were
    /// left, each at the place of its stand in the stock, or holding that
    /// stand, under the account that owns the stock now. A title this run
    /// plays already keeps its play. A row whose stand is gone, or that waits
    /// for nothing beside it (`RunningPlayRow.goesOn`), goes.
    /// Never called under the lock of the stock, which it asks.
    static func comesBack(in defaults: UserDefaults) {
        let epoch = ListeningStore.ownerEpoch(in: defaults)
        let known = plays.withLock { plays in
            (plays.left + [plays.now].compactMap { $0 }).filter { $0.state.withLock { $0.epoch == epoch } }.map(\.itemId)
        }
        let rows = RunningPlayRow.all(in: defaults).filter { !known.contains($0.key) }
        guard !rows.isEmpty else { return }
        // A stock that did not read holds no word about any of them.
        guard !ListeningStore.readFailed(in: defaults) else {
            ListeningStore.onceRead(in: defaults) { comesBack(in: $0) }
            return
        }
        var back: [RunningPlay] = []
        for (itemId, row) in rows.sorted(by: { $0.value.writtenMs < $1.value.writtenMs }) {
            guard let stand = SyncRules.DeviceStand(ListeningStore.backup(itemId, in: defaults)),
                  let play = row.goesOn(beside: stand, nowMs: Date().timeIntervalSince1970 * 1000) else {
                RunningPlayRow.keep(of: itemId, epoch: epoch, in: defaults) { nil }
                continue
            }
            back.append(RunningPlay(itemId: itemId, row: play, stand: stand, epoch: epoch))
        }
        let ids = Set(back.map(\.itemId))
        plays.withLock { plays in
            if let now = plays.now, ids.contains(now.itemId) { plays.now = nil }
            // Beside the titles left since, which are later: the rows are few
            // themselves (`RunningPlayRow.limit`).
            plays.left = back + plays.left.filter { !ids.contains($0.itemId) }
        }
    }

    enum Word: Equatable, Sendable {
        /// The arriving stand goes into the stock, over a newer one.
        case takes
        /// This device wrote it or was there: it is not taken.
        case leaves
        /// The later stamp decides, as for a title that does not play.
        case usual
    }

    private struct State {
        /// The account of the stock the play began under.
        var epoch = 0
        /// The moment of the stand this play began at; nil before the first.
        var beganMs: Double?
        var place: Double
        var plays = false
        /// The moment of the player's own stand.
        var ownMs: Double = 0
        var clock = HeardClock()
        /// The seconds that sounded since the load, one entry each.
        var sounded: Set<Double> = []
        var held: SyncRules.DeviceStand?
        var seenMs: Double = 0
        /// What sounded before the app ended.
        var soundedBefore: [ClosedRange<Double>] = []
        /// The seconds heard and the held place as the row names them; no
        /// seconds while there is no row.
        var rowHeard: Double?
        var rowHeld: SyncRules.DeviceStand?

        /// Whether a further place is held or could still be: only then the
        /// play outlives the app.
        var waits: Bool { beganMs != nil && clock.heard < RunningPlay.ownPlaceAfter }
        var heldNow: SyncRules.DeviceStand? { holds ? held : nil }
        func row(nowMs: Double) -> RunningPlayRow? {
            guard waits, let beganMs else { return nil }
            let heard = RunningPlayRow.stretches(of: sounded.union([place.rounded(.down)]), and: soundedBefore, near: place)
            return RunningPlayRow(beganMs: beganMs, heard: clock.heard, place: place, writtenMs: nowMs, sounded: heard, held: heldNow)
        }
        /// Whether the row says too little by now, or a hold that ended.
        var owesRow: Bool {
            guard waits, let rowHeard else { return waits || rowHeard != nil }
            return abs(clock.heard - rowHeard) >= RunningPlay.rowEvery || heldNow != rowHeld
        }

        /// Whether this device played what lies at `position`.
        func sounds(at position: Double) -> Bool {
            let second = position.rounded(.down)
            return stride(from: second - RunningPlay.tolerance, through: second + RunningPlay.tolerance, by: 1).contains(where: sounded.contains)
                || soundedBefore.contains { $0.lowerBound - RunningPlay.tolerance <= second && second <= $0.upperBound + RunningPlay.tolerance }
        }

        var holds: Bool { holds(at: place) }
        func holds(at place: Double) -> Bool {
            guard let held else { return false }
            return clock.heard < RunningPlay.ownPlaceAfter && place < held.position
        }
    }

    let itemId: String
    private let state: Mutex<State>

    init(itemId: String, place: Double) {
        self.itemId = itemId
        state = Mutex(State(place: place))
    }

    /// A play of an earlier run of the app, left at `stand`, or behind it
    /// where that is the held one.
    private init(itemId: String, row: RunningPlayRow, stand: SyncRules.DeviceStand, epoch: Int) {
        self.itemId = itemId
        state = Mutex(State(epoch: epoch, beganMs: row.beganMs, place: row.place, ownMs: stand.atMs, clock: HeardClock(heard: row.heard),
                            held: row.held, soundedBefore: row.sounded, rowHeard: row.heard, rowHeld: row.held))
    }

    /// Writes what the next start of the app needs of this play, or takes it
    /// away once nothing is waited for. Under another account nothing: its
    /// rows are not this play's. Nor once a later play has the title.
    private func keepsRow() {
        guard Self.plays.withLock({ $0.of(itemId) ?? self }) === self else { return }
        RunningPlayRow.keep(of: itemId, epoch: state.withLock { $0.epoch }) {
            state.withLock { state in
                let row = state.row(nowMs: Date().timeIntervalSince1970 * 1000)
                (state.rowHeard, state.rowHeld) = (row?.heard, row?.held)
                return row
            }
        }
    }

    // MARK: The player says

    /// Play was pressed at `place`, whose stand is of `beganMs`. Until ten
    /// minutes were heard this begins nothing anew: what was heard counts on,
    /// and a further place written since the first play is held as before.
    func plays(at place: Double, beganMs: Double, epoch: Int, now: Double) {
        state.withLock {
            if $0.epoch != epoch { ($0.held, $0.beganMs) = (nil, nil) }
            $0.epoch = epoch
            $0.place = place
            if !$0.holds {
                $0.held = nil
                if $0.beganMs == nil || $0.clock.heard >= Self.ownPlaceAfter {
                    $0.beganMs = beganMs
                    $0.clock.restarts(at: place)
                } else {
                    $0.clock.moved(to: place)
                }
            }
            $0.clock.tick(at: place, now: now, rate: 1, sounds: false)
            $0.plays = true
        }
        Self.plays.withLock { plays in
            plays.left.removeAll { $0.itemId == itemId }
            plays.now = self
        }
        keepsRow()
    }

    /// The player's clock names `place` at `now`. The row follows once a
    /// minute heard; what was heard after it the next start reads off the
    /// stand in the stock (`RunningPlayRow.goesOn`).
    func goes(to place: Double, now: Double, rate: Double, sounds: Bool) {
        let owes = state.withLock {
            $0.clock.tick(at: place, now: now, rate: rate, sounds: sounds)
            if place.isFinite {
                $0.place = place
                if sounds { $0.sounded.insert(place.rounded(.down)) }
            }
            return $0.owesRow
        }
        if owes { keepsRow() }
    }

    /// A move that chooses no place, a key for a few seconds.
    func moves(to place: Double) {
        state.withLock {
            $0.clock.moved(to: place)
            $0.place = place
        }
        keepsRow()
    }

    /// The person chose `place` now: it counts at once.
    func chooses(_ place: Double, atMs: Double) {
        state.withLock {
            $0.held = nil
            $0.place = place
            $0.beganMs = atMs
            $0.clock.restarts(at: place)
        }
        keepsRow()
    }

    /// The person marked `itemId` in a list, heard or not: the mark is their
    /// word at `atMs`, and no place held or written before it goes over it.
    /// So is `place`, chosen in a title that was opened and not played yet:
    /// no player tells its play.
    static func marked(_ itemId: String, at place: Double? = nil, atMs: Double, epoch: Int) {
        guard let play = plays.withLock({ $0.of(itemId) }), play.itemId == itemId else { return }
        play.state.withLock {
            guard $0.epoch == epoch else { return }
            $0.held = nil
            if let place { $0.place = place }
            $0.beganMs = max($0.beganMs ?? 0, atMs)
            $0.clock.restarts(at: $0.place)
        }
        play.keepsRow()
    }

    /// A key moved `itemId` some seconds in a title that was opened and not
    /// played yet. No place is chosen by it: a further one that arrives
    /// after it is still held. Where one is held already the title was opened
    /// at it, so the person moves from there and their place counts.
    static func skipped(_ itemId: String, to place: Double, atMs: Double, epoch: Int) {
        guard let play = plays.withLock({ $0.of(itemId) }), play.itemId == itemId else { return }
        guard !play.state.withLock({ $0.holds }) else { return marked(itemId, at: place, atMs: atMs, epoch: epoch) }
        guard play.state.withLock({ $0.epoch == epoch }) else { return }
        play.moves(to: place)
    }

    func rests() {
        let played = state.withLock { state in
            defer { state.plays = false }
            return state.plays
        }
        if played { keepsRow() }
    }

    /// The player's own stand is of this moment now.
    func stands(sinceMs: Double) { state.withLock { $0.ownMs = sinceMs } }

    /// The title was left: what arrives from here on still meets its play.
    func ends() {
        rests()
        Self.plays.withLock { plays in
            guard plays.now === self else { return }
            plays.now = nil
            plays.left = Array((plays.left + [self]).suffix(Self.leftKept))
        }
    }

    // MARK: The player asks

    /// Whether `place` gives way to the held one.
    func holdsBack(at place: Double) -> Bool { state.withLock { $0.holds(at: place) } }
    /// The held stand; nil while none is held.
    var heldStand: SyncRules.DeviceStand? { state.withLock { $0.holds ? $0.held : nil } }
    /// Whether `held` is the place `position` names, some seconds aside.
    static func isSamePlace(_ held: SyncRules.DeviceStand?, _ position: Double) -> Bool {
        held.map { abs($0.position - position) <= tolerance } ?? false
    }
    /// The moment of the held stand.
    var heldMs: Double? { heldStand?.atMs }
    /// The latest moment of another device's stand seen since the load.
    var seenMs: Double { state.withLock { $0.seenMs } }

    // MARK: Whoever takes stands in asks

    /// What the play says to a stand of `itemId` that arrives for the
    /// account of `epoch`.
    static func word(on entry: [Double], of itemId: String, epoch: Int) -> Word {
        guard entry.count >= 2, let play = plays.withLock({ $0.of(itemId) }) else { return .usual }
        return play.word(on: SyncRules.DeviceStand(position: entry[0], atMs: entry[1]), epoch: epoch)
    }

    private func word(on stand: SyncRules.DeviceStand, epoch: Int) -> Word {
        let (word, owes) = state.withLock { state in
            let began = state.beganMs
            let word = Self.word(on: stand, epoch: epoch, to: &state)
            return (word, state.epoch == epoch && (state.beganMs != began || state.owesRow))
        }
        // Behind the caller, which can hold the lock of the stock.
        if owes { Task { self.keepsRow() } }
        return word
    }

    private static func word(on stand: SyncRules.DeviceStand, epoch: Int, to state: inout State) -> Word {
        guard state.epoch == epoch, let beganMs = state.beganMs, stand.atMs > beganMs,
              state.clock.heard < ownPlaceAfter else { return .usual }
        // The own echo, which gpodder dates by the moment of the push.
        guard !state.sounds(at: stand.position) else { return state.holds ? .leaves : .usual }
        state.seenMs = max(state.seenMs, stand.atMs)
        let held = state.holds ? state.held : nil
        if let held, stand.atMs <= held.atMs { return stand == held ? .takes : .leaves }
        // A silent player follows what was written after its pause, and
        // its next play begins there.
        if !state.plays, stand.atMs > (held?.atMs ?? state.ownMs) {
            state.held = nil
            state.beganMs = stand.atMs
            state.clock.restarts(at: stand.position)
            return .usual
        }
        guard stand.position > state.place + tolerance else {
            state.held = nil
            return .usual
        }
        state.held = stand
        return .takes
    }
}
