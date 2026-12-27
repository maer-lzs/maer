// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// How a line of the log names a title and an address: an episode without a guid is named
/// by its audio address, which can carry the access of a private feed.
@MainActor
struct LogIdTests {
    private static let secret = "invented7"

    /// Ids with an address, or with access written without one. What stands
    /// before the address stays, so the line still says whose id it is.
    nonisolated static let hidden: [(id: String, stays: String)] = [
        ("rss:k1:https://cdn.example/e1.mp3?token=invented7", "rss:k1:h:"),
        ("rss:k1:https://cdn.example/private/invented7/e1.mp3", "rss:k1:h:"),
        ("rss:k1:https://name:invented7@cdn.example/e1.mp3", "rss:k1:h:"),
        ("rss:k1:HTTPS://cdn.example/e1.mp3?access_token=invented7", "rss:k1:h:"),
        ("rss:k1:name:invented7@cdn.example/e1.mp3", "rss:k1:h:"),
        ("rss:k1:cdn.example/e1.mp3?token=invented7", "rss:k1:h:"),
        // Access under no known name: an address is hidden for being one.
        ("rss:k1:https://cdn.example/e1.mp3?verify=invented7", "rss:k1:h:"),
        ("playbackRate.rss:k1:https://cdn.example/e1.mp3?token=invented7", "playbackRate.rss:k1:h:"),
        ("abspod:show:https://cdn.example/e1.mp3?token=invented7", "abspod:show:h:"),
        ("https://cdn.example/e1.mp3?token=invented7", "h:"),
        // The key of a server's headers is the server's address.
        ("serverHeaders|https://cdn.example/invented7/e1.mp3", "serverHeaders|h:"),
    ]

    @Test("an address in an id goes to the log as its hash, whatever stands before it", arguments: hidden)
    func anAddressIsHashed(id: String, stays: String) {
        let logged = LogId.of(id)
        #expect(!logged.contains(Self.secret), "\(logged)")
        #expect(!logged.contains("cdn.example"), "\(logged)")
        #expect(logged.hasPrefix(stays) && logged.count > stays.count, "\(logged)")
        #expect(logged == LogId.of(id), "two lines of one title do not name the same id")
        #expect(logged != LogId.of(id.replacingOccurrences(of: "e1.mp3", with: "e2.mp3")), "two titles read as one")
    }

    @Test("an episode has one hash in the log and in a text handed on")
    func theHashIsTheOneOfTheApp() {
        let id = "rss:k1:https://cdn.example/e1.mp3?token=\(Self.secret)"
        #expect(LogId.of(id) == OutwardEpisodeId.withoutAddress(id))
    }

    @Test("an id without an address stays readable, sign for sign",
          arguments: ["li_4f2a", "rss:k1:urn:uuid:1b2c", "rss:k1:Episode without a guid", "abspod:show:episode", "sub:song:7",
                      "jf:book:9", "gut:1342", "radio:rb:96062a7b", "routine:newest:k1", "local:Books/Part 1.mp3",
                      "playbackRate.li_4f2a", "serverURL", "feedAuth.k1", "feed:k1", "-", ""])
    func aPlainIdStays(id: String) {
        #expect(LogId.of(id) == id)
    }

    // MARK: - An address

