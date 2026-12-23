// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A chain from a card outside the loaded lists keeps the card's stand, and
/// the stored entry of a title has one reader.
@MainActor
struct CleanupThreeTests {
    @Test("a chain asked from a card outside the loaded lists starts at the card's stand; the player's position still comes first")
    func theCardsStand() {
        let nothing = BookChapterSource(playing: { nil }, listed: { _ in nil }, listedPosition: { _ in nil },
                                        fetch: { _ in throw URLError(.notConnectedToInternet) }, changed: {})
        #expect(nothing.position(of: "li_book-1", known: 900) == 900, "the card's stand was lost")
        #expect(nothing.position(of: "li_book-1", known: nil) == 0)
        let held = BookChapterSource(playing: { ("li_book-1", [], 1500) }, listed: { _ in nil },
                                     listedPosition: { _ in nil },
                                     fetch: { _ in throw URLError(.notConnectedToInternet) }, changed: {})
        #expect(held.position(of: "li_book-1", known: 900) == 1500)
    }
}
#endif
