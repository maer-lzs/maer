// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The way back took the earlier song off its list before it opened, and
/// put the song it left at the front of the orders whatever the opening
/// did: an opening that failed lost the earlier song and moved the orders.
struct WayBackTests {
    @Test("the way back reached the earlier title only when it is the one opened")
    func theTable() {
        #expect(PlayerCoordinator.wentBack(opened: "a", to: "a"))
        #expect(!PlayerCoordinator.wentBack(opened: "b", to: "a"))
        #expect(!PlayerCoordinator.wentBack(opened: nil, to: "a"))
    }
}
#endif