    /// Addresses with a secret wherever one can stand, and what the log says
    /// before the hash.
    nonisolated static let addresses: [(raw: String, logged: String)] = [
        ("https://feeds.example/a.xml", "https://feeds.example"),
        ("http://nas.local:13378/feed", "http://nas.local:13378"),
        ("https://feeds.example/user@2x.xml", "https://feeds.example"),
        ("https://[::1]:8080/a.xml", "https://[::1]:8080"),
        // The path goes whole, also where no word says access.
        ("https://feeds.example/rss/invented7.xml", "https://feeds.example"),
        ("https://feeds.example/a.xml;code=invented7", "https://feeds.example"),
        ("https://feeds.example/private/invented7/a.xml", "https://feeds.example"),
        // So does the query, under any name.
        ("https://feeds.example/a.xml?verify=invented7", "https://feeds.example"),
        ("https://feeds.example?verify=invented7", "https://feeds.example"),
        ("https://feeds.example#invented7", "https://feeds.example"),
        ("feeds.example/a.xml?verify=invented7", "feeds.example"),
        // And a sign-in, also one that holds the sign that ends a host.
        ("https://name:invented7@feeds.example:81/a.xml", "https://feeds.example:81"),
        ("https://invented7@feeds.example/a.xml", "https://feeds.example"),
        ("https://name:invented7/x@feeds.example/a.xml", "https://"),
        ("https://name:1?invented7@feeds.example/a.xml", "https://"),
        ("", ""),
    ]

    @Test("an address goes to the log as its host and a hash, without path, query and sign-in", arguments: addresses)
    func anAddressIsLoggedWithoutAccess(raw: String, logged: String) {
        #expect(LogAddress.of(raw) == "\(logged)/… addr=\(PodcastIdentity.stableHash(raw).prefix(8))")
        #expect(!LogAddress.of(raw).contains(Self.secret))
    }

    @Test("two feeds of one host stay apart in the log, one feed stays itself")
    func twoFeedsOfOneHostStayApart() {
        let one = "https://feeds.example/rss/one.xml", two = "https://feeds.example/rss/two.xml"
        #expect(LogAddress.of(one) != LogAddress.of(two))
        #expect(LogAddress.of(one) == LogAddress.of(one))
        #expect(PodcastIdentity.addressLine(one).contains(LogAddress.of(one).suffix(13)), "the hash is not the one of the measuring line")
    }

    @Test("the page the person reads shows a feed address with its path and the names of its parameters")
    func thePageShowsMoreThanTheLog() {
        #expect(PodcastIdentity.shownFeedAddress("https://feeds.example/a.xml?show=5") == "https://feeds.example/a.xml?show=••••")
        #expect(PodcastIdentity.shownFeedAddress("https://feeds.example/a.xml?token=x") == "https://feeds.example/a.xml?token=••••")
    }

    // MARK: - The lines themselves

    @Test("the picture of a feed is looked up without the query of its address in the log", .ownStores)
    func theLookupOfAPictureNamesNoQuery() async throws {
        let own = try #require(OwnStores.current), run = UUID().uuidString.lowercased()
        let host = StatusHost(status: 200, body: Data("<rss><channel><title>x</title></channel></rss>".utf8))
        let service = FeedArtworkService(suite: own.suite)
        let feed = "https://\(run).example/a.xml?verify=\(Self.secret)", since = Date()
        _ = await Reachability.$assumed.withValue(true) {
            await service.artworkURL(feedURL: feed, fetch: { await host.answer($0) })
        }
        let fetched = try AppLogLines.rss(since: since, prefix: "FEEDART fetch feed=").filter { $0.contains(run) }
        let ended = try AppLogLines.rss(since: since, prefix: "HOERSPIEL artwork feed=").filter { $0.contains(run) }
        #expect(fetched.count == 1 && ended.count == 1, "the lines: \(fetched) \(ended)")
        #expect((fetched + ended).allSatisfy { !$0.contains(Self.secret) }, "the lines: \(fetched) \(ended)")
    }

