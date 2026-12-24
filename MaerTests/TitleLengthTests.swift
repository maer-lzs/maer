// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Which length is one, and which only followed the place.
struct TitleLengthTests {
    @Test("a length that followed the place is shown and not known")
    func theGrownLength() {
        for named in [0.0, 60] {
            let grown = TitleLength(shown: named).heard(to: 600, file: .nan)
            #expect(grown == TitleLength(shown: 600, onlyGrew: true))
            #expect(grown.known(at: 600, isLive: false) == 0)
            #expect(grown.known(at: 30, isLive: false) == 0, "a way back makes no length of it")
        }
    }

    @Test("a named length is known up to its end, and unknown once the place ran past it")
    func theNamedLength() {
        let named = TitleLength(shown: 60)
        #expect(named.heard(to: 30, file: .nan) == named)
        #expect(named.known(at: 30, isLive: false) == 60)
        #expect(named.known(at: 60.5, isLive: false) == 60)
        #expect(named.known(at: 80, isLive: false) == 0)
        #expect(TitleLength(shown: 0).known(at: 0, isLive: false) == 0)
    }

    @Test("the length of the file wins over the feed's and over one that grew, and one the place ran past is none")
    func theLengthOfTheFile() {
        #expect(TitleLength(shown: 60).heard(to: 80, file: 1_200) == TitleLength(shown: 1_200))
        #expect(TitleLength(shown: 600, onlyGrew: true).heard(to: 601, file: 1_200) == TitleLength(shown: 1_200))
        #expect(TitleLength(shown: 60).heard(to: 60.5, file: 60) == TitleLength(shown: 60.5))
        #expect(TitleLength(shown: 60).heard(to: 80, file: 60) == TitleLength(shown: 80, onlyGrew: true))
    }

    @Test("a live stream has no length")
    func theLiveStream() {
        #expect(TitleLength(shown: 600).known(at: 30, isLive: true) == 0)
    }
}
#endif
