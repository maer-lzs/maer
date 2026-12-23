// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import MediaPlayer
@testable import Maer

/// The lock screen belongs to the player model that wrote it last: an
/// older model that stops later, as the player an overtaken open built,
/// cleared the lock screen of the newer session.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles)
struct NowPlayingOwnerTests {
    @Test("an older model's stop leaves the lock screen of a newer one, the newer one's stop clears it")
    func anOlderStopLeavesTheNewerLockScreen() {
        let older = PlayerViewModel(provider: MockProvider(), stats: OwnStats.make())
        let newer = PlayerViewModel(provider: MockProvider(), stats: OwnStats.make())
        older.updateNowPlayingInfo()
        newer.updateNowPlayingInfo()
        older.stop()
        #expect(MPNowPlayingInfoCenter.default().nowPlayingInfo != nil, "the older model cleared the newer session's lock screen")
        newer.stop()
        #expect(MPNowPlayingInfoCenter.default().nowPlayingInfo == nil, "the model that wrote it last clears it")
    }

    @Test("the rule: a stop clears only what the stopping model wrote last, or what nobody claims")
    func theRule() {
        let first = NSObject(), second = NSObject()
        let a = ObjectIdentifier(first), b = ObjectIdentifier(second)
        #expect(NowPlayingOwner.clears(stopping: a, lastWriter: a))
        #expect(!NowPlayingOwner.clears(stopping: a, lastWriter: b))
        #expect(NowPlayingOwner.clears(stopping: a, lastWriter: nil))
    }
}
#endif
