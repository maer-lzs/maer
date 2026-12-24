// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Another device's place the player could not reach, and how long this
/// device was heard since.
nonisolated struct MissedPlace: Sendable {
    /// So much heard here makes the place here the later word.
    static let givesUpAfter: Double = 60

    let entry: SyncRules.DeviceStand
    private(set) var heard: Double = 0
    private(set) var isOver = false

    init(_ entry: SyncRules.DeviceStand) { self.entry = entry }

    mutating func clock(at place: Double, now: Double, rate: Double, sounds: Bool) {}

    mutating func moved(to place: Double) {}
}
