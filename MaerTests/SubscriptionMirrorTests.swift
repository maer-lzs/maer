// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The mirror of local subscriptions onto Audiobookshelf ran by itself at
/// every session start, created every local show there, private feeds
/// with their access included, set each to download by itself, and after
/// a refresh that missed a show created that one a second time. It now
/// runs only on the button of the source page, never with a feed that
/// stays home, never after a refresh that missed a show, and the server
/// downloads nothing by itself.
struct SubscriptionMirrorTests {
    @Test("the rule: with the switch off a feed that stays home is never created, nothing is created after a refresh that missed a show")
    func theRule() {
        #expect(PodcastSubscriptionSync.decide(reason: nil, includePrivate: false, refreshMissed: 0) == .create)
        #expect(PodcastSubscriptionSync.decide(reason: .accessInAddress, includePrivate: false, refreshMissed: 0) != .create)
        #expect(PodcastSubscriptionSync.decide(reason: nil, includePrivate: false, refreshMissed: 2) == .heldBack)
        #expect(PodcastSubscriptionSync.decide(reason: .login, includePrivate: false, refreshMissed: 1) != .create)
    }

    @Test("a feed with its access in the address stays home")
    func anAccessFeedStaysHome() {
        #expect(PodcastSubscriptions.staysHome("https://user:secret@feeds.example.org/show.xml",
                                               defaults: UserDefaults(suiteName: "mirror-\(UUID().uuidString)")!,
                                               ownHosts: [], access: { _ in .absent }))
    }

    // The pass itself runs in `SubscriptionMirrorSeamTests`; that it is
    // called by the button alone is a row of `OnePlaceFenceTests`.
}
#endif
