// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The switch that also transfers private feeds to Audiobookshelf: off for
/// every server until turned on there. On, a feed whose access stands in
/// its address goes; a feed with a login never, because Audiobookshelf
/// cannot sign in to it. The status line names what stayed.
@MainActor
struct PrivateFeedsSwitchTests {
    private func fresh() throws -> UserDefaults {
        let name = "private-feeds-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private static let none: (String) -> PodcastFeedAuth.Access = { _ in .absent }

    @Test("point 1: why a feed stays home, one reason each, the same set as staysHome")
    func theReasons() throws {
        let defaults = try fresh()
        let own: Set<String> = ["home.example"]
        let marked = "https://marked.example/feed.xml"
        defaults.set([PodcastIdentity.feedKey(marked)], forKey: AppStorageKeys.premiumMarkedFeeds)
        let mirrored = "https://mirror.example/feed.xml?token=abc"
        defaults.set([PodcastIdentity.feedKey(mirrored)], forKey: AppStorageKeys.pinchflatMirroredFeedKeys)
        let cases: [(String, PodcastSubscriptions.HomeReason?)] = [
            ("https://free.example/feed.xml", nil),
            ("https://u:p@paid.example/f", .login),
            ("u:p@paid.example/f", .login),
            ("https://paid.example/f?token=abc", .accessInAddress),
            (marked, .premium),
            ("https://home.example/feed.xml", .ownServer),
            (mirrored, .mirrored),
        ]
        for (feed, reason) in cases {
            #expect(PodcastSubscriptions.homeReason(feed, defaults: defaults, ownHosts: own, access: Self.none) == reason,
                    "\(feed)")
        }
        // A sign-in in the keychain, also one that cannot be read now, is a login.
        let free = "https://free.example/feed.xml"
        #expect(PodcastSubscriptions.homeReason(free, defaults: defaults, ownHosts: own,
                                                access: { _ in .present(user: "u", password: "p") }) == .login)
        #expect(PodcastSubscriptions.homeReason(free, defaults: defaults, ownHosts: own,
                                                access: { _ in .unknown }) == .login)
        // The same set as staysHome, both asked with the access of the witness.
        for (feed, _) in cases {
            #expect((PodcastSubscriptions.homeReason(feed, defaults: defaults, ownHosts: own, access: Self.none) != nil)
                    == PodcastSubscriptions.staysHome(feed, defaults: defaults, ownHosts: own, access: Self.none), "\(feed)")
        }
    }

    /// The access a witness hands in answers every step of the reason, the
    /// premium step too: a sign-in an earlier run left in the keychain for
    /// the same feed does not reach it.
    @Test("a sign-in left in the keychain does not reach a reason asked with its own access")
    func aLeftoverSignInStaysOutOfTheReason() throws {
        let defaults = try fresh()
        let free = "https://free-\(UUID().uuidString.lowercased()).example/feed.xml"
        let leftover = FeedAccessUnknownTests.keychain(PodcastIdentity.feedKey(free), .value("anna\ngeheim"))
        let reason = PodcastFeedAuth.$reading.withValue(leftover) {
            PodcastSubscriptions.homeReason(free, defaults: defaults, ownHosts: [], access: Self.none)
        }
        #expect(reason == nil, "the keychain answered past the access of the witness: \(String(describing: reason))")
    }

    @Test("point 1: off, every private feed stays; on, only a feed with its access in the address or premium without a login goes; own server and Pinchflat stay always")
    func theDecision() {
        typealias D = PodcastSubscriptionSync.Decision
        let table: [(PodcastSubscriptions.HomeReason?, Bool, D)] = [
            (nil, false, .create), (nil, true, .create),
            (.accessInAddress, false, .keptPrivate), (.accessInAddress, true, .create),
            (.premium, false, .keptPrivate), (.premium, true, .create),
            (.login, false, .keptPrivate), (.login, true, .keptLogin),
            (.ownServer, false, .keptOther), (.ownServer, true, .keptOther),
            (.mirrored, false, .keptOther), (.mirrored, true, .keptOther),
        ]
        for (reason, on, decision) in table {
            #expect(PodcastSubscriptionSync.decide(reason: reason, includePrivate: on, refreshMissed: 0) == decision,
                    "\(String(describing: reason)) on \(on)")
        }
        // After a refresh that missed a show nothing is created, the switch on or off.
        #expect(PodcastSubscriptionSync.decide(reason: nil, includePrivate: false, refreshMissed: 1) == .heldBack)
        #expect(PodcastSubscriptionSync.decide(reason: .accessInAddress, includePrivate: true, refreshMissed: 1) == .heldBack)
    }

    @Test("point 2: the switch is off by default and holds for its own server only, by the server's one name")
    func theSwitchPerServer() throws {
        let defaults = try fresh()
        let a = "https://abs.example"
        let b = "https://other.example"
        #expect(!AppStorageKeys.absPrivateFeeds(server: a, defaults: defaults), "on by default")
        AppStorageKeys.setAbsPrivateFeeds(true, server: a, defaults: defaults)
        #expect(AppStorageKeys.absPrivateFeeds(server: a, defaults: defaults))
        #expect(AppStorageKeys.absPrivateFeeds(server: "https://ABS.example/", defaults: defaults), "another spelling of the same server")
        #expect(!AppStorageKeys.absPrivateFeeds(server: b, defaults: defaults), "the switch of one server holds for another")
        AppStorageKeys.setAbsPrivateFeeds(false, server: a, defaults: defaults)
        #expect(!AppStorageKeys.absPrivateFeeds(server: a, defaults: defaults))
    }

    @Test("point 3: the status line names the private feeds left out and, apart, the feeds with a login")
    func theStatusLine() {
        let nothing = PodcastSubscriptionSync.Report().summary
        var kept = PodcastSubscriptionSync.Report()
        kept.keptPrivate = 2
        let privateLines = kept.summary?.split(separator: "\n") ?? []
        #expect(privateLines.count == 1 && privateLines.first?.contains("2") == true && kept.summary != nothing,
                "the private feeds left out are not named: \(kept.summary ?? "none")")
        var login = PodcastSubscriptionSync.Report()
        login.keptLogin = 1
        #expect(login.summary != nothing && login.summary?.contains("1") == true,
                "the feeds with a login are not named: \(login.summary ?? "none")")
        var both = PodcastSubscriptionSync.Report()
        both.keptPrivate = 2
        both.keptLogin = 1
        #expect(both.summary?.split(separator: "\n").count == 2, "two lines, each for itself")
        #expect(kept.summary != login.summary)
    }

    @Test("point 4 and 5: the pass reads the switch of the server it writes to and decides by the reasons; the page carries the switch", .needsTheSources)
    func thePassAndThePage() throws {
        let sync = try FetchAnswerTests.squeezedSource("Sources/Providers/PodcastSubscriptionSync.swift")
        #expect(sync.contains("AppStorageKeys.absPrivateFeeds(server:"), "the pass does not read the switch")
        #expect(sync.contains("decide(reason: reason(show.feedURL)")
                && sync.contains("= { PodcastSubscriptions.homeReason($0) }"), "the pass does not decide by the reasons")
        let page = try FetchAnswerTests.squeezedSource("Sources/Views/PodcastSourceView.swift")
        #expect(page.contains("AppSwitch(isOn: privateFeedsBinding) { Text(\"Also transfer private feeds\") }"),
                "the page carries no switch of its own form")
    }
}
#endif
