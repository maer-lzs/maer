// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The quiet refresh of the library waits for the progress and the items.
/// When the library changed or a full load began during that wait, it still
/// built and saved the answer of the library before, over the new one.
struct RefreshDuringSwitchTests {
    @Test("a refresh builds only for the library it began with and while no load runs")
    func theTable() {
        #expect(LibraryViewModel.refreshStillHolds(startLibrary: "a", nowLibrary: "a", loadInFlight: false))
        #expect(!LibraryViewModel.refreshStillHolds(startLibrary: "a", nowLibrary: "b", loadInFlight: false))
        #expect(!LibraryViewModel.refreshStillHolds(startLibrary: "a", nowLibrary: "a", loadInFlight: true))
        #expect(!LibraryViewModel.refreshStillHolds(startLibrary: "a", nowLibrary: nil, loadInFlight: false))
    }
}
#endif
