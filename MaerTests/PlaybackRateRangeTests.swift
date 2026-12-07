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

    @Test("the setter keeps the speed, and the three lists of speeds share the rule's bounds", .needsTheSources)
    func theSetterAndTheLists() throws {
        let player = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/PlayerViewModel.swift"))
        let setter = try #require(player.range(of: "    func setPlaybackRate(_ rate: Float) {"))
        #expect(player[setter.upperBound...].prefix(300).contains("PlaybackRateRule.kept(rate)"), "the setter takes any number")
        for (file, name) in [("Sources/Views/PlaybackMenus.swift", "static let rates"),
                             ("Sources/Views/SettingsView.swift", "private static let speedSteps"),
                             ("Sources/Views/Podcasts/PodcastShowSettingsSheet.swift", "private let rates")] {
            let text = try SourceTree.text(SourceTree.root.appendingPathComponent(file))
            let line = try #require(text.components(separatedBy: "\n").first { $0.contains(name) }, "\(file): no list")
            let numbers = try #require(line.split(separator: "[").last?.split(separator: "]").first)
                .split(separator: ",").compactMap { Float($0.trimmingCharacters(in: .whitespaces)) }
            #expect(numbers.min() == PlaybackRateRule.range.lowerBound && numbers.max() == PlaybackRateRule.range.upperBound,
                    "\(file): \(numbers)")
            // The same steps in every list: a show at one speed reads the
            // same step in the player's menu.
            #expect(numbers == SpeedMenu.rates.map(Float.init), "\(file) offers other steps: \(numbers)")
        }
    }
}
#endif
