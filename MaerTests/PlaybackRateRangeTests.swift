// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A speed out of the sync or a store reaches the player only inside the
/// range the app offers. The player takes any number (measured: 0 and -2
/// stop it while the app counts it as playing, 50 runs at 50), so the rule
/// keeps it: a number above 0 goes to the nearest bound, 0, a negative,
/// NaN and infinity are broken data and become 1.0.
struct PlaybackRateRangeTests {
    @Test("the rule as a table")
    func theTable() {
        let cases: [(Float, Float)] = [(0.5, 0.8), (2.5, 2.0), (50, 2.0), (1.25, 1.25), (0.8, 0.8), (2.0, 2.0),
                                       (0, 1.0), (-1, 1.0), (-2, 1.0), (.nan, 1.0), (.infinity, 1.0), (-.infinity, 1.0)]
        for (asked, kept) in cases {
            #expect(PlaybackRateRule.kept(asked) == kept, "\(asked) → \(PlaybackRateRule.kept(asked))")
        }
    }

    @Test("a broken speed at load becomes a speed the player may take; music stays 1.0")
    func atLoadKeeps() {
        #expect(PlaybackRateRule.atLoad(isMusic: false, remembered: 0, showRate: nil, fallback: 1.5) == 1.0)
        #expect(PlaybackRateRule.atLoad(isMusic: false, remembered: nil, showRate: 50, fallback: 1.5) == 2.0)
        #expect(PlaybackRateRule.atLoad(isMusic: false, remembered: nil, showRate: nil, fallback: -1) == 1.0)
        #expect(PlaybackRateRule.atLoad(isMusic: true, remembered: 0, showRate: 50, fallback: -1) == 1.0)
    }

    @Test("every speed the app offers stays as it is, also the show's 1.2")
    func theOfferedSpeedsStay() {
        for rate in SpeedMenu.rates.map(Float.init) + [1.2] {
            #expect(PlaybackRateRule.kept(rate) == rate, "\(rate)")
        }
    }

    @Test("whatever speed is set, the player takes one from the range", arguments: [(Float(50), Float(2.0)), (0.5, 0.8), (0, 1.0), (-2, 1.0), (1.25, 1.25)])
    @MainActor
    func theSetterKeepsTheRange(asked: Float, kept: Float) {
        // No title is loaded, so the speed is stored for none.
        let model = PlayerViewModel(provider: MockProvider(), localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        model.setPlaybackRate(asked)
        #expect(model.playbackRate == kept, "\(asked) became \(model.playbackRate)")
    }

    @Test("the player's menu offers the whole range and nothing beyond it")
    func theMenuSpansTheRange() {
        #expect(SpeedMenu.rates.map(Float.init).min() == PlaybackRateRule.range.lowerBound)
        #expect(SpeedMenu.rates.map(Float.init).max() == PlaybackRateRule.range.upperBound)
    }
}
#endif
