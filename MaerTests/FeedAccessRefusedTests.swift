// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Three paid feeds did not follow on a new device (403).
/// A changed token travelled on as the old statement, after the Mär Sync
/// sign-in nobody tried again, and the list offered for a pure
/// token address „Anmelden“.
struct FeedAccessRefusedTests {
    private func show(_ token: String, episodes: Int) -> PodcastShow {
        let url = "https://premium-feed.zeit.de/sgh/rss-podcatcher?freebie=\(token)"
        let key = PodcastIdentity.feedKey(url)
        return PodcastShow(id: "feed:\(key)", title: "Servus. Grüezi. Hallo.", author: nil,
                           artworkURL: nil, description: nil, feedURL: url,
                           episodes: (0..<episodes).map { i in
                               PodcastEpisode(guid: "rss:\(key):ep\(i)", title: "E\(i)",
                                              audioURL: "https://cdn.zeit.de/ep\(i).mp3",
                                              pubDate: Double(1000 + i), duration: 60)
                           })
    }

    @Test("A token change names the old and the new address, so the old one does not travel on")
    func aRetiredTwinIsNamed() {
        var retired: [(String, String)] = []
        let (result, _) = PodcastIdentity.migrate([show("OLDTOKEN", episodes: 3), show("NEWTOKEN", episodes: 40)],
                                                       moveProgress: { _, _ in },
                                                       retired: { retired.append(($0, $1)) })
        #expect(result.count == 1)
        #expect(retired.count == 1)
        #expect(retired.first?.0.contains("OLDTOKEN") == true, "the loser is the old token")
        #expect(retired.first?.1.contains("NEWTOKEN") == true, "the survivor carries the current token")
        // The other order: the fuller entry comes first.
        var again: [(String, String)] = []
        _ = PodcastIdentity.migrate([show("NEWTOKEN", episodes: 40), show("OLDTOKEN", episodes: 3)],
                                         moveProgress: { _, _ in }, retired: { again.append(($0, $1)) })
        #expect(again.first?.0.contains("OLDTOKEN") == true && again.first?.1.contains("NEWTOKEN") == true)
        // No twin, nothing retired.
        var none = 0
        _ = PodcastIdentity.migrate([show("ONLY", episodes: 3)], moveProgress: { _, _ in }, retired: { _, _ in none += 1 })
        #expect(none == 0)
    }

    @Test("The store tells the account: old address unsubscribed, new one subscribed")
    @MainActor
    func theLoadTellsTheAccount() async throws {
        let own = OwnDefaults(), folder = try OwnFolder()
        defer { own.remove(); folder.remove() }
        let old = show("OLDTOKEN", episodes: 3), new = show("NEWTOKEN", episodes: 40)
        let database = folder.database()
        try await PodcastRowStore(connection: try database.connection()).replaceAll([old, new])
        let subs = PodcastSubscriptions(fileURL: folder.file("podcast_subscriptions.json"), database: database,
                                        defaults: own.defaults, isTheApp: false)
        var told: [String: Bool] = [:]
        subs.notesSubscription = { told[$0] = $1 }
        await subs.ensureLoaded()
        await subs.awaitPendingWrites()
        #expect(subs.shows.map(\.feedURL) == [new.feedURL], "the precondition: the two are twins")
        await eventually("the account hears of both addresses") { told.count == 2 }
        #expect(told == [old.feedURL: false, new.feedURL: true])
    }

