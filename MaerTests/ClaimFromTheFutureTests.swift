// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A claim is fresh while it is younger than the freshness. A device whose
/// clock runs an hour ahead wrote claims that were younger than that for an
/// hour and more, and with its play in the future every later own start
/// lay before it: it paused every other device. A claim further ahead of
/// this clock than the freshness itself comes from a wrong clock and does
/// not count; a few seconds ahead is the usual drift of two clocks.
struct ClaimFromTheFutureTests {
    private let now: Double = 1_000_000_000
    private let hour: Double = 3_600_000

    private func claim(at t: Double, playAt: Double? = nil, device: String = "pad") -> PlaybackClaim {
        PlaybackClaim(deviceId: device, itemId: "book", t: t, playAt: playAt)
    }

    @Test("a claim stamped an hour ahead is not fresh, one five seconds ahead is")
    func anHourAheadIsNotFresh() {
        #expect(!PlaybackClaimRules.isFresh(claim(at: now + hour), nowMs: now))
        #expect(PlaybackClaimRules.isFresh(claim(at: now + 5_000), nowMs: now))
    }

    @Test("a play an hour ahead pauses no later own start")
    func aPlayAnHourAheadPausesNothing() {
        let ahead = claim(at: now, playAt: now + hour)
        #expect(!PlaybackClaimRules.shouldPause(claim: ahead, ownDeviceId: "phone", playingItemId: "book",
                                                nowMs: now, ownStartedAtMs: now - 1_000))
    }

    @Test("a play five seconds ahead still pauses a start of a minute ago")
    func aFewSecondsAheadPausesAsBefore() {
        let ahead = claim(at: now + 5_000, playAt: now + 5_000)
        #expect(PlaybackClaimRules.shouldPause(claim: ahead, ownDeviceId: "phone", playingItemId: "book",
                                               nowMs: now, ownStartedAtMs: now - 60_000))
    }

    /// Without a live claim the newest one still leads, as a release that
    /// carries a final stand; beside a live claim one from the future
    /// must not win.
    @Test("a claim an hour ahead does not win over a live one and shows no hint")
    func anHourAheadLeadsNothing() {
        let ahead = claim(at: now + hour, playAt: now + hour)
        let live = claim(at: now - 10_000, playAt: now - 10_000, device: "mac")
        #expect(PlaybackClaimRules.dominantForeign(claims: [ahead, live], ownDeviceId: "phone", nowMs: now)?.deviceId == "mac")
        #expect(PlaybackClaimRules.hintClaim(claim: ahead, ownDeviceId: "phone", nowMs: now) == nil)
    }
}
#endif
