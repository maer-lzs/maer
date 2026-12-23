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
        let reason = GPodderVisibleSubscriptions.home()
        #expect(!GPodderVisibleSubscriptions.mayCarryActions(feedURL: Self.premiumFeed, premiumOptIn: false, reason: reason))
        #expect(GPodderVisibleSubscriptions.mayCarryActions(feedURL: Self.premiumFeed, premiumOptIn: true, reason: reason))
        #expect(GPodderVisibleSubscriptions.mayCarryActions(feedURL: Self.plain, premiumOptIn: false, reason: reason))
    }

    /// A sign-in before the host and a server of the person's own are no
    /// matter of the switch: its sentence speaks of private feeds.
    @Test("no address the home rule holds leaves in an action or in the list; the switch lifts only access in the address")
    func heldAddressesStayOff() async throws {
        let access = "https://private.example/show/feed.xml?access_token=abc"
        let login = "https://anna:geheim@private.example/feed.xml"
        let own = "https://gpodder-own.example/feed.xml"
        let reason = GPodderVisibleSubscriptions.home(ownHosts: ["gpodder-own.example"])
        for switchedOn in [false, true] {
            let carries = { (feed: String) in
                GPodderVisibleSubscriptions.mayCarryActions(feedURL: feed, premiumOptIn: switchedOn, reason: reason)
            }
            #expect(carries(access) == switchedOn, "access in the address, the switch \(switchedOn)")
            #expect(!carries(login), "a sign-in before the host left, the switch \(switchedOn)")
            #expect(!carries(own), "a feed of the person's own server left, the switch \(switchedOn)")
            #expect(carries(Self.plain))
            let split = GPodderVisibleSubscriptions.split([access, login, own, Self.plain].map { ($0, nil) }, premiumOptIn: switchedOn,
                                                          reason: reason)
            #expect(Set(split.byNorm.values) == Set(switchedOn ? [access, Self.plain] : [Self.plain]))
            #expect(split.hiddenNorms.count == (switchedOn ? 2 : 3), "a held feed is named hidden, so the server's copy is not adopted")
        }
        // Without a reason of the case both ways know the servers set up
        // here; an own server answers before the keychain is asked.
        try await Leftover.defaults([AppStorageKeys.absSignedInServer: "https://gpodder-own.example"]) {
            #expect(GPodderVisibleSubscriptions.homeQuestion()(own) == .ownServer, "the list does not know the own server")
            #expect(!GPodderVisibleSubscriptions.mayCarryActions(feedURL: own, premiumOptIn: true), "an action does not know the own server")
        }
    }

    @Test("the sentence that a token feed is never synced stands only while it is true, with the switch off")
    func sentence() {
        #expect(GPodderVisibleSubscriptions.saysNeverSynced(premiumOptIn: false))
        #expect(!GPodderVisibleSubscriptions.saysNeverSynced(premiumOptIn: true))
    }
}
#endif
