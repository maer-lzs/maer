// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The next-steps card's Audiobookshelf row: a signed-in person lands on
/// the source page in BOTH hosts, never on the empty login form. The
/// first-start sheet used to hand out the form unconditionally while the
/// settings host branched right; the rule is one, and both hosts read it.
struct NextStepsRulesTests {
    @Test("a session leads to the source page, none to the form")
    func theRule() {
        #expect(NextStepsRules.absDestination(isLoggedIn: true) == .sourcePage)
        #expect(NextStepsRules.absDestination(isLoggedIn: false) == .loginForm)
    }
}
#endif
