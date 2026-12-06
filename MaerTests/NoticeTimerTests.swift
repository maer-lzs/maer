// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A short notice ends after its time. The timers were never cancelled and
/// the notice is a value without an identity: the timer of an earlier
/// showing ended the same notice shown again, before its own time.
@MainActor
@Suite(.serialized)
struct NoticeTimerTests {
    private func wait(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    @Test("a notice shown again keeps its own time; the timer of the earlier showing ends nothing")
    func theLatestShowingKeepsItsTime() async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("notice-timer-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let notices = PlaybackNotices(expirySeconds: 0.6, ablage: Ablage(directory: folder))
        notices.show(.serverAdopted, title: nil)
        await wait(0.35)
        notices.show(.serverAdopted, title: nil)
        await wait(0.4)
        #expect(notices.shown == .serverAdopted, "the earlier showing's timer ended the notice shown again")
        await wait(0.5)
        #expect(notices.shown != .serverAdopted, "the notice shown again never ended")
    }
}
#endif