    @Test("A 401/403 on a token address without credentials means access refused, never needs a sign-in")
    func theReading() {
        typealias R = FeedAdoptionPending.Reason
        #expect(R.from(meaning: StatusMeaning.from(status: 403), tokenAddress: true, hasCredentials: false) == .accessRefused)
        #expect(R.from(meaning: StatusMeaning.from(status: 401), tokenAddress: true, hasCredentials: false) == .accessRefused)
        #expect(R.from(meaning: StatusMeaning.from(status: 403), tokenAddress: true, hasCredentials: true) == .signIn, "a login exists: sign in")
        #expect(R.from(meaning: StatusMeaning.from(status: 403), tokenAddress: false, hasCredentials: false) == .signIn)
        #expect(R.from(meaning: StatusMeaning.from(status: 404), tokenAddress: true, hasCredentials: false) == .notFound)
        #expect(R.from(meaning: StatusMeaning.from(status: 500), tokenAddress: true, hasCredentials: false) == .server)
        let phrase = FeedAdoptionPending.phrase(.accessRefused, status: 403)
        #expect(phrase != FeedAdoptionPending.phrase(.signIn, status: 403))
        #expect(PodcastFeedAddress.isTokenFeedURL("https://premium-feed.zeit.de/sgh/rss-podcatcher?freebie=abc"),
                "the ZEIT class is a token address, or the case measures nothing")
    }

    @Test("When access arrives, exactly every refused feed gets a new attempt")
    func whoIsRetried() {
        typealias E = FeedAdoptionPending.Entry
        let pending: [String: E] = [
            "a": E(feedURL: "https://x/a", reason: .signIn),
            "b": E(feedURL: "https://x/b?freebie=t", reason: .accessRefused),
            "c": E(feedURL: "https://x/c", reason: .notFound),
            "d": E(feedURL: "https://x/d", reason: .dismissed),
            "e": E(feedURL: "https://x/e", reason: .timeout),
        ]
        #expect(FeedAdoptionPending.retryOnNewAccess(pending) == ["a", "b"])
    }

    /// What the observer saw. Unchecked because the post comes synchronously
    /// on the thread of the case, which alone reads it after.
    nonisolated private final class Seen: @unchecked Sendable { var occasions: [String] = [] }

    @Test("a Mär Sync sign-in reports that access arrived", .ownStores)
    @MainActor
    func aSignInReportsTheAccess() throws {
        let seen = Seen()
        let observer = NotificationCenter.default.addObserver(forName: FeedAdoptionPending.accessArrived, object: nil,
                                                              queue: nil) { note in
            seen.occasions.append(note.userInfo?["by"] as? String ?? "-")
        }
        defer {
            NotificationCenter.default.removeObserver(observer)
            // Not under the stores of this case: there it is signed in, and
            // the session would stay so for every case after it.
            MaerSyncSignOutReadBackTests.sessionReadsTheAppAgain()
        }
        let base = try #require(URL(string: "https://sync.example.test"))
        try #require(MaerSyncSignIn.store(MaerSyncAccess(baseURL: base, token: "probe-token"), owner: "probe"))
        #expect(seen.occasions.contains("maer-sync sign-in"), "the feeds that wait for a sign-in hear nothing")
    }

    @Test("when access arrives the store asks the refused feeds once more, and only them", .ownStores)
    @MainActor
    func theStoreTriesTheRefusedAgain() async throws {
        let refused = "https://x.example/refused.xml", gone = "https://x.example/gone.xml"
        let own = AppStorageKeys.store
        FeedAdoptionPending.mark(feedKey: PodcastIdentity.feedKey(refused), feedURL: refused, reason: .signIn, defaults: own)
        FeedAdoptionPending.mark(feedKey: PodcastIdentity.feedKey(gone), feedURL: gone, reason: .notFound, defaults: own)
        let folder = try OwnFolder()
        defer { folder.remove() }
        let subs = PodcastSubscriptions(fileURL: folder.file("podcast_subscriptions.json"), database: folder.database(),
                                        defaults: own, isTheApp: false)
        subs.serverShowsRead = { true }
        subs.serverShowsWhole = { true }
        await subs.ensureLoaded()
        var asked: [String] = []
        subs._testFeedFetcher = { url in
            asked.append(url.absoluteString)
            return .show(OwnSubscriptions.show(url, title: "Arrived"))
        }
        subs.retryAfterAccess(by: "witness")
        await eventually("the refused feed is followed") { subs.feedsNotFollowed[PodcastIdentity.feedKey(refused)] == nil }
        #expect(asked == [refused])
        #expect(subs.shows.map(\.feedURL) == [refused])
        #expect(subs.feedsNotFollowed.keys.sorted() == [PodcastIdentity.feedKey(gone)])
    }

    @Test("The measurement line never carries the token, and the same feed has the same key on both devices")
    func theMeasuringLine() {
        let upper = "https://premium-feed.zeit.de/sgh/rss-podcatcher?freebie=AbC123SecretToken"
        let lower = "https://premium-feed.zeit.de/sgh/rss-podcatcher?freebie=abc123secrettoken"
        let a = PodcastIdentity.addressLine(upper)
        let b = PodcastIdentity.addressLine(lower)
        #expect(!a.contains("AbC123SecretToken") && !a.lowercased().contains("secret") && !a.contains("freebie"))
        #expect(a.contains("capitals=true") && b.contains("capitals=false"))
        func part(_ line: String, _ name: String) -> Substring? {
            line.split(separator: " ").first { $0.hasPrefix(name + "=") }
        }
        #expect(part(a, "key") == part(b, "key"), "the same feed key on both devices")
        #expect(part(a, "addr") != part(b, "addr"), "a different address shows as a different hash")
    }
}
#endif
