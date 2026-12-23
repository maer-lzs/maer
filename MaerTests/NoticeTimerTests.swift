// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The time of the notice channel, ended by hand: every timer the channel
/// starts waits here until the case lets it run out.
@MainActor
final class NumberedTimer {
    /// The lengths asked for, in the order the timers began to wait.
    private(set) var asked: [Double] = []
    private var waiting: [Int: CheckedContinuation<Void, Never>] = [:]

    func pause(_ seconds: Double) async {
        asked.append(seconds)
        let number = asked.count - 1
        await withCheckedContinuation { waiting[number] = $0 }
    }

    /// Lets a timer run out and everything it does happen.
    func runOut(_ number: Int) async throws {
        let held = waiting.removeValue(forKey: number)
        let timer = try #require(held, "timer \(number) does not wait")
        timer.resume()
        for _ in 0..<10 { await Task.yield() }
    }

    func untilWaiting(_ count: Int) async {
        await eventually("\(count) timers wait") { self.asked.count >= count }
    }
}

/// A short notice ends after its time. The timers are never cancelled and
/// the notice is a value without an identity: only the timer of the latest
/// showing may end it.
@MainActor
struct NoticeTimerTests {
    @Test("a notice shown again keeps its own time: the earlier showing's timer ends nothing, its own does")
    func theLatestShowingKeepsItsTime() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let timer = NumberedTimer()
        let notices = PlaybackNotices(ablage: Ablage(directory: folder.url), pause: { await timer.pause($0) })
        notices.show(.serverAdopted, title: nil)
        await timer.untilWaiting(1)
        notices.show(.serverAdopted, title: nil)
        await timer.untilWaiting(2)
        try await timer.runOut(0)
        #expect(notices.shown == .serverAdopted, "the earlier showing's timer ended the notice shown again")
        try await timer.runOut(1)
        #expect(notices.shown == nil, "the notice shown again never ended")
    }
}
#endif
