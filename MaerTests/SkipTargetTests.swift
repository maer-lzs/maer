// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Two fast skips: the second counts from where the first lands, inside
/// the title, not from a place before its start or after its end.
struct SkipTargetTests {
    @Test("at 5 s, -15 and at once +30 lands at 30, not 20; past the end lands at the end")
    func aSkipLandsWithinTheTitle() {
        let back = SkipTarget.next(from: 5, by: -15, duration: 600)
        #expect(back == 0, "a skip back landed before the start: \(back)")
        #expect(SkipTarget.next(from: back, by: 30, duration: 600) == 30)
        #expect(SkipTarget.next(from: 590, by: 30, duration: 600) == 600)
        #expect(SkipTarget.next(from: 100, by: 30, duration: 600) == 130)
        #expect(SkipTarget.next(from: 10, by: 30, duration: 0) == 40, "a length not yet known holds no end")
    }

    @Test("the skip keeps the target through the rule", .needsTheSources)
    func theSkipAsksTheRule() throws {
        let text = try FetchAnswerTests.squeezedSource("Sources/ViewModels/PlayerViewModel.swift")
        #expect(text.contains("let target = SkipTarget.next(from: pendingSkipTarget ?? currentTime, by: seconds, duration: duration)"),
                "the skip keeps a target outside the title")
    }
}
#endif
