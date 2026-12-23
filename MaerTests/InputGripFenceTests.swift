// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A view that blocks the finger alone stays open to VoiceOver, Voice
/// Control, Switch Control and Full Keyboard Access, which reach it through
/// the accessibility tree. Measured: a text-only episode's invisible play
/// button opened the episode for VoiceOver, and the collapsed sort bar stayed
/// reachable while out of sight. A view that takes no input takes the one
/// grip `takesInput(_:)`; blocking the finger alone is held only where a view
/// is pure decoration over something else and stays readable.
struct InputGripFenceTests {
    /// The text-only episode's button is out of sight and out of the tree,
    /// and the place that fires asks too: a tap that still reaches it opens
    /// nothing, and asks nothing about a restart.
    @Test("a tap on the invisible play button of a text-only episode opens nothing; every other tap does its one thing")
    @MainActor
    func theTextOnlyPlayButtonOpensNothing() {
        typealias Tap = EpisodeRowPlayButton.Tap
        var asked = 0
        func tap(playing: Bool = false, current: Bool = false, playable: Bool, played: Bool = false) -> Tap {
            Tap.of(isPlaying: playing, isCurrent: current, playable: playable, restarts: { asked += 1; return played }())
        }
        #expect(tap(playable: false) == .nothing)
        #expect(tap(playable: false, played: true) == .nothing)
        #expect(asked == 0, "the action asks to restart before it asks whether there is anything to play")
        #expect(tap(playable: true) == .open)
        #expect(tap(playable: true, played: true) == .restart)
        #expect(tap(current: true, playable: true, played: true) == .resume)
        #expect(tap(playing: true, current: true, playable: true) == .pause)
    }
}
#endif
