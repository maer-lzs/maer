// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The switch "premium feeds sync" covers the episode actions too: with it
/// off, a token feed's address never leaves in an action.
struct GPodderTokenActionsTests {
    static let premiumFeed = "https://premium.example/feed.xml?token=abc123"
    static let plain = "https://example.org/feed.xml"

    @Test("the rule: a token feed carries actions only with the switch on; every other feed always")
    func rule() {
        #expect(!GPodderVisibleSubscriptions.mayCarryActions(feedURL: Self.premiumFeed, premiumOptIn: false))
        #expect(GPodderVisibleSubscriptions.mayCarryActions(feedURL: Self.premiumFeed, premiumOptIn: true))
        #expect(GPodderVisibleSubscriptions.mayCarryActions(feedURL: Self.plain, premiumOptIn: false))
    }

    @Test("the sentence that a token feed is never synced stands only while it is true, with the switch off")
    func sentence() {
        #expect(GPodderVisibleSubscriptions.saysNeverSynced(premiumOptIn: false))
        #expect(!GPodderVisibleSubscriptions.saysNeverSynced(premiumOptIn: true))
    }
}
#endif
