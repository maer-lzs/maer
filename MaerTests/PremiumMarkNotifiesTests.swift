// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Combine
@testable import Maer

/// The manual premium mark changed a value and left the
/// notifying to the CALLER. Four places did it, and all four remembered
/// to, which is luck and no guarantee. A fifth would have set the mark
/// and every row would have kept showing the old one, without a word.
///
/// The same form as `canPlayNow`: a duty that is spread over the callers
/// is a claim about all future callers.
@MainActor
struct PremiumMarkNotifiesTests {
    /// On BEHAVIOR: the change reports itself. The case holds the
    /// promise that was previously kept by hand in four places.
    @Test("The mark notifies by itself, when it is set and when it goes", .ownStores, arguments: [true, false])
    func themarkNotifiesItself(_ marked: Bool) async throws {
        let feed = "https://example.org/feed.xml"
        let defaults = AppStorageKeys.store
        try await OwnPodcastStore.run { subs in
            if !marked { defaults.set([PodcastIdentity.feedKey(feed)], forKey: AppStorageKeys.premiumMarkedFeeds) }
            var seen = 0
            let token = subs.objectWillChange.sink { _ in seen += 1 }
            defer { token.cancel() }
            PodcastSubscriptions.setManualPremium(marked, feedURL: feed, defaults: defaults)
            await eventually("a surface hears of the mark") { seen > 0 }
            #expect(PodcastSubscriptions.isManuallyMarkedPremium(feed, defaults: defaults) == marked)
        }
    }
}
#endif
