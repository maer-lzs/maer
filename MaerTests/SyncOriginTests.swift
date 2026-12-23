// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Every position write of the player names its occasion. Before, only
/// "forced or not" arrived, and no witness could tell a pause from a seek.
struct SyncOriginTests {
    @Test("only the tick is not deliberate, exactly as only the tick used to be not forced")
    func onlyTheTickIsNotDeliberate() {
        #expect(SyncOrigin.allCases.filter { !$0.isDeliberate } == [.tick])
        #expect(SyncOrigin.allCases.count == 14, "fourteen occasions, one per caller")
    }

}
#endif
