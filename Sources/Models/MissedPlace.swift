// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// How long this device was heard: what sounded, in seconds of listening at
/// any speed, no jump, no wait for the network and no pause.
nonisolated struct HeardClock: Sendable {
    private(set) var heard: Double = 0
    /// Where the clock stood last, and when.
    private var last: (place: Double, now: Double)?

    /// Goes on from what was heard before the app ended.
    init(heard: Double = 0) { self.heard = heard }

    /// The player's clock names `place` at `now`. A step counts for no more
    /// than the time that went by, so a place that leaps counts no more than
    /// the moment it took.
    mutating func tick(at place: Double, now: Double, rate: Double, sounds: Bool) {
        guard place.isFinite, now.isFinite else { return }
        defer { last = (place, now) }
        guard sounds, let last, place > last.place, now > last.now else { return }
        heard += min((place - last.place) / (rate > 0 ? rate : 1), now - last.now)
    }

    /// Counts from nothing again, on from `place`.
    mutating func restarts(at place: Double) {
        heard = 0
        moved(to: place)
    }

    /// A jump to `place` is not heard.
    mutating func moved(to place: Double) {
        guard let last else { return }
        self.last = (place, last.now)
    }
}

/// Another device's place the player could not reach, and how long this
/// device was heard since. After a heard minute the place here is the later
/// word: nothing goes to the other one any more, and nobody is asked.
nonisolated struct MissedPlace: Sendable {
    /// So much heard here makes the place here the later word.
    static let givesUpAfter: Double = 60

    /// The server's entry that names the place; its moment is 0 without one.
    let entry: SyncRules.DeviceStand
    private var clock = HeardClock()
    /// The place here is the later word since.
    private(set) var isOver = false

    var heard: Double { clock.heard }
    var isHeardOut: Bool { heard >= Self.givesUpAfter }

    /// The entry a stand of this device goes over since; nil before.
    var goesOver: SyncRules.DeviceStand? { isOver ? entry : nil }

    init(_ entry: SyncRules.DeviceStand) { self.entry = entry }

    /// The player's clock names `place` at `now` (`HeardClock`).
    mutating func clock(at place: Double, now: Double, rate: Double, sounds: Bool) {
        clock.tick(at: place, now: now, rate: rate, sounds: sounds)
    }

    mutating func moved(to place: Double) { clock.moved(to: place) }

    mutating func giveUp() { isOver = true }

    /// Whether an answer names an entry the place here is the later word to.
    func settles(position: Double, updatedAtMs: Double) -> Bool {
        isOver && entry.isNotOlder(thanEntryAt: position, updatedAtMs: updatedAtMs)
    }

    /// Whether the title at `place` still gives way to the missed one: it
    /// lies further ahead, and the minute is not full.
    func holdsBack(_ place: Double) -> Bool { !isOver && place < entry.position }
}
