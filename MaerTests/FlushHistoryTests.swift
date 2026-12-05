// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The history of the sync names a pass of the progress queue only when it
/// reached a server: a pass whose every fetch failed stood in the history
/// as a clean pass, and the diagnostics said the progress sync ran.
struct FlushHistoryTests {
    @Test("the rule: a pass reached a server when at least one server answered its fetch")
    func theRule() {
        #expect(!SyncQueue.reachedServer(answered: 0))
        #expect(SyncQueue.reachedServer(answered: 1))
        #expect(SyncQueue.reachedServer(answered: 3))
    }

    @Test("the pass asks the rule before it records itself in the history", .needsTheSources)
    func thePassAsksTheRule() throws {
        let queue = try FetchAnswerTests.squeezedSource("Sources/Networking/SyncQueue.swift")
        let wiring = "guard Self.reachedServer(answered: serverProgressPerTarget.count) else {"
        let record = "SyncHistoryStore.shared.record(SyncHistory.entry( service: .absProgress"
        let guardAt = try #require(queue.range(of: wiring))
        let recordAt = try #require(queue.range(of: record))
        #expect(guardAt.upperBound <= recordAt.lowerBound)
    }
}
#endif
