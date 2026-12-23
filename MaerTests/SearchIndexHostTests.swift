// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
@testable import Maer

/// The host of the unit tests starts passes of the search by itself, at its
/// launch and from every case that loads a library or changes a show. None
/// of them may reach the system's index: its service can leave a call
/// unanswered for minutes, and every later pass waits behind it.
struct SearchIndexHostTests {
    @Test("in the host of the tests neither the books nor the shows go to the system's index")
    @available(iOS 27, *)
    @MainActor
    func theHostNeverAsksTheSystem() {
        #expect(!SpotlightIndex.index.asksTheSystem, "a pass of the books asks the system's service")
        #expect(!SpotlightIndex.showIndex.asksTheSystem, "a pass of the shows asks the system's service")
    }
}
#endif