    @Test("the headers of a server leave the keychain without the server's address in the log", .ownStores)
    func theDeletedHeadersNameNoAddress() throws {
        let run = UUID().uuidString.lowercased()
        let account = ServerHeaders.account(for: try #require(URL(string: "https://server.example/\(run)")))
        try #require(account.contains(run), "the precondition: the key holds the path")
        let since = Date()
        KeychainStore.delete(forKey: account)
        KeychainStore.delete(forKey: "plain-\(run)")
        let lines = try AppLogLines.library(since: since, prefix: "KEYCHAIN delete key=")
        #expect(lines.contains { $0.contains("key=plain-\(run) ") }, "a plain key cannot be read: \(lines)")
        #expect(lines.contains { $0.contains("key=\(LogId.of(account)) ") }, "the lines: \(lines)")
        #expect(lines.allSatisfy { !$0.contains("server.example/\(run)") }, "the lines: \(lines)")
    }

    @Test("a request that is replaced is named by its routine without an address")
    func aReplacedRequestNamesNoAddress() {
        let standing = ResumeRequest.standing(routineId: "rss:k1:https://cdn.example/e1.mp3?token=\(Self.secret)", pending: false, itemId: nil)
        #expect(standing?.hasPrefix("routine rss:k1:h:") == true && standing?.contains(Self.secret) == false, "\(standing ?? "-")")
    }

    @Test("the choices taken from another device are named without the address in their key, a plain key stays readable")
    func theAdoptedChoicesNameNoAddress() throws {
        let own = OwnDefaults(), run = UUID().uuidString
        defer { own.remove() }
        let plain = AppStorageKeys.playbackRate("li_\(run)")
        let paid = AppStorageKeys.playbackRate("rss:\(run):https://cdn.example/e1.mp3?token=\(Self.secret)")
        let cloud = UserChoiceFakeCloud()
        cloud.storage[UserChoiceCloudSync.blobKey] = [plain: UserChoiceEntry(value: .double(1.25), t: 5_000).plist,
                                                     paid: UserChoiceEntry(value: .double(1.5), t: 5_000).plist]
        let sync = UserChoiceCloudSync(defaults: own.defaults, cloud: cloud, syncEnabled: { true }, now: { 9_000 },
                                       idFormSettled: { true })
        let since = Date()
        sync.reconcile()
        #expect(own.defaults.double(forKey: paid) == 1.5, "the precondition: the speed was taken under its whole key")
        let lines = try AppLogLines.library(since: since, prefix: "CHOICE sync adopted: ").filter { $0.contains(run) }
        #expect(lines.count == 1, "the lines: \(lines)")
        #expect(lines.allSatisfy { !$0.contains(Self.secret) }, "the lines: \(lines)")
        #expect(lines.contains { $0.contains(plain) && $0.contains("playbackRate.rss:\(run):h:") }, "the lines: \(lines)")
    }

    @Test("a speed of an unknown kind is reported without the address in its key")
    func anUnreadableChoiceNamesNoAddress() throws {
        let own = OwnDefaults(), run = UUID().uuidString
        defer { own.remove() }
        let sync = UserChoiceCloudSync(defaults: own.defaults, cloud: UserChoiceFakeCloud(), syncEnabled: { true },
                                       now: { 9_000 }, idFormSettled: { true })
        let since = Date()
        sync.noteScalar(key: AppStorageKeys.playbackRate("rss:\(run):https://cdn.example/e1.mp3?token=\(Self.secret)"),
                        value: Date(timeIntervalSince1970: 0))
        let lines = try AppLogLines.library(since: since, prefix: "CHOICE local value of an unknown kind").filter { $0.contains(run) }
        #expect(lines.count == 1, "the lines: \(lines)")
        #expect(lines.allSatisfy { !$0.contains(Self.secret) }, "the lines: \(lines)")
    }

    @Test("the page a tap in the player opens is logged without the address in the episode's id and without the query of a feed")
    func theTargetOfATapNamesNoAddress() {
        var lines: [String] = []
        let router = PlayerSourceRouter(log: { lines.append($0) })
        router.open(.podcastEpisode(itemId: "rss:k1:https://cdn.example/e1.mp3?token=\(Self.secret)"))
        let feed = "https://feeds.example/a.xml?verify=\(Self.secret)"
        router.open(.podcastShow(feedURL: feed))
        router.open(.podcastEpisode(itemId: "rss:k1:urn:1"))
        #expect(lines.count == 3)
        #expect(lines.dropFirst().first == "PLAYERSOURCE route target=podcastShow \(LogAddress.of(feed)) handler=false")
        #expect(lines.allSatisfy { !$0.contains(Self.secret) })
        #expect(lines.first?.contains(Self.secret) == false, "\(lines)")
        #expect(lines.first?.hasPrefix("PLAYERSOURCE route target=podcastEpisode rss:k1:h:") == true, "\(lines)")
        #expect(lines.last == "PLAYERSOURCE route target=podcastEpisode rss:k1:urn:1 handler=false")
    }

    @Test("a download that does not start names its title: readable without an address, never with it", .ownStores)
    func aFailedDownloadNamesItsTitle() async throws {
        let folder = try OwnFolder(), run = UUID().uuidString
        defer { folder.remove() }
        let manager = DownloadManager(documents: folder.url, database: folder.database())
        await manager.ensureScanned()
        let since = Date()
        await manager.startDownload(itemId: "li_\(run)", kind: .audiobooks, provider: MockProvider())
        await manager.startDownload(itemId: "rss:\(run):https://cdn.example/e1.mp3?token=\(Self.secret)", kind: .podcasts,
                                    provider: MockProvider())
        let lines = try AppLogLines.library(since: since, prefix: "DOWNLOAD detail fetch failed for ").filter { $0.contains(run) }
        #expect(lines.contains { $0.contains("li_\(run)") }, "the id cannot be read: \(lines)")
        #expect(lines.contains { $0.contains("rss:\(run):h:") }, "the id cannot be read: \(lines)")
        #expect(lines.allSatisfy { !$0.contains(Self.secret) }, "the lines: \(lines)")
    }

    @Test("a show named by its own address goes to the log as its host, one with a title by its title", .ownStores,
          arguments: [true, false])
    func aShowWithoutATitleIsLoggedAsItsHost(untitled: Bool) async throws {
        try await OwnPodcastStore.run { subs in
            let run = UUID().uuidString.lowercased()
            let free = "https://free-\(run).example/feed.xml"
            let paid = "https://paid-\(run).example/feed.xml?token=\(Self.secret)"
            subs._testFeedFetcher = { url in
                let address = url.absoluteString
                return .show(PodcastShow(id: PodcastIdentity.feedKey(address), title: untitled ? address : "Show \(address.count) \(run)",
                                         author: nil, artworkURL: nil, description: nil, feedURL: address,
                                         episodes: [PodcastEpisode(guid: "rss:\(address.count)-\(run)", title: "One \(address.count)",
                                                                   audioURL: "https://media.example/\(address.count)-\(run).mp3",
                                                                   pubDate: 1_000, duration: 60)]))
            }
            try #require(await subs.subscribe(urlString: free, notesCloud: false))
            try #require(await subs.subscribe(urlString: paid, notesCloud: false))
            let freeShow = try #require(subs.shows.first { $0.feedURL.contains("free-\(run)") })
            let paidShow = try #require(subs.shows.first { $0.feedURL.contains("paid-\(run)") })
            let title = paidShow.title
            #expect(title.contains(Self.secret) == untitled, "the precondition: \(title)")
            let since = Date()
            subs.replaceFreeWithPremium(PremiumReplacementOffer(freeShowId: freeShow.id, premiumShowId: paidShow.id, showTitle: paidShow.title),
                                        notesCloud: false)
            let lines = try AppLogLines.rss(since: since, prefix: "premium replacement: ").filter { $0.contains(run) }
            #expect(lines.count == 1, "the lines: \(lines)")
            #expect(lines.allSatisfy { !$0.contains(Self.secret) }, "the lines: \(lines)")
            #expect(lines.contains { $0.contains(untitled ? "paid-\(run).example" : title) }, "the lines: \(lines)")
        }
    }
}
#endif
