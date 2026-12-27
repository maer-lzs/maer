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
    /// A fresh store, after the step of the update unless the case is about
    /// the old form: before it, the gate gives an old login its consent.
    private func defaults(afterTheStep: Bool = true) -> UserDefaults {
        let suite = "feed-cleartext-\(UUID().uuidString)"
        let store = UserDefaults(suiteName: suite)!
        store.removePersistentDomain(forName: suite)
        if afterTheStep { store.set(true, forKey: AppStorageKeys.cleartextFeedConsentsSeeded) }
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

    @Test("a new feed asks by the address its login goes to: a foreign host is reached over https, one of the person's own servers as typed")
    func aNewFeedAsksByTheAddressItIsReachedAt() throws {
        let store = defaults()
        let feed = "http://feeds.example.org/private.xml"
        for (own, asks) in [(Set<String>(), false), (["feeds.example.org"], true)] {
            let asked = try #require(PodcastFeedAddress.requestURL(feed, ownHosts: own)).absoluteString
            #expect(CleartextConsent.feedAsksBeforeLogin(asked, user: "anna", password: "geheim", defaults: store) == asks)
        }
    }

    @Test("the step of the update in the old form: the server consents stay, a feed with a login at public http gets its origin once")
    func theUpdateKeepsTheFeeds() {
        let store = defaults(afterTheStep: false)
        // The form before this build: the servers seeded, exact keys, no feed step yet.
        store.set(["http://old.example.com"], forKey: AppStorageKeys.cleartextConsents)
        store.set(true, forKey: AppStorageKeys.cleartextConsentsSeeded)
        CleartextConsent.noteBuildStart(Self.start, defaults: store)
        CleartextConsent.seedFeedLogins(["http://pf.example.com:8945/feeds/a.xml", "http://10.0.0.5/feed.xml",
                                         "https://safe.example.com/f.xml"], made: { _ in Self.old }, defaults: store)
        #expect(CleartextConsent.coversOrigin("http://pf.example.com:8945/feeds/a.xml", defaults: store),
                "a feed with its login before the update broke off")
        #expect(CleartextConsent.isGiven("http://old.example.com", defaults: store), "the step lost a server's consent")
        #expect(!CleartextConsent.coversOrigin("http://10.0.0.5/feed.xml", defaults: store), "a home address got a consent")
        CleartextConsent.seedFeedLogins(["http://later.example.com/f.xml"], made: { _ in Self.old }, defaults: store)
        #expect(!CleartextConsent.coversOrigin("http://later.example.com/f.xml", defaults: store),
                "a login saved after the update got the consent without the question")
    }

    @Test("the first fetch after the update carries the login of the old form and shows no notice, whatever runs first")
    func theOldFormCarriesItsLoginOnTheFirstFetch() throws {
        let store = defaults(afterTheStep: false)
        // The old form: a login at public http, no consent, the step not run yet.
        let feed = try #require(URL(string: "http://old.example.com:8080/feed.xml"))
        let login = PodcastFeedAuth.Access.present(user: "anna", password: "geheim")
        CleartextConsent.noteBuildStart(Self.start, defaults: store)
        #expect(PodcastFeedAuth.loginMayGo(login, to: feed, defaults: store, made: { Self.old }),
                "the first fetch waited for the consent before the step")
        #expect(CleartextConsent.feedLoginMayGo(feed.absoluteString, defaults: store),
                "the origin has no consent after the first fetch, so the show shows the notice")
        let other = try #require(URL(string: "http://old2.example.com/f.xml"))
        #expect(PodcastFeedAuth.loginMayGo(headers: ["Authorization": "Basic YQ=="], to: other, defaults: store, made: { Self.old }),
                "the stream of the old form went without its login")
        // After the step a new origin waits for the question as built.
        store.set(true, forKey: AppStorageKeys.cleartextFeedConsentsSeeded)
        let later = try #require(URL(string: "http://later.example.com/f.xml"))
        #expect(!PodcastFeedAuth.loginMayGo(login, to: later, defaults: store), "a login after the step went without the question")
    }

    @Test("the step waits for a locked keychain and sets its mark only after it ran")
    func theStepWaitsForTheKeychain() {
        let store = defaults(afterTheStep: false)
        let feed = "http://pub.example.com/a.xml"
        CleartextConsent.noteBuildStart(Self.start, defaults: store)
        let locked = CleartextConsent.seedFeedLogins(shows: [feed], made: nil, defaults: store)
        #expect(!locked, "the step counts as done while the keychain is locked")
        #expect(!store.bool(forKey: AppStorageKeys.cleartextFeedConsentsSeeded), "the mark stands before the step ran")
        let done = CleartextConsent.seedFeedLogins(shows: [feed], made: [PodcastIdentity.feedKey(feed): Self.old], defaults: store)
        #expect(store.bool(forKey: AppStorageKeys.cleartextFeedConsentsSeeded), "the mark is missing after the step ran")
        #expect(CleartextConsent.feedLoginMayGo(feed, defaults: store), "the step gave the feed's origin no consent")
        #expect(done)
    }

    // MARK: - The old form is what this device stored before the build

    /// The first start of the build in the witnesses, and entries made before and after it.
    nonisolated static let start = Date(timeIntervalSince1970: 1_800_000_000)
    nonisolated static let old = CleartextConsent.Made(created: start.addingTimeInterval(-60), synchronizable: false)
    nonisolated static let new = CleartextConsent.Made(created: start.addingTimeInterval(60), synchronizable: false)

    @Test("a feed whose login was stored after the update asks like every new one, also before the step ran")
    func aFeedAddedAfterTheUpdateAsks() throws {
        let store = defaults(afterTheStep: false)
        CleartextConsent.noteBuildStart(Self.start, defaults: store)
        let login = PodcastFeedAuth.Access.present(user: "anna", password: "geheim")
        let added = try #require(URL(string: "http://new.example.com/f.xml"))
        #expect(!PodcastFeedAuth.loginMayGo(login, to: added, defaults: store, made: { Self.new }),
                "a login stored after the update went without the question")
        #expect(!CleartextConsent.feedLoginMayGo(added.absoluteString, defaults: store),
                "a login stored after the update gave its origin the consent")
        let kept = try #require(URL(string: "http://kept.example.com/f.xml"))
        #expect(PodcastFeedAuth.loginMayGo(login, to: kept, defaults: store, made: { Self.old }))
    }

    @Test("the step gives the consent only to the feeds stored before the update")
    func theStepTakesOnlyTheOldForm() {
        let store = defaults(afterTheStep: false)
        CleartextConsent.noteBuildStart(Self.start, defaults: store)
        let kept = "http://kept.example.com/f.xml", added = "http://new.example.com/f.xml"
        CleartextConsent.seedFeedLogins(shows: [kept, added], made: [PodcastIdentity.feedKey(kept): Self.old,
                                                                     PodcastIdentity.feedKey(added): Self.new], defaults: store)
        #expect(!CleartextConsent.feedLoginMayGo(added, defaults: store), "the step gave a feed stored after the update the consent")
        #expect(CleartextConsent.feedLoginMayGo(kept, defaults: store))
    }

    @Test("the old form is an entry this device made before the first start of the build, both times known")
    func theOldFormIsWhatWasCreatedBefore() {
        let start = Self.start
        #expect(CleartextConsent.isOldForm(created: start.addingTimeInterval(-1), since: start, synchronizable: false))
        #expect(!CleartextConsent.isOldForm(created: start, since: start, synchronizable: false), "an entry of the start counts as old")
        #expect(!CleartextConsent.isOldForm(created: start.addingTimeInterval(1), since: start, synchronizable: false),
                "an entry after the start counts as old")
        #expect(!CleartextConsent.isOldForm(created: nil, since: start, synchronizable: false), "an entry of unknown age counts as old")
        #expect(!CleartextConsent.isOldForm(created: start, since: nil, synchronizable: false), "an entry counts as old without the start")
    }

    @Test("an entry of the iCloud keychain brings the date of another device, so it is never the old form")
    func anEntryFromAnotherDeviceAsks() {
        #expect(!CleartextConsent.isOldForm(created: Self.start.addingTimeInterval(-60), since: Self.start, synchronizable: true),
                "an entry synced from another device counts as stored here before the update")
    }

    @Test("twins of one key in the keychain are the old form only when every entry is local and old")
    func twinsAreOldOnlyTogether() {
        let synced = CleartextConsent.Made(created: Self.start.addingTimeInterval(-60), synchronizable: true)
        let unknown = CleartextConsent.Made(created: nil, synchronizable: false)
        #expect(CleartextConsent.Made.merged([Self.old, synced]).synchronizable,
                "a local twin hid the entry of the iCloud keychain")
        let localTwins = CleartextConsent.Made.merged([Self.old, Self.new])
        #expect(!CleartextConsent.isOldForm(created: localTwins.created, since: Self.start, synchronizable: localTwins.synchronizable),
                "an old twin hid a new one")
        #expect(CleartextConsent.Made.merged([Self.old, unknown]).created == nil, "a twin of unknown age was taken as old")
        let one = CleartextConsent.Made.merged([Self.old])
        #expect(CleartextConsent.isOldForm(created: one.created, since: Self.start, synchronizable: one.synchronizable))
        let reversed = CleartextConsent.Made.merged([Self.new, Self.old])
        #expect(!CleartextConsent.isOldForm(created: reversed.created, since: Self.start, synchronizable: reversed.synchronizable))
    }

    @Test("the reading of a feed's entries merges its twins", .ownStores)
    func theTwinsAreMergedWhereTheyAreRead() {
        // A save leaves no twin, so both items are laid down as a move that
        // broke off between them leaves them.
        for travels in [false, true] {
            let item: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: KeychainStore.service,
                kSecAttrAccount as String: "feedAuth.twin", kSecValueData as String: Data("anna\ngeheim".utf8),
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
                kSecAttrSynchronizable as String: travels ? kCFBooleanTrue as Any : kCFBooleanFalse as Any,
            ]
            #expect(KeychainCalls.current.add(item as CFDictionary) == errSecSuccess, "the precondition: both twins stand")
        }
        #expect(PodcastFeedAuth.loginCreated(feedKey: "twin")?.synchronizable == true, "the local twin hid the synced one")
        #expect(PodcastFeedAuth.loginsMade()?["twin"]?.synchronizable == true, "the local twin hid the synced one in the step")
    }

    @Test("the first start of the build is written once and never moved by a later start")
    func theStartIsWrittenOnce() {
        let store = defaults()
        CleartextConsent.noteBuildStart(Self.start, defaults: store)
        #expect(CleartextConsent.buildStart(defaults: store) == Self.start, "the first start is not written")
        CleartextConsent.noteBuildStart(Self.start.addingTimeInterval(86_400), defaults: store)
        #expect(CleartextConsent.buildStart(defaults: store) == Self.start, "a later start moved the first one")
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

    @Test("removing a feed's login leaves the consent of a server set up at the same origin; without the server it goes",
          .ownStores, arguments: [true, false])
    func aServersConsentStaysWithIt(setUp: Bool) {
        let server = "http://pf.example.com:8945"
        let store = AppStorageKeys.store
        store.set(setUp ? server + "/" : "", forKey: AppStorageKeys.pinchflatServerURL)
        CleartextConsent.give(server, defaults: store)
        CleartextConsent.forgetOrigin(server + "/feeds/a.xml", defaults: store)
        #expect(CleartextConsent.mayReach(server, defaults: store) == setUp)
    }

    @Test("signing a server out leaves the consent of its origin to a feed that has its login there, never to the server; without a login the consent goes",
          .ownStores, arguments: ["", "/pinchflat"], [KeychainRead.value("anna\ngeheim"), .unreadable, .missing])
    func aFeedKeepsTheConsentOfItsServer(folder: String, login: KeychainRead) {
        let server = "http://pf.example.com:8945" + folder
        let feed = "http://pf.example.com:8945/own/a.xml"
        let store = AppStorageKeys.store
        store.set(true, forKey: AppStorageKeys.cleartextFeedConsentsSeeded)
        let subs = PodcastSubscriptions.shared, before = subs.shows
        defer { subs._seedForUITest(before) }
        subs._seedForUITest([PodcastShow(id: "feed:consent", title: "A Show", author: nil, artworkURL: nil, description: nil,
                                         feedURL: feed, episodes: [])])
        store.set(server, forKey: AppStorageKeys.pinchflatServerURL)
        CleartextConsent.give(server)
        PodcastFeedAuth.$reading.withValue(FeedAccessUnknownTests.keychain(PodcastIdentity.feedKey(feed), login)) {
            PinchflatClient.disconnect()
        }
        #expect(CleartextConsent.feedLoginMayGo(feed) == (login != .missing), "the consent of the feed after the sign-out")
        if !folder.isEmpty { #expect(!CleartextConsent.isGiven(server), "signing out kept the consent of the server") }
    }

    @Test("a server that moves to another address leaves the consent of its origin to a feed that has its login there; without a login the consent goes",
          .ownStores, arguments: ["", "/pinchflat"], [KeychainRead.value("anna\ngeheim"), .unreadable, .missing])
    func aFeedKeepsTheConsentOfTheServerThatMoves(folder: String, login: KeychainRead) throws {
        let server = "http://pf.example.com:8945" + folder
        let feed = "http://pf.example.com:8945/own/a.xml"
        let next = try #require(URL(string: "https://new.example.com"))
        let store = AppStorageKeys.store
        store.set(true, forKey: AppStorageKeys.cleartextFeedConsentsSeeded)
        let subs = PodcastSubscriptions.shared, before = subs.shows
        defer { subs._seedForUITest(before) }
        subs._seedForUITest([PodcastShow(id: "feed:consent", title: "A Show", author: nil, artworkURL: nil, description: nil,
                                         feedURL: feed, episodes: [])])
        store.set(server, forKey: AppStorageKeys.pinchflatServerURL)
        CleartextConsent.give(server)
        PodcastFeedAuth.$reading.withValue(FeedAccessUnknownTests.keychain(PodcastIdentity.feedKey(feed), login)) {
            _ = PinchflatClient.setServer(url: next, routeToken: nil, user: nil, password: nil)
        }
        #expect(CleartextConsent.feedLoginMayGo(feed) == (login != .missing), "the consent of the feed after the move")
        if !folder.isEmpty { #expect(!CleartextConsent.isGiven(server), "the move kept the consent of the server") }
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

    // MARK: - The doors

    @Test("before the step the gate reads when the entry of the login was made: stored before the build it goes, stored after it asks",
          .ownStores, arguments: [(60.0, true), (-60, false)])
    func theStartAndTheEntryAreRead(startsAfter seconds: Double, goes: Bool) throws {
        let own = AppStorageKeys.store
        own.set(false, forKey: AppStorageKeys.podcastICloudSync)
        let feed = try #require(URL(string: "http://pf.example.com:8945/a.xml"))
        let stream = try #require(URL(string: "http://pf2.example.com:8945/a.xml"))
        for address in [feed, stream] {
            try #require(PodcastFeedAuth.set(feedKey: PodcastIdentity.feedKey(address.absoluteString), user: "anna", password: "geheim"))
        }
        CleartextConsent.noteBuildStart(Date().addingTimeInterval(seconds))
        #expect(PodcastFeedAuth.loginMayGo(.present(user: "anna", password: "geheim"), to: feed) == goes, "the fetch")
        #expect(PodcastFeedAuth.loginMayGo(headers: ["Authorization": "Basic YQ=="], to: stream) == goes, "the stream")
    }

    /// The server is the person's own, so its feed keeps http and is not
    /// raised to https; its host answers to no name, so nothing leaves the
    /// device even when the fetch does not wait.
    @Test("the fetch waits for the consent, the stream and the download carry the login only where it may go", .ownStores)
    func theDoorsAsk() async throws {
        let own = AppStorageKeys.store
        own.set(true, forKey: AppStorageKeys.cleartextFeedConsentsSeeded)
        own.set("http://pf.example.com:8945", forKey: AppStorageKeys.pinchflatServerURL)
        let feed = try #require(URL(string: "http://pf.example.com:8945/feeds/a.xml"))
        let audio = try #require(URL(string: "http://pf.example.com:8945/audio/1.mp3"))
        let key = PodcastIdentity.feedKey(feed.absoluteString)
        try #require(PodcastFeedAuth.set(feedKey: key, user: "anna", password: "geheim"))
        let outcome = await PodcastSubscriptions.fetchOutcome(feedURL: feed, patience: .bulk)
        guard case .awaitsConsent = outcome else {
            Issue.record("the feed was asked without the consent: \(outcome)")
            return
        }
        #expect(PodcastFeedAuth.streamHeaders(forItemId: "rss:\(key):1", feed: feed, to: audio) == [:],
                "a stream or a download carries the login without the consent")
        CleartextConsent.giveOrigin(feed.absoluteString)
        #expect(PodcastFeedAuth.streamHeaders(forItemId: "rss:\(key):1", feed: feed, to: audio)?["Authorization"] != nil)
    }
}
#endif
