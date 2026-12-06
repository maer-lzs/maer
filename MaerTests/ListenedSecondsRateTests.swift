// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The time observer fires once per second of the title, which at twice
/// the speed is twice per second of the clock. Each tick counted one second
/// of listening, so the statistics counted double at 2×.
struct ListenedSecondsRateTests {
    @Test("a tick counts the clock's share of it: one second at 1×, half at 2×")
    func theTable() {
        #expect(PlayerViewModel.listenedSecondsPerTick(rate: 1) == 1)
        #expect(PlayerViewModel.listenedSecondsPerTick(rate: 2) == 0.5)
        #expect(PlayerViewModel.listenedSecondsPerTick(rate: 0.5) == 2)
        #expect(PlayerViewModel.listenedSecondsPerTick(rate: 0) == 1, "no rate counts as normal speed")
    }
}
#endif
