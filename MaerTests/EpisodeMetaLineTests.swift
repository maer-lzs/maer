// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The line of an episode, one rule for its row and its page.
struct EpisodeMetaLineTests {
    @Test("played, unplayed with the explicit letter, text only")
    func theLine() {
        #expect(EpisodeMetaLine.text(date: "d", state: .played, length: "", marksExplicit: false, isTextOnly: false)
                == "d · " + String(localized: "Played"))
        #expect(EpisodeMetaLine.text(date: "d", state: .unplayed, length: "45 min", marksExplicit: true, isTextOnly: false)
                == PodcastExplicit.letter + " · d · 45 min")
        #expect(EpisodeMetaLine.text(date: "", state: .unplayed, length: "", marksExplicit: false, isTextOnly: true)
                == String(localized: "Text only"))
        #expect(EpisodeMetaLine.text(date: "d", state: .played, length: "", marksExplicit: false, isTextOnly: true)
                == "d · " + String(localized: "Text only"), "a text-only episode says so, not its state")
    }
}
#endif
