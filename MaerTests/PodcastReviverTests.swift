// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The reviver. A measured episode came back TWICE
/// after being finished (once by listening to the end, once by hand). The
/// mechanism, measured in code: restoring a loaded episode flushed the
/// RESTORED state immediately, re-stamping the old position (21:09) as fresh.
/// Locally and to gpodder. On every app start of whichever device still held
/// the episode. A freshly-stamped old position outvotes a younger finished
/// mark on every sync; no single loss, a repeat offender.
///
/// The rule is Winterfell one layer up: the restore is a witness of LOADING,
/// not of LISTENING.
@Suite struct PodcastReviverTests {

    /// Merely holding an episode in the player is not an event.
    @Test func aRestoredEpisodeWritesNothing() {
        #expect(!SyncRules.mayWritePodcastLocalState(playedSinceLoad: false,
                                                     deliberateRestart: false,
                                                     deliberateSeek: false))
    }

    /// The three things that ARE events: playback, a deliberate restart, a
    /// deliberate seek. Each is the user (or the audio) actually acting.
    @Test func eventsMayWrite() {
        #expect(SyncRules.mayWritePodcastLocalState(playedSinceLoad: true,
                                                    deliberateRestart: false,
                                                    deliberateSeek: false))
        #expect(SyncRules.mayWritePodcastLocalState(playedSinceLoad: false,
                                                    deliberateRestart: true,
                                                    deliberateSeek: false))
        #expect(SyncRules.mayWritePodcastLocalState(playedSinceLoad: false,
                                                    deliberateRestart: false,
                                                    deliberateSeek: true))
    }

    /// The adoption side, pinned as the constellation of the finding: a
    /// finished mark (position = duration, YOUNGER) must not lose to an old
    /// position that was merely re-pushed. With honest timestamps the
    /// newer-wins rule handles it. The fix is that re-pushes now CARRY their
    /// honest (old) timestamp instead of the push moment.
    @Test func anHonestlyStampedOldPositionLosesToTheYoungerFinishedMark() {
        let finished: [Double] = [1800, 2_000_000, 1800]
        #expect(GPodderMergePath.of(local: finished, serverTsMs: 1_000_000, serverTotal: 1800) == nil)
        #expect(GPodderMergePath.of(local: finished, serverTsMs: 2_000_000, serverTotal: 1800) == nil,
                "the own mark came back from the server and was adopted")
        #expect(GPodderMergePath.of(local: finished, serverTsMs: 2_000_001, serverTotal: 1800) == .adopt)
    }
}
#endif

/// The oPodSync database identifies actions by URL INCLUDING
/// `?updated=`. 12 episodes there fall apart into separate history strands.
/// MEASURED against our code: Maer does not inherit this. `normalizeEnclosure`
/// strips query, scheme and slashes at BOTH matching ends (byEnclosure
/// construction and action match). This fence pins the invariance, so that no
/// future rebuild loses the normalization at one end.
@Suite struct EnclosureVariantTests {

    @Test func updatedParameterVariantsCollapseToOneKey() {
        let a = PodcastSubscriptions.normalizeEnclosure("https://cdn.example/ep1.mp3?updated=1700000000")
        let b = PodcastSubscriptions.normalizeEnclosure("https://cdn.example/ep1.mp3?updated=1799999999")
        let c = PodcastSubscriptions.normalizeEnclosure("http://CDN.example/ep1.mp3/")
        #expect(a == b)
        #expect(b == c)
    }

    /// Different EPISODES must not collapse. The normalisation removes noise,
    /// never identity.
    @Test func differentEpisodesStayApart() {
        #expect(PodcastSubscriptions.normalizeEnclosure("https://cdn.example/ep1.mp3")
                != PodcastSubscriptions.normalizeEnclosure("https://cdn.example/ep2.mp3"))
    }
}
