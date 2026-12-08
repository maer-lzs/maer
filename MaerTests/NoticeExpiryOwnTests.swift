// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Only the timer of the latest showing ends an expiring notice: shown
/// again before its time, it stands its full time from the second showing.
@MainActor
struct NoticeExpiryOwnTests {
    private func channel(expiry: Double) -> PlaybackNotices {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("expiry-\(UUID().uuidString)")
        return PlaybackNotices(expirySeconds: expiry, ablage: Ablage(directory: folder))
    }

    private func wait(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    @Test("shown again after half its time, a notice stands past the first timer and goes with the second")
    func theLatestTimerEndsIt() async {
        let notices = channel(expiry: 2)
        notices.show(.serverAdopted, title: nil)
        await wait(1)
        notices.show(.serverAdopted, title: nil)
        await wait(1.5)
        #expect(notices.shown == .serverAdopted, "the first timer ended the notice shown again")
        await wait(1.2)
        #expect(notices.shown == nil, "the second timer did not end it")
    }

    @Test("shown once, a notice ends with its timer")
    func aSingleShowingEnds() async {
        let notices = channel(expiry: 0.5)
        notices.show(.serverAdopted, title: nil)
        #expect(notices.shown == .serverAdopted)
        await wait(1)
        #expect(notices.shown == nil)
    }
}
#endif
