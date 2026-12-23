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

    @Test("two fast skips at the player: from 5 s, 15 back and at once 30 on lands at 30", .ownStores)
    @MainActor
    func theSkipAsksTheRule() async throws {
        let host = try TitleHost()
        defer { host.remove() }
        let model = try await host.player("skip-\(UUID().uuidString)")
        defer { model.stop() }
        await model.seek(to: 5, userInitiated: false)
        model.skip(by: -15)
        model.skip(by: 30)
        await eventually("both skips have landed") { model.currentTime > 19 }
        #expect(abs(model.currentTime - 30) < 1, "the second skip counted from \(model.currentTime - 30)")
    }
}
#endif
