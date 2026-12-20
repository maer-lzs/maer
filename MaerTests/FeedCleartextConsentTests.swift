// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The login of a private feed goes to a public http address only with the
/// person's consent, as a server's sign-in does. The consent counts for the
/// origin: scheme, host and port. The home network and the mesh need none.
@MainActor
struct FeedCleartextConsentTests {
    private func defaults() -> UserDefaults {
        let suite = "feed-cleartext-\(UUID().uuidString)"
        let store = UserDefaults(suiteName: suite)!
        store.removePersistentDomain(forName: suite)
        return store
    }

    @Test("the origin of an address is its scheme, its host without case and its port, without the path")
    func theOrigin() {
        #expect(CleartextConsent.origin(of: "http://Feeds.Example.com:8945/feeds/a.xml") == "http://feeds.example.com:8945")
        #expect(CleartextConsent.origin(of: "http://feeds.example.com/feeds/a.xml") == "http://feeds.example.com")
        #expect(CleartextConsent.origin(of: "not an address with spaces") == nil)
    }

    @Test("a feed's login goes encrypted, at home, in the mesh and on the device; to public http only with the consent of its origin")
    func theLoginFollowsTheOrigin() {
        let store = defaults()
        for open in ["https://feeds.example.com/a.xml", "http://192.168.1.20:8945/feeds/a.xml",
                     "http://box.tail1234.ts.net/feeds/a.xml", "http://127.0.0.1:8945/feeds/a.xml"] {
            #expect(CleartextConsent.feedLoginMayGo(open, defaults: store), "\(open) asks")
        }
        #expect(!CleartextConsent.feedLoginMayGo("http://pf.example.com:8945/feeds/a.xml", defaults: store),
                "a login went to a public http address without consent")
        CleartextConsent.give("http://pf.example.com:8945", defaults: store)
        #expect(CleartextConsent.feedLoginMayGo("http://pf.example.com:8945/feeds/a.xml", defaults: store),
                "the consent of the server does not cover the feeds it serves")
        #expect(!CleartextConsent.feedLoginMayGo("http://pf.example.com:8946/feeds/a.xml", defaults: store),
                "another port is another origin")
        CleartextConsent.give("http://abs.example.com/audiobookshelf", defaults: store)
        #expect(CleartextConsent.feedLoginMayGo("http://abs.example.com/feed/b.xml", defaults: store),
                "a server's consent with a path does not cover the feeds of its origin")
    }

    @Test("the question gives the consent to the origin, and it covers every feed there")
    func theQuestionGivesTheOrigin() {
        let store = defaults()
        #expect(!CleartextConsent.coversOrigin("http://feeds.example.net:8080/b.xml", defaults: store))
        CleartextConsent.giveOrigin("http://feeds.example.net:8080/a.xml", defaults: store)
        #expect(CleartextConsent.coversOrigin("http://feeds.example.net:8080/b.xml", defaults: store),
                "a second feed of the same origin asks again")
        #expect(!CleartextConsent.coversOrigin("http://feeds.example.net:8081/b.xml", defaults: store))
    }

    @Test("saving a login asks only for public http without the consent of its origin, and only with a login")
    func savingALoginAsks() {
        let store = defaults()
        let feed = "http://feeds.example.org/private.xml"
        #expect(CleartextConsent.feedAsksBeforeLogin(feed, user: "anna", password: "geheim", defaults: store),
                "a login was saved for public http without the question")
        #expect(!CleartextConsent.feedAsksBeforeLogin(feed, user: "", password: "", defaults: store), "no login, no question")
        #expect(!CleartextConsent.feedAsksBeforeLogin("http://10.0.0.5/feed.xml", user: "anna", password: "geheim", defaults: store))
        CleartextConsent.giveOrigin(feed, defaults: store)
        #expect(!CleartextConsent.feedAsksBeforeLogin(feed, user: "anna", password: "geheim", defaults: store),
                "asked again after the consent")
    }

    @Test("the step of the update in the old form: the server consents stay, a feed with a login at public http gets its origin once")
    func theUpdateKeepsTheFeeds() {
        let store = defaults()
        // The form before this build: the servers seeded, exact keys, no feed step yet.
        store.set(["http://old.example.com"], forKey: AppStorageKeys.cleartextConsents)
        store.set(true, forKey: AppStorageKeys.cleartextConsentsSeeded)
        CleartextConsent.seedFeedLogins(["http://pf.example.com:8945/feeds/a.xml", "http://10.0.0.5/feed.xml",
                                         "https://safe.example.com/f.xml"], defaults: store)
        #expect(CleartextConsent.coversOrigin("http://pf.example.com:8945/feeds/a.xml", defaults: store),
                "a feed with its login before the update broke off")
        #expect(CleartextConsent.isGiven("http://old.example.com", defaults: store), "the step lost a server's consent")
        #expect(!CleartextConsent.coversOrigin("http://10.0.0.5/feed.xml", defaults: store), "a home address got a consent")
        CleartextConsent.seedFeedLogins(["http://later.example.com/f.xml"], defaults: store)
        #expect(!CleartextConsent.coversOrigin("http://later.example.com/f.xml", defaults: store),
                "a login saved after the update got the consent without the question")
    }

    @Test("a present login goes to public http only with the consent; none and an unreadable one carry nothing")
    func theAccessMayGo() throws {
        let store = defaults()
        let open = try #require(URL(string: "http://pf.example.com:8945/feeds/a.xml"))
        let login = PodcastFeedAuth.Access.present(user: "anna", password: "geheim")
        #expect(!PodcastFeedAuth.loginMayGo(login, to: open, defaults: store), "the login went without the consent")
        #expect(PodcastFeedAuth.loginMayGo(.absent, to: open, defaults: store))
        #expect(PodcastFeedAuth.loginMayGo(login, to: try #require(URL(string: "https://pf.example.com/feeds/a.xml")), defaults: store))
        CleartextConsent.give("http://pf.example.com:8945", defaults: store)
        #expect(PodcastFeedAuth.loginMayGo(login, to: open, defaults: store))
    }

    @Test("a feed request carries the login only where it may go")
    func theRequestWithholdsTheLogin() throws {
        let url = try #require(URL(string: "http://pf.example.com:8945/feeds/\(UUID().uuidString).xml"))
        let key = PodcastIdentity.feedKey(url.absoluteString)
        let held = PodcastFeedAuth.$reading.withValue(FeedAccessUnknownTests.keychain(key, .value("anna\ngeheim"))) {
            PodcastSubscriptions.feedRequest(url, sendsAccess: true, loginMayGo: false)
        }
        #expect(held?.value(forHTTPHeaderField: "Authorization") == nil, "the login went to public http without the consent")
        let sent = PodcastFeedAuth.$reading.withValue(FeedAccessUnknownTests.keychain(key, .value("anna\ngeheim"))) {
            PodcastSubscriptions.feedRequest(url, sendsAccess: true, loginMayGo: true)
        }
        #expect(sent?.value(forHTTPHeaderField: "Authorization") != nil)
    }

    @Test("a feed not followed for want of the consent has its own reason")
    func theAdoptionKnowsTheConsent() {
        #expect(FeedAdoptionPending.Reason(rawValue: "consent") != nil, "a feed waiting for the consent reads as another failure")
    }

    @Test("signing the server out takes the cover of its feeds, removing a feed's login forgets its origin")
    func theConsentIsForgotten() {
        let store = defaults()
        let server = "http://pf.example.com:8945"
        let feed = "http://pf.example.com:8945/feeds/a.xml"
        CleartextConsent.give(server, defaults: store)
        #expect(CleartextConsent.feedLoginMayGo(feed, defaults: store))
        CleartextConsent.forget(server, defaults: store)
        #expect(!CleartextConsent.feedLoginMayGo(feed, defaults: store), "a signed out server still covers its feeds")
        let own = "http://feeds.example.org:8080/private.xml"
        CleartextConsent.giveOrigin(own, defaults: store)
        #expect(CleartextConsent.coversOrigin(own, defaults: store))
        CleartextConsent.forgetOrigin(own, defaults: store)
        #expect(!CleartextConsent.coversOrigin(own, defaults: store), "a removed login left its consent")
    }

    static let mirrored = ["http://pf.example.com:8945/feeds/a.xml", "http://pf.example.com:8945/feeds/b.xml",
                           "http://pf.example.com:8946/feeds/c.xml", "http://pf.example.com:8946/feeds/d.xml"]

    @Test("the Pinchflat import asks once per origin without the consent; no takes its feeds without the login and says how many")
    func theImportAsksPerOrigin() {
        let covered: (String) -> Bool = { $0.contains(":8945/") }
        let plan = PinchflatMirror.loginPlan(feeds: Self.mirrored, covered: covered)
        #expect(plan.withLogin == Array(Self.mirrored.prefix(2)), "a feed of an origin without the consent took the login")
        #expect(plan.asks == ["http://pf.example.com:8946"], "the import does not ask once for the other origin")
        #expect(plan.withoutLogin.isEmpty)
        let declined = plan.answered(yes: [])
        #expect(declined.withoutLogin == Array(Self.mirrored.suffix(2)), "a no left the feeds out or gave them the login")
        #expect(declined.withLogin == Array(Self.mirrored.prefix(2)))
        #expect(PinchflatMirror.withoutLoginSentence(2) != nil, "the page does not say that feeds came without their login")
        #expect(PinchflatMirror.withoutLoginSentence(0) == nil)
        let agreed = plan.answered(yes: ["http://pf.example.com:8946"])
        #expect(agreed.withLogin == Self.mirrored && agreed.withoutLogin.isEmpty)
    }

    // MARK: - Fences

    /// The closure that opens first after `start`, to its matching brace:
    /// the fence reads what the button does, not a number of characters.
    nonisolated static func closure(after start: String, in text: String) -> String {
        guard let begin = text.range(of: start), let open = text[begin.upperBound...].firstIndex(of: "{") else { return "" }
        var depth = 0
        var index = open
        while index < text.endIndex {
            if text[index] == "{" { depth += 1 }
            if text[index] == "}" { depth -= 1; if depth == 0 { return String(text[open...index]) } }
            index = text.index(after: index)
        }
        return ""
    }

    @Test("the reader of a closure stops at its own brace and passes nested ones")
    func theClosureReaderTears() {
        let text = "Button(\"Remove Login\", role: .destructive) {\n    if x { a() }\n    forget()\n}\nlater()"
        #expect(Self.closure(after: "Button(\"Remove Login\", role: .destructive)", in: text)
                    == "{\n    if x { a() }\n    forget()\n}")
        #expect(!Self.closure(after: "Button(\"Remove Login\", role: .destructive)", in: text).contains("later()"))
        #expect(Self.closure(after: "missing", in: text).isEmpty)
    }

    @Test("the fetch waits for the consent, the stream and the download carry the login only where it may go", .needsTheSources)
    func theDoorsAsk() throws {
        let subscriptions = try FetchAnswerTests.squeezedSource("Sources/Providers/PodcastSubscriptions.swift")
        #expect(subscriptions.contains("return .awaitsConsent"), "the fetch does not say that it waits for the consent")
        #expect(subscriptions.contains("feedRequest(feedURL, sendsAccess: sendsAccess, loginMayGo:"),
                "the fetch builds its request without asking whether the login may go")
        let auth = try FetchAnswerTests.squeezedSource("Sources/Networking/PodcastFeedAuth.swift")
        let stream = try #require(auth.range(of: "static func streamHeaders(forItemId id: String, feed: URL?, to target: URL)"))
        let rest = auth[stream.upperBound...]
        let body = rest[..<(rest.range(of: "static func ")?.lowerBound ?? rest.endIndex)]
        #expect(body.contains("loginMayGo("), "a stream or a download carries the login without the consent")
    }

    @Test("saving a feed's login asks first and says it when the answer is no; Pinchflat takes a feed without its login and says it", .needsTheSources)
    func theFormsAsk() throws {
        let page = try FetchAnswerTests.squeezedSource("Sources/Views/PodcastSourceView.swift")
        #expect(page.components(separatedBy: "CleartextConsent.feedAsksBeforeLogin(").count - 1 >= 2,
                "adding a feed and the editor save a login without the question")
        #expect(page.contains("The login was not saved: this feed is reached without encryption."))
        let mirror = try FetchAnswerTests.squeezedSource("Sources/Networking/PinchflatClient.swift")
        #expect(mirror.contains("CleartextConsent.feedLoginMayGo("), "the import writes a login for an origin without the consent")
        #expect(page.contains("PinchflatMirror.withoutLoginSentence("), "the import does not say which feeds came without their login")
        #expect(mirror.contains("PinchflatMirror.loginPlan("), "the import does not plan the login per origin")
        #expect(mirror.contains("for origin in plan.asks"), "the import does not ask once per origin of the plan")
        #expect(page.components(separatedBy: "PinchflatSync.mirror(asking: askOrigin)").count - 1 == 2,
                "a mirror the person starts does not put the question")
        #expect(Self.closure(after: "Button(\"Remove Login\", role: .destructive)", in: page)
                    .contains("CleartextConsent.forgetOrigin("), "removing a feed's login keeps its consent")
    }

    @Test("a show and a feed not followed show that they wait for the consent, with the way to the question", .needsTheSources)
    func theWaitIsVisible() throws {
        let banner = try FetchAnswerTests.squeezedSource("Sources/Views/Podcasts/ShowAccessRefusedBanner.swift")
        #expect(banner.contains("struct ShowAwaitsConsentNotice: View"), "the show has no state for the missing consent")
        let show = try FetchAnswerTests.squeezedSource("Sources/Views/Podcasts/PodcastShowView.swift")
        #expect(show.contains("subs.awaitsConsent(show)") && show.contains(".cleartextFeedLoginQuestion("),
                "the show does not offer the question when it waits for the consent")
        let row = try FetchAnswerTests.squeezedSource("Sources/Views/Podcasts/NotFollowedRow.swift")
        #expect(row.contains("case .consent"), "a feed not followed for the consent offers no way to the question")
    }

    @Test("the step of the update for feeds runs once at the start, and only the question gives an origin", .needsTheSources)
    func theStepAndTheGiver() throws {
        let texts = ProjectFileIntegrityTests.sourceTexts(in: ["Sources"])
        let seeding = texts.filter { SyncContractFenceTests.stripped($0.text).contains("CleartextConsent.seedFeedLogins(") }.map(\.name)
        #expect(seeding == ["PodcastSubscriptions.swift"], "the step of the update for feeds runs in \(seeding)")
        let giving = texts.filter { SyncContractFenceTests.stripped($0.text).contains("CleartextConsent.giveOrigin(") }.map(\.name)
        #expect(giving == ["CleartextHint.swift"], "an origin gets the consent elsewhere: \(giving)")
    }
}
#endif
