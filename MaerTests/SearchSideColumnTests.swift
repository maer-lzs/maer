// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// With the tabs at the side the search keeps the side column: its scopes
/// stand there as the tabs do, the close button at the search's place, and
/// the X stands once.
struct SearchSideColumnTests {
    @Test("every scope of the search carries the symbol of its tab, the library the house")
    func everyScopeWearsItsTabsGlyph() {
        #expect(SearchScope.library.tab == .home)
        for scope in SearchScope.allCases where scope != .library {
            #expect(SearchScope.initial(for: scope.tab) == scope, "\(scope) wears another tab's glyph")
        }
    }

    @Test("the X stands once: in the column while the tabs stand at the side, beside the field with the bars below or the keyboard up")
    func theColumnStaysInTheSearch() {
        #expect(SearchClosePlace.of(barsBelow: false, fieldFocused: false) == .column)
        #expect(SearchClosePlace.of(barsBelow: false, fieldFocused: true) == .besideField)
        #expect(SearchClosePlace.of(barsBelow: true, fieldFocused: false) == .besideField)
        #expect(SearchClosePlace.of(barsBelow: true, fieldFocused: true) == .besideField)
    }
}
#endif
