// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A notice that is an error, or one the person need not answer, leaves by
/// itself after the channel's time.
@MainActor
struct NoticeExpiryOwnTests {
    @Test("shown once, a notice ends with its timer, and not before", arguments: [2.0, 4.0])
    func aSingleShowingEnds(expiry: Double) async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let timer = NumberedTimer()
        let notices = PlaybackNotices(expirySeconds: expiry, ablage: Ablage(directory: folder.url), pause: { await timer.pause($0) })
        notices.show(.serverAdopted, title: nil)
        await timer.untilWaiting(1)
        #expect(timer.asked == [expiry], "the timer runs another time than the channel's")
        #expect(notices.shown == .serverAdopted, "the notice went before its time")
        try await timer.runOut(0)
        #expect(notices.shown == nil, "the notice stands past its time")
    }
}
#endif
