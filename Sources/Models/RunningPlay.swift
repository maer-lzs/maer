// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Synchronization

/// The title that plays, as whoever takes another device's stand in asks it.
/// A further place that arrives after the start was written later than the
/// place this play began at, and loses to the stamp of the seconds heard
/// here all the same. So while the title plays on, that place is held: it
/// goes into the stock and the pot, and no write of the player goes over it,
/// until the title passes it, the person chooses a place, or ten minutes
/// were heard here. A pause and a further play begin nothing anew, and a
/// title that was left keeps its play while the app runs: what arrives only
/// then was written no later for it. Only for a title whose stand lives in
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
    }

    /// The player's clock names `place` at `now`.
    func goes(to place: Double, now: Double, rate: Double, sounds: Bool) {
        state.withLock {
            $0.clock.tick(at: place, now: now, rate: rate, sounds: sounds)
            guard place.isFinite else { return }
            $0.place = place
            if sounds { $0.sounded.insert(place.rounded(.down)) }
        }
    }

    /// A move that chooses no place, a key for a few seconds.
    func moves(to place: Double) {
        state.withLock {
            $0.clock.moved(to: place)
            $0.place = place
        }
    }

    /// The person chose `place` now: it counts at once.
    func chooses(_ place: Double, atMs: Double) {
        state.withLock {
            $0.held = nil
            $0.place = place
            $0.beganMs = atMs
            $0.clock.restarts(at: place)
        }
    }

    /// The person marked `itemId` in a list, heard or not: the mark is their
    /// word at `atMs`, and no place held or written before it goes over it.
    static func marked(_ itemId: String, atMs: Double, epoch: Int) {
        guard let play = plays.withLock({ $0.of(itemId) }), play.itemId == itemId else { return }
        play.state.withLock {
            guard $0.epoch == epoch else { return }
            $0.held = nil
            $0.beganMs = max($0.beganMs ?? 0, atMs)
            $0.clock.restarts(at: $0.place)
        }
    }

    func rests() { state.withLock { $0.plays = false } }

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
        state.withLock {
            guard $0.epoch == epoch, let beganMs = $0.beganMs, stand.atMs > beganMs,
                  $0.clock.heard < Self.ownPlaceAfter else { return .usual }
            // The own echo, which gpodder dates by the moment of the push.
            let second = stand.position.rounded(.down)
            let around = stride(from: second - Self.tolerance, through: second + Self.tolerance, by: 1)
            guard !around.contains(where: $0.sounded.contains) else { return $0.holds ? .leaves : .usual }
            $0.seenMs = max($0.seenMs, stand.atMs)
            let held = $0.holds ? $0.held : nil
            if let held, stand.atMs <= held.atMs { return stand == held ? .takes : .leaves }
            // A silent player follows what was written after its pause, and
            // its next play begins there.
            if !$0.plays, stand.atMs > (held?.atMs ?? $0.ownMs) {
                $0.held = nil
                $0.beganMs = stand.atMs
                $0.clock.restarts(at: stand.position)
                return .usual
            }
            guard stand.position > $0.place + Self.tolerance else {
                $0.held = nil
                return .usual
            }
            $0.held = stand
            return .takes
        }
    }
}
