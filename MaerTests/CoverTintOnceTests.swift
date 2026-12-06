// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The thumbnail way and the lock screen way both write the shared cover of
/// a title, and each computed its bottom colour on the main actor: twice
/// per title. The colour of a title the file already holds is not computed
/// again.
struct CoverTintOnceTests {
    @Test("the colour is computed once per title")
    func theTable() {
        #expect(PlayerViewModel.tintNeeded(knownForThisItem: false))
        #expect(!PlayerViewModel.tintNeeded(knownForThisItem: true))
    }
}
#endif
