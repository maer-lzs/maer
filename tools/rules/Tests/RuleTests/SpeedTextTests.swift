// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import Testing
@testable import Maer

/// How a speed is written: with the decimal mark of the language, never with
/// more digits than it has.
@Suite struct SpeedTextTests {
    @Test("a speed stands with the decimal mark of the language and without empty digits", arguments: [
        ("de_DE", 1.25, "1,25×"), ("de_DE", 1.5, "1,5×"), ("de_DE", 1, "1×"), ("de_DE", 0.8, "0,8×"),
        ("fr_FR", 1.75, "1,75×"), ("es_ES", 1.1, "1,1×"), ("it_IT", 2, "2×"),
        ("en_US", 1.25, "1.25×"), ("en_GB", 1.1, "1.1×"), ("en_US", 1, "1×"),
        // The device's language with another region: the mark is the one of its numbers.
        ("en_DE", 1.25, "1,25×"),
    ])
    func theMarkOfTheLanguage(locale: String, rate: Double, text: String) {
        #expect(SpeedText.text(rate, locale: Locale(identifier: locale)) == text)
    }

    @Test("a speed kept as a Float stands as it was set", arguments: [Float(0.8), 1.1, 1.2, 1.25, 1.75])
    func aFloatIsNoLonger(rate: Float) {
        #expect(SpeedText.text(Double(rate), locale: Locale(identifier: "en_US")) == "\(rate)×")
    }
}
