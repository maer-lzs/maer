// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Combine
import Testing
import Foundation
@testable import Maer

/// What a gpodder round does with an address that carries access: held back
/// on the device, on the server and in the synced state at once, or its
/// absence on one side reads as an unsubscribe and takes the feed from every
/// device. The audio address of an episode is held back on its own.
@MainActor
@Suite(.ownStores)
struct GPodderHeldFeedsTests {
    /// A gpodder server in memory that keeps the order of its list.
    private final class Server: GPodderSubscriptionTransport {
        var feeds: [String]
        var added: [String] = [], removed: [String] = []
        /// What happens while the list, or the upload, is under way.
        var whileListing: () -> Void = {}, whileUploading: () -> Void = {}
        init(_ feeds: [String]) { self.feeds = feeds }
        func subscriptions() async throws -> [String] {
            whileListing()
            return feeds
        }
        func uploadSubscriptions(add: [String], remove: [String]) async throws {
            whileUploading()
            added += add
            removed += remove
            feeds = feeds.filter { !remove.contains($0) } + add.filter { !feeds.contains($0) }
        }
    }

    /// A second device whose app holds nothing back for access in the path
    /// or a sign-in: it compares all it follows with all the server holds.
    private struct OlderDevice {
        var follows: Set<String>
        var synced: Set<String>

        @MainActor
        mutating func round(_ server: Server) async throws {
            let norm = PodcastIdentity.normalizeFeedURL
            let here = Dictionary(uniqueKeysWithValues: follows.map { (norm($0), $0) })
            let there = Dictionary(server.feeds.map { (norm($0), $0) }, uniquingKeysWith: { first, _ in first })
            let merge = GPodderSubscriptionMerge.compute(local: Set(here.keys), server: Set(there.keys), prev: synced)
            try await server.uploadSubscriptions(add: merge.addToServer.compactMap { here[$0] },
                                                 remove: merge.removeFromServer.compactMap { there[$0] })
            follows.subtract(merge.removeLocally.compactMap { here[$0] })
            follows.formUnion(merge.addLocally.compactMap { there[$0] })
            if merge.mayUpdatePrevState {
                synced = Set(here.keys).intersection(there.keys).union(merge.addToServer).union(merge.addLocally)
            }
        }
    }

    private nonisolated static let plain = "https://plain.example/feed.xml"
    private nonisolated static let inPath = "https://feeds.example/podcast/7/private/abc123.rss"
    private nonisolated static let inHostPath = "https://show.supercast.com/feeds/abc123"
    private nonisolated static let inQuery = "https://feeds.example/show.xml?access_token=abc123"
    /// The open address of the feed `inQuery` names with access: both have
    /// one compared address.
    private nonisolated static let open = "https://feeds.example/show.xml"
    private nonisolated static let signIn = "https://anna:word@private.example/feed.xml"

    /// The device's subscriptions, each feed with a title of its own: two
    /// of one title read as the paid and the free form of one show.
    private func subscribe(_ feeds: [String], in subs: PodcastSubscriptions) async throws {
        subs._testFeedFetcher = { url in .show(OwnPodcastStore.show(url.absoluteString, title: "Show \(url.absoluteString)")) }
        for feed in feeds { _ = await subs.subscribe(urlString: feed, notesCloud: false) }
        try #require(Set(subs.shows.map(\.feedURL)) == Set(feeds), "the precondition: the feeds are followed as written")
    }

    private func isSynced(_ feed: String) -> Bool {
        AppStorageKeys.stringArray(AppStorageKeys.gpodderLastSyncedFeeds)?.contains(GPodderVisibleSubscriptions.form(feed)) == true
    }

    /// The synced state as this build writes it.
    private func setSynced(_ feeds: [String]) {
        AppStorageKeys.set(true, for: AppStorageKeys.gpodderUnsubscribesSpent)
        AppStorageKeys.set(feeds.map(GPodderVisibleSubscriptions.form), for: AppStorageKeys.gpodderLastSyncedFeeds)
    }

    /// The synced state as an earlier build left it: the compared addresses
    /// alone, and no round of this build yet.
    private func setSyncedByAnEarlierBuild(_ feeds: [String]) {
        AppStorageKeys.set(feeds.map(PodcastIdentity.normalizeFeedURL), for: AppStorageKeys.gpodderLastSyncedFeeds)
    }

    private func unsubscribe(_ feed: String, in subs: PodcastSubscriptions) throws {
        subs.unsubscribe(id: try #require(subs.shows.first { $0.feedURL == feed }).id, notesCloud: false)
    }

    private func setSwitch(_ on: Bool) { AppStorageKeys.set(on, for: AppStorageKeys.gpodderSyncsPremiumFeeds) }

    // MARK: - The list

    @Test("a private feed synced before it was held back stays everywhere, beside an older app and over the switch turned on and off",
          arguments: [Self.inPath, Self.inHostPath, Self.inQuery, Self.signIn])
    func aSyncedPrivateFeedStays(held: String) async throws {
        try await OwnPodcastStore.run { subs in
            try await subscribe([held, Self.plain], in: subs)
            setSynced([held, Self.plain])
            let server = Server([held, Self.plain])
            var older = OlderDevice(follows: [held, Self.plain], synced: Set([held, Self.plain].map(PodcastIdentity.normalizeFeedURL)))
            let sync = GPodderSync()
            for switchedOn in [false, true, false] {
                setSwitch(switchedOn)
                for round in 1...3 {
                    let report = try await sync.syncSubscriptions(server)
                    try await older.round(server)
                    let at = Comment(rawValue: "round \(round), the switch \(switchedOn)")
                    #expect(report.warning == nil, at)
                    #expect(Set(subs.shows.map(\.feedURL)) == [held, Self.plain], at)
                    #expect(server.feeds == [held, Self.plain], at)
                    #expect(older.follows == [held, Self.plain], at)
                    #expect(isSynced(held), at)
                }
            }
            #expect(server.added.isEmpty && server.removed.isEmpty, "an address was sent: \(server.added) \(server.removed)")
        }
    }

    @Test("with the switch off a private feed goes in neither direction; one an older app drops stays here",
          arguments: [Self.inPath, Self.inHostPath, Self.inQuery, Self.signIn])
    func neitherDirection(held: String) async throws {
        let theirs = held.replacingOccurrences(of: "example", with: "other.example").replacingOccurrences(of: "show.super", with: "their.super")
        try #require(theirs != held)
        try await OwnPodcastStore.run { subs in
            setSwitch(false)
            try await subscribe([held, Self.plain], in: subs)
            setSynced([Self.plain])
            let server = Server([theirs, Self.plain])
            let sync = GPodderSync()
            for _ in 1...3 { _ = try await sync.syncSubscriptions(server) }
            #expect(server.feeds == [theirs, Self.plain], "a private feed was sent or taken from the server")
            #expect(Set(subs.shows.map(\.feedURL)) == [held, Self.plain], "a private feed was taken over")

            // Synced once, and dropped by the older app.
            setSynced([held, Self.plain])
            for _ in 1...3 { _ = try await sync.syncSubscriptions(server) }
            #expect(subs.shows.contains { $0.feedURL == held }, "a drop on the server took a feed this device holds back")
            #expect(server.removed.isEmpty)
        }
    }

    @Test("a sign-in before the host goes with the switch on neither")
    func aSignInNeverGoes() async throws {
        try await OwnPodcastStore.run { subs in
            setSwitch(true)
            try await subscribe([Self.signIn, Self.inPath, Self.plain], in: subs)
            let server = Server([])
            for _ in 1...2 { _ = try await GPodderSync().syncSubscriptions(server) }
            #expect(Set(server.feeds) == [Self.inPath, Self.plain])
        }
    }

    @Test("a private feed unsubscribed while it is held back leaves the server only once the switch is on")
    func anUnsubscribeWaitsForTheSwitch() async throws {
        try await OwnPodcastStore.run { subs in
            setSwitch(false)
            try await subscribe([Self.inPath, Self.plain], in: subs)
            setSynced([Self.inPath, Self.plain])
            let server = Server([Self.inPath, Self.plain])
            let sync = GPodderSync()
            try unsubscribe(Self.inPath, in: subs)
            for _ in 1...3 { _ = try await sync.syncSubscriptions(server) }
            #expect(server.feeds == [Self.inPath, Self.plain], "a feed held back was taken from the other devices")
            setSwitch(true)
            _ = try await sync.syncSubscriptions(server)
            #expect(server.feeds == [Self.plain])
            #expect(subs.shows.map(\.feedURL) == [Self.plain], "the unsubscribed feed came back")
        }
    }

    @Test("an unsubscribe from before the account takes no private feed from its server when the switch goes on")
    func anOldUnsubscribeTakesNoPrivateFeed() async throws {
        try await OwnPodcastStore.run { subs in
            setSwitch(false)
            try await subscribe([Self.plain], in: subs)
            setSynced([])
            PodcastSubscriptions.recordUserRemovedFeed(PodcastIdentity.normalizeFeedURL(Self.inPath))
            let server = Server([Self.inPath, Self.plain])
            let sync = GPodderSync()
            for _ in 1...2 { _ = try await sync.syncSubscriptions(server) }
            setSwitch(true)
            _ = try await sync.syncSubscriptions(server)
            #expect(server.removed.isEmpty, "the server lost a feed: \(server.removed)")
            #expect(Set(subs.shows.map(\.feedURL)) == [Self.inPath, Self.plain])
        }
    }

    // MARK: - The open and the private address of one feed

    @Test("an open address beside the private one of the same feed is seen, and its unsubscribe leaves the private one", arguments: [true, false])
    func theOpenAddressIsSeen(privateFirst: Bool) async throws {
        let open = Self.open
        try #require(PodcastIdentity.normalizeFeedURL(open) == PodcastIdentity.normalizeFeedURL(Self.inQuery))
        try await OwnPodcastStore.run { subs in
            setSwitch(false)
            try await subscribe([Self.plain], in: subs)
            let server = Server([Self.plain] + (privateFirst ? [Self.inQuery, open] : [open, Self.inQuery]))
            let sync = GPodderSync()
            _ = try await sync.syncSubscriptions(server)
            #expect(Set(subs.shows.map(\.feedURL)) == [Self.plain, open], "the private address hides the open one")
            try unsubscribe(Self.open, in: subs)
            for _ in 1...3 { _ = try await sync.syncSubscriptions(server) }
            #expect(server.feeds == [Self.plain, Self.inQuery], "the private address of another device went with the open one")
            #expect(subs.shows.map(\.feedURL) == [Self.plain])
        }
    }

    @Test("the open address here, the private one on the server: another device drops its private one, and the open one stays here and goes to the server",
          arguments: [false, true])
    func aPrivateDropElsewhereLeavesTheOpenOne(switchedOn: Bool) async throws {
        try await OwnPodcastStore.run { subs in
            setSwitch(switchedOn)
            try await subscribe([Self.open, Self.plain], in: subs)
            let server = Server([Self.inQuery, Self.plain])
            let sync = GPodderSync()
            for _ in 1...2 { _ = try await sync.syncSubscriptions(server) }
            server.feeds.removeAll { $0 == Self.inQuery }
            _ = try await sync.syncSubscriptions(server)
            #expect(Set(subs.shows.map(\.feedURL)) == [Self.open, Self.plain], "the drop of a private address took the open feed here")
            #expect(Set(server.feeds) == [Self.open, Self.plain])
            #expect(server.removed.isEmpty)
        }
    }

    @Test("the open address unsubscribed here leaves the private one of another device on the server, also once the switch is on",
          arguments: [false, true])
    func anOpenUnsubscribeLeavesThePrivateOne(switchedOn: Bool) async throws {
        try await OwnPodcastStore.run { subs in
            setSwitch(switchedOn)
            try await subscribe([Self.open, Self.plain], in: subs)
            let server = Server([Self.inQuery, Self.plain])
            let sync = GPodderSync()
            _ = try await sync.syncSubscriptions(server)
            try unsubscribe(Self.open, in: subs)
            _ = try await sync.syncSubscriptions(server)
            setSwitch(true)
            for _ in 1...3 { _ = try await sync.syncSubscriptions(server) }
            #expect(Set(server.feeds) == [Self.inQuery, Self.plain])
        }
    }

    @Test("the private address unsubscribed here leaves the open one of other devices on the server", arguments: [false, true], [false, true])
    func aPrivateUnsubscribeLeavesTheOpenOne(switchedOn: Bool, privateFirst: Bool) async throws {
        try await OwnPodcastStore.run { subs in
            setSwitch(switchedOn)
            try await subscribe([Self.inQuery, Self.plain], in: subs)
            setSynced([Self.inQuery, Self.plain])
            let server = Server((privateFirst ? [Self.inQuery, Self.open] : [Self.open, Self.inQuery]) + [Self.plain])
            let sync = GPodderSync()
            _ = try await sync.syncSubscriptions(server)
            try unsubscribe(Self.inQuery, in: subs)
            for _ in 1...3 { _ = try await sync.syncSubscriptions(server) }
            #expect(!server.removed.contains(Self.open), "the open address of the other devices was removed")
            #expect(server.feeds.contains(Self.inQuery) == !switchedOn, "held back it stays, compared it goes")
            #expect(Set(server.feeds).isSuperset(of: [Self.open, Self.plain]))
        }
    }

    @Test("a feed whose address turns from the open to the private one here takes the open one from nobody")
    func aChangeOfTheAddressRemovesNothing() async throws {
        try await OwnPodcastStore.run { subs in
            setSwitch(true)
            try await subscribe([Self.open, Self.plain], in: subs)
            setSynced([Self.open, Self.plain])
            let server = Server([Self.open, Self.plain])
            _ = await subs.subscribe(urlString: Self.inQuery, notesCloud: false)
            try #require(Set(subs.shows.map(\.feedURL)) == [Self.inQuery, Self.plain], "the precondition: the address changed here")
            for _ in 1...3 { _ = try await GPodderSync().syncSubscriptions(server) }
            #expect(server.removed.isEmpty, "the server lost \(server.removed)")
            #expect(server.feeds == [Self.open, Self.plain, Self.inQuery])
            #expect(Set(subs.shows.map(\.feedURL)) == [Self.inQuery, Self.plain], "the open address took the place of the private one")
            // The state no longer names the open one: nothing here speaks for it.
            try unsubscribe(Self.inQuery, in: subs)
            for _ in 1...3 { _ = try await GPodderSync().syncSubscriptions(server) }
            #expect(server.feeds == [Self.open, Self.plain], "the open address went with the private one")
        }
    }

    @Test("both addresses of a feed new here: one is followed, and neither leaves the server", arguments: [true, false])
    func bothAddressesNewHere(privateFirst: Bool) async throws {
        let both = privateFirst ? [Self.inQuery, Self.open] : [Self.open, Self.inQuery]
        try await OwnPodcastStore.run { subs in
            setSwitch(true)
            try await subscribe([Self.plain], in: subs)
            let server = Server([Self.plain] + both)
            for _ in 1...4 { _ = try await GPodderSync().syncSubscriptions(server) }
            #expect(server.feeds == [Self.plain] + both)
            #expect(Set(subs.shows.map(\.feedURL)) == [Self.plain, both[0]])
        }
    }

    // MARK: - A state from before the update

    @Test("the first round on the state of an earlier build removes nothing here, and the next one removes again", arguments: [false, true])
    func theFirstRoundRemovesNothingHere(switchedOn: Bool) async throws {
        try await OwnPodcastStore.run { subs in
            setSwitch(switchedOn)
            try await subscribe([Self.open, Self.plain], in: subs)
            // The state held the feed for the private address of another
            // device, which dropped it before the update.
            setSyncedByAnEarlierBuild([Self.open, Self.plain])
            let server = Server([Self.plain])
            let sync = GPodderSync()
            _ = try await sync.syncSubscriptions(server)
            #expect(Set(subs.shows.map(\.feedURL)) == [Self.open, Self.plain], "an entry of unknown kind took a feed here")
            #expect(server.feeds == [Self.plain, Self.open])
            server.feeds.removeAll { $0 == Self.open }
            _ = try await sync.syncSubscriptions(server)
            #expect(subs.shows.map(\.feedURL) == [Self.plain], "the round did not write the state anew")
        }
    }

    @Test("the first round on the state of an earlier build removes nothing from the server", arguments: [false, true], [false, true])
    func theFirstRoundRemovesNothingThere(switchedOn: Bool, isRecorded: Bool) async throws {
        try await OwnPodcastStore.run { subs in
            setSwitch(switchedOn)
            try await subscribe([Self.plain], in: subs)
            // The private address was unsubscribed here before the update.
            setSyncedByAnEarlierBuild([Self.inQuery, Self.plain])
            if isRecorded { PodcastSubscriptions.recordUserRemovedFeed(PodcastIdentity.normalizeFeedURL(Self.inQuery)) }
            let server = Server([Self.open, Self.inQuery, Self.plain])
            for _ in 1...3 { _ = try await GPodderSync().syncSubscriptions(server) }
            #expect(server.removed.isEmpty, "the server lost \(server.removed)")
        }
    }

    // MARK: - A list with only private feeds

    @Test("a list that holds only private feeds is no empty one: the drop of the last open feed arrives; an empty list still changes nothing")
    func onlyPrivateFeedsAreNoEmptyList() async throws {
        try await OwnPodcastStore.run { subs in
            setSwitch(false)
            try await subscribe([Self.inPath, Self.plain], in: subs)
            setSynced([Self.inPath, Self.plain])
            let server = Server([])
            let sync = GPodderSync()
            let empty = try await sync.syncSubscriptions(server)
            #expect(empty.warning != nil && subs.shows.count == 2, "an empty answer was believed")
            server.feeds = [Self.inPath]
            let report = try await sync.syncSubscriptions(server)
            #expect(report.warning == nil, "\(report.warning ?? "")")
            #expect(subs.shows.map(\.feedURL) == [Self.inPath])
            #expect(server.feeds == [Self.inPath])
        }
    }

    // MARK: - The conflict page

    @Test("the conflict page sees the open address and takes only that one from the server", arguments: [true, false])
    func theConflictPageLeavesThePrivateAddress(privateFirst: Bool) async throws {
        let open = Self.open, norm = PodcastIdentity.normalizeFeedURL(open)
        try await OwnPodcastStore.run { _ in
            let page = GPodderSync.conflictSnapshot(serverURLs: privateFirst ? [Self.inQuery, open] : [open, Self.inQuery], localRaw: [:],
                                                    premiumOptIn: false, leftOnServer: [])
            #expect(page.serverRaw == [norm: open], "the page shows \(page.serverRaw.count) feeds")
            let actions = GPodderConflictResolution.resolve(local: [], server: [norm], choices: [norm: .keepLocal])
            var removed: [String] = []
            let said = await GPodderSync().applyConflictResolution(actions, snapshot: page, rest: .runs) { _, remove in removed += remove }
            #expect(said == nil)
            #expect(removed == [open])
        }
    }

    @Test("a conflict decided while a private feed is held back forgets nothing of that feed")
    func aDecidedConflictKeepsTheHeldFeed() async throws {
        try await OwnPodcastStore.run { subs in
            setSwitch(false)
            try await subscribe([Self.inPath, Self.plain], in: subs)
            setSynced([Self.inPath])
            let server = Server([Self.inPath])
            try unsubscribe(Self.inPath, in: subs)
            let visible = GPodderVisibleSubscriptions.current()
            let page = GPodderSync.conflictSnapshot(serverURLs: server.feeds, localRaw: visible.byNorm, local: visible,
                                                    premiumOptIn: false, leftOnServer: [])
            let choices = GPodderConflictResolution.choices(keep: [PodcastIdentity.normalizeFeedURL(Self.plain): false],
                                                            local: page.localNorms, server: page.serverNorms)
            let actions = GPodderConflictResolution.resolve(local: page.localNorms, server: page.serverNorms, choices: choices)
            let sync = GPodderSync()
            let said = await sync.applyConflictResolution(actions, snapshot: page, rest: .runs) { _, _ in }
            #expect(said == nil)
            try #require(subs.shows.isEmpty, "the precondition: the page dropped the other feed here")
            setSwitch(true)
            _ = try await sync.syncSubscriptions(server)
            #expect(subs.shows.isEmpty, "the unsubscribed private feed came back")
        }
    }

    // MARK: - The audio address

    private struct Sent: Decodable {
        let podcast: String
        let episode: String
    }

    private nonisolated static let openAudio = "https://cdn.example/open.mp3?updated=1"
    private nonisolated static let pathAudio = "https://cdn.example/private/abc123/one.mp3"
    private nonisolated static let queryAudio = "https://cdn.example/two.mp3?token=abc123"
    private nonisolated static let signInAudio = "https://anna:word@cdn.example/three.mp3"

    /// An open show whose episodes carry these audio addresses.
    private static func show(_ feed: String, audio: [String]) -> PodcastShow {
        var show = OwnPodcastStore.show(feed)
        show.episodes = audio.enumerated().map { index, address in
            PodcastEpisode(guid: "rss:\(PodcastIdentity.feedKey(feed)):\(index)", title: "Ep \(index)", audioURL: address,
                           pubDate: 1_700_000_000_000 - Double(index), duration: 1800)
        }
        return show
    }

    private static func actions(at server: LoopbackServer) throws -> [Sent] {
        try server.requests.filter { $0.method == "POST" && $0.path.contains("/episodes/") }
            .flatMap { try JSONDecoder().decode([Sent].self, from: $0.body) }
    }

    private static func pushesOfTheOpenOne(at server: LoopbackServer) -> Int {
        server.requests.filter { $0.method == "POST" && String(decoding: $0.body, as: UTF8.self).contains("open.mp3") }.count
    }

    @Test("an open show goes to the server; an action of an episode whose audio address carries access goes only with the switch, one with a sign-in never",
          arguments: [false, true])
    func theRoundHoldsPrivateAudioBack(switchedOn: Bool) async throws {
        let server = try await OwnPodcastStore.gpodder()
        defer { server.stop() }
        OwnPodcastStore.signIn(to: server)
        setSwitch(switchedOn)
        try #require(GPodderSync.followsTheSubscriptions(on: MaerDatabase.restingShelf, quietly: true),
                     "gpodder rests in this host, so no round runs")
        try await OwnPodcastStore.run { subs in
            let audio = [Self.openAudio, Self.pathAudio, Self.queryAudio, Self.signInAudio]
            subs._testFeedFetcher = { _ in .show(Self.show(Self.plain, audio: audio)) }
            let subscribed = await subs.subscribe(urlString: Self.plain, notesCloud: false)
            try #require(subscribed)
            let episodes = try #require(subs.shows.first).episodes
            try #require(episodes.count == audio.count)
            for episode in episodes {
                ListeningStore.store(episode.guid, entry: [100, Date().timeIntervalSince1970 * 1000, 1800], epoch: nil)
            }
            let report = await GPodderSync().reconcile()
            #expect(report.error == nil)
            #expect(report.pushedToServer == 1, "the open show itself no longer goes")
            let sent = try Self.actions(at: server)
            #expect(Set(sent.map(\.episode)) == Set(switchedOn ? [Self.openAudio, Self.pathAudio, Self.queryAudio] : [Self.openAudio]))
            #expect(sent.allSatisfy { $0.podcast == Self.plain })
        }
    }

    @Test("the push while playing holds a private audio address back too",
          arguments: [(false, Self.pathAudio), (false, Self.queryAudio), (false, Self.signInAudio), (true, Self.signInAudio)])
    func thePushHoldsPrivateAudioBack(switchedOn: Bool, held: String) async throws {
        let server = try await OwnPodcastStore.gpodder()
        defer { server.stop() }
        OwnPodcastStore.signIn(to: server)
        setSwitch(switchedOn)
        try #require(GPodderSync.followsTheSubscriptions(on: MaerDatabase.restingShelf, quietly: true),
                     "gpodder rests in this host, so no push goes out")
        try await OwnPodcastStore.run { subs in
            subs._testFeedFetcher = { _ in .show(Self.show(Self.plain, audio: [held, Self.openAudio])) }
            let subscribed = await subs.subscribe(urlString: Self.plain, notesCloud: false)
            try #require(subscribed)
            let episodes = try #require(subs.shows.first).episodes
            let heldId = try #require(episodes.first { $0.audioURL == held }).guid
            let openId = try #require(episodes.first { $0.audioURL == Self.openAudio }).guid
            let sync = GPodderSync()
            // The held one first: once two later pushes arrived, it had its turn.
            sync.notePlayback(itemId: heldId, position: 100, duration: 1800)
            sync.notePlayback(itemId: openId, position: 100, duration: 1800)
            await eventually("the open episode is pushed") { Self.pushesOfTheOpenOne(at: server) == 1 }
            sync.notePlayback(itemId: openId, position: 200, duration: 1800)
            await eventually("the open episode is pushed again") {
                Self.pushesOfTheOpenOne(at: server) == 2
            }
            #expect(try Self.actions(at: server).allSatisfy { $0.episode == Self.openAudio }, "a private audio address left the device")
        }
    }

    /// The sign-in at gpodder is the device's: it stays at a change of the
    /// account, and the round under way was started for the account before.
    @Test("a round of gpodder that meets a change of the account ends: no feed of its list lands with the next account, and the synced state stays")
    func aRoundEndsWithTheAccount() async throws {
        try await OwnPodcastStore.run { subs in
            let feeds = ["https://one.example/feed.xml", "https://two.example/feed.xml", "https://three.example/feed.xml"]
            #expect(subs.follow(owner: "account-a"))
            setSynced([])
            var asked = 0
            subs._testFeedFetcher = { url in
                asked += 1
                if asked == 2 { #expect(subs.follow(owner: "account-b")) }
                return .show(OwnPodcastStore.show(url.absoluteString, title: "Show \(url.absoluteString)"))
            }
            let server = Server(feeds)
            await #expect(throws: SignInLeft.self) { try await GPodderSync().syncSubscriptions(server) }
            #expect(asked == 2, "the round went on for the next account: \(asked)")
            #expect(subs.shows.isEmpty, "the next account follows \(subs.shows.map(\.feedURL))")
            #expect(server.added.isEmpty && server.removed.isEmpty)
            for feed in feeds { #expect(!isSynced(feed), "\(feed) counts as synced") }
        }
    }

    @Test("gpodder rests while the hand-over of the subscriptions is held, though both holdings still name the account before")
    func aHeldHandOverRestsGpodder() async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let shelf = RestingShelf(directory: folder.file("rests"))
        try await OwnPodcastStore.run { subs in
            #expect(subs.follow(owner: "account-a"))
            #expect(GPodderSync.rest(on: shelf, quietly: true) == .runs, "the precondition: gpodder runs")
            subs._testSetLoaded(false)
            #expect(!subs.follow(owner: "account-b", previous: "account-a"), "the precondition: the hand-over is held")
            #expect(GPodderSync.rest(on: shelf, quietly: true) == .restsAfterSwitch)
            subs._testSetLoaded(true)
            #expect(subs.follow(owner: "account-b", previous: "account-a"))
        }
    }

    /// Two accounts at this device: B follows a feed of its own, A holds the
    /// subscriptions and follows the open feed and one the server lacks.
    private func twoAccounts(_ subs: PodcastSubscriptions) async throws {
        #expect(subs.follow(owner: "account-a"))
        #expect(subs.follow(owner: "account-b"))
        try await subscribe([Self.ofB], in: subs)
        #expect(subs.follow(owner: "account-a"))
        try await subscribe([Self.plain, Self.ofA], in: subs)
        setSynced([Self.plain])
    }

    private nonisolated static let ofA = "https://of-a.example/feed.xml"
    private nonisolated static let ofB = "https://of-b.example/feed.xml"
    private nonisolated static let elsewhere = ["https://one.example/feed.xml", "https://two.example/feed.xml"]

    @Test("a change of the account while the server answers ends the round: nothing of B's is compared or sent, nothing of A's comes to B",
          arguments: [false, true])
    func aRoundEndsWhileTheServerAnswers(duringUpload: Bool) async throws {
        try await OwnPodcastStore.run { subs in
            try await twoAccounts(subs)
            let server = Server([Self.plain] + Self.elsewhere)
            let change = { #expect(subs.follow(owner: "account-b")) }
            if duringUpload { server.whileUploading = change } else { server.whileListing = change }
            await #expect(throws: SignInLeft.self) { try await GPodderSync().syncSubscriptions(server) }
            #expect(subs.shows.map(\.feedURL) == [Self.ofB], "the next account follows \(subs.shows.map(\.feedURL))")
            #expect(server.added == (duringUpload ? [Self.ofA] : []), "sent: \(server.added)")
            #expect(server.removed.isEmpty)
            #expect(isSynced(Self.plain) && !isSynced(Self.ofB) && !isSynced(Self.elsewhere[0]), "the state of A's rounds changed")
        }
    }

    enum PageMoment: CaseIterable { case beforeApply, whileSending, whileSubscribing }

    @Test("a conflict loaded under A and decided once the account changed, or while it changes, gives B nothing and says why",
          arguments: PageMoment.allCases)
    func theConflictPageEndsWithTheAccount(at moment: PageMoment) async throws {
        try await OwnPodcastStore.run { subs in
            try await twoAccounts(subs)
            let visible = GPodderVisibleSubscriptions.current()
            let page = GPodderSync.conflictSnapshot(serverURLs: Self.elsewhere, localRaw: visible.byNorm, local: visible,
                                                    premiumOptIn: false, leftOnServer: [])
            let actions = GPodderConflictResolution.resolve(local: page.localNorms, server: page.serverNorms, choices: [:])
            try #require(actions.subscribeLocally.count == 2 && !actions.addToServer.isEmpty, "the precondition: both sides get something")
            let change = { #expect(subs.follow(owner: "account-b")) }
            var asked = 0, sent = 0
            subs._testFeedFetcher = { url in
                asked += 1
                if moment == .whileSubscribing { change() }
                return .show(OwnPodcastStore.show(url.absoluteString, title: "Show \(url.absoluteString)"))
            }
            if moment == .beforeApply { change() }
            let said = await GPodderSync().applyConflictResolution(actions, snapshot: page, rest: .runs) { _, _ in
                sent += 1
                if moment == .whileSending { change() }
            }
            #expect(said == ErrorSentence.of(SignInLeft()))
            #expect(sent == (moment == .beforeApply ? 0 : 1), "A's decision was sent under B")
            #expect(asked == (moment == .whileSubscribing ? 1 : 0), "asked: \(asked)")
            #expect(subs.shows.map(\.feedURL) == [Self.ofB], "the next account follows \(subs.shows.map(\.feedURL))")
            #expect(isSynced(Self.plain) && !isSynced(Self.elsewhere[0]), "the state of A's rounds changed")
        }
    }

    /// Who unsubscribed the feed that A follows on another client since, and
    /// how it came to this device: by hand, or from another device of the
    /// account.
    @Test("an unsubscribe made while gpodder rests says nothing for the account it follows; one that account made goes out, also after the time of another",
          arguments: [false, true], [false, true])
    func anUnsubscribeSpeaksForItsAccount(byA: Bool, fromElsewhere: Bool) async throws {
        try await onAShelf { subs, shelf in
            let feed = Self.elsewhere[0]
            @MainActor func followsAndLeaves() async throws {
                try await subscribe(subs.shows.map(\.feedURL) + [feed], in: subs)
                if fromElsewhere {
                    await subs.adoptCloudSubscriptions(added: [], removed: [PodcastIdentity.feedKey(feed)]).value
                } else {
                    try unsubscribe(feed, in: subs)
                }
                try #require(!subs.shows.contains { $0.feedURL == feed })
            }
            #expect(subs.follow(owner: "account-a"))
            #expect(GPodderSync.rest(on: shelf, quietly: true) == .runs, "the precondition: gpodder follows A")
            try await subscribe([Self.plain], in: subs)
            setSynced([Self.plain])
            if byA { try await followsAndLeaves() }
            #expect(subs.follow(owner: "account-b"))
            #expect(GPodderSync.rest(on: shelf, quietly: true) == .restsAfterSwitch, "the precondition: gpodder rests")
            try await followsAndLeaves()
            #expect(subs.follow(owner: "account-a"))
            #expect(GPodderSync.rest(on: shelf, quietly: true) == .runs, "the precondition: gpodder runs again")

            let server = Server([Self.plain, feed])
            _ = try await GPodderSync().syncSubscriptions(server)
            #expect(server.removed == (byA ? [feed] : []), "removed on every device of A: \(server.removed)")
            #expect(Set(subs.shows.map(\.feedURL)) == (byA ? [Self.plain] : [Self.plain, feed]))
        }
    }

    @Test("an unsubscribe takes no feed from the server at once while nobody can say whose it is: the hand-over is held, or the account gpodder follows does not read",
          arguments: [false, true])
    func anUnsubscribeOfNobodyRemovesNothing(held: Bool) async throws {
        try await onAShelf { subs, shelf in
            let feed = Self.elsewhere[0]
            #expect(subs.follow(owner: "account-a"))
            #expect(GPodderSync.rest(on: shelf, quietly: true) == .runs, "the precondition: gpodder follows A")
            try await subscribe([Self.plain, feed], in: subs)
            setSynced([Self.plain])
            if held {
                subs._testSetLoaded(false)
                #expect(!subs.follow(owner: "account-b", previous: "account-a"), "the precondition: the hand-over is held")
                subs._testSetLoaded(true)
            } else {
                let holding = shelf.directory.appendingPathComponent(GPodderSync.shelfFamily, isDirectory: true).appendingPathComponent("holding.json")
                try Data("not json".utf8).write(to: holding)
                #expect(GPodderSync.rest(on: shelf, quietly: true) == .ownerUnreadable, "the precondition: the account does not read")
            }
            try unsubscribe(feed, in: subs)
            try shelf.setHolding(.init(owner: "account-a"), of: GPodderSync.shelfFamily)
            #expect(subs.follow(owner: "account-a"))
            let server = Server([Self.plain, feed])
            _ = try await GPodderSync().syncSubscriptions(server)
            #expect(server.removed.isEmpty, "removed on every device of A: \(server.removed)")
        }
    }

    @Test("an unsubscribe made for one gpodder account takes nothing from the server of the next", arguments: ["https://other.example", "https://pods.example"])
    func anUnsubscribeStaysWithItsGPodder(next: String) async throws {
        try await onAShelf { subs, _ in
            let feed = Self.elsewhere[0]
            AppStorageKeys.gpodderServerURLValue = "https://pods.example"
            AppStorageKeys.gpodderUsernameValue = "anna"
            try await subscribe([Self.plain, feed], in: subs)
            try unsubscribe(feed, in: subs)
            AppStorageKeys.gpodderServerURLValue = next
            AppStorageKeys.gpodderUsernameValue = "berta"
            setSynced([Self.plain])
            let server = Server([Self.plain, feed])
            _ = try await GPodderSync().syncSubscriptions(server)
            #expect(server.removed.isEmpty, "removed on every device of the next account: \(server.removed)")
        }
    }

    @Test("the list of an earlier build names no account: none of it goes out, and an unsubscribe made since does")
    func aNamelessUnsubscribeGoesToNobody() async throws {
        try await onAShelf { subs, _ in
            let since = Self.elsewhere[1]
            try await subscribe([Self.plain, since], in: subs)
            setSynced([Self.plain])
            AppStorageKeys.set([GPodderVisibleSubscriptions.form(Self.elsewhere[0])], for: AppStorageKeys.gpodderUserRemovedFeeds)
            try unsubscribe(since, in: subs)
            let server = Server([Self.plain] + Self.elsewhere)
            _ = try await GPodderSync().syncSubscriptions(server)
            #expect(server.removed == [since], "removed on every device: \(server.removed)")
            #expect(AppStorageKeys.stringArray(AppStorageKeys.gpodderUserRemovedFeeds) == [GPodderVisibleSubscriptions.form(Self.elsewhere[0])],
                    "the list of the earlier build is gone")
        }
    }

    @Test("an unsubscribe waits for its gpodder account while another one unsubscribes the same feed and syncs, and goes out once that account is back")
    func anUnsubscribeWaitsForItsGPodder() async throws {
        try await onAShelf { subs, _ in
            let feed = Self.elsewhere[0]
            try await subscribe([Self.plain], in: subs)
            setSynced([Self.plain])
            AppStorageKeys.gpodderServerURLValue = "https://pods.example"
            for name in ["anna", "berta"] {
                AppStorageKeys.gpodderUsernameValue = name
                PodcastSubscriptions.recordUserRemovedFeed(GPodderVisibleSubscriptions.form(feed))
            }
            let ofBerta = Server([Self.plain, feed])
            _ = try await GPodderSync().syncSubscriptions(ofBerta)
            #expect(ofBerta.removed == [feed], "the precondition: the second account's unsubscribe went out")
            AppStorageKeys.gpodderUsernameValue = "anna"
            let ofAnna = Server([Self.plain, feed])
            _ = try await GPodderSync().syncSubscriptions(ofAnna)
            #expect(ofAnna.removed == [feed], "the unsubscribe of the account before was lost")
        }
    }

    @Test("an unsubscribe made with no gpodder set up does not wait for ever")
    func anUnsubscribeForNoGPodderLeaves() async throws {
        try await onAShelf { subs, _ in
            let feed = Self.elsewhere[0]
            try await subscribe([Self.plain, feed], in: subs)
            try unsubscribe(feed, in: subs)
            setSynced([Self.plain])
            AppStorageKeys.gpodderServerURLValue = "https://pods.example"
            AppStorageKeys.gpodderUsernameValue = "anna"
            let server = Server([Self.plain, feed])
            _ = try await GPodderSync().syncSubscriptions(server)
            #expect(server.removed.isEmpty, "removed: \(server.removed)")
            #expect(GPodderUnsubscribe.waiting(in: AppStorageKeys.store).isEmpty)
        }
    }

    /// Subscriptions of the case's own, with the shelf they rest on: the
    /// case asks there which account gpodder follows.
    private func onAShelf(_ body: (PodcastSubscriptions, RestingShelf) async throws -> Void) async throws {
        let folder = try OwnFolder()
        defer { folder.remove() }
        let database = folder.database()
        let shelf = try #require(database.restingShelf)
        let subs = PodcastSubscriptions(fileURL: folder.file("podcast_subscriptions.json"), database: database,
                                        defaults: AppStorageKeys.store, isTheApp: false)
        await subs.ensureLoaded()
        subs.serverShows = { [] }
        subs.serverShowsRead = { true }
        subs.serverShowsWhole = { true }
        subs.readServerShows = {}
        try await OwnSubscriptionStore.$current.withValue(subs) { try await body(subs, shelf) }
        await subs.awaitPendingWrites()
    }

    // MARK: - The stands

    /// The runner of the stands for the account `now` answers.
    private func stands(on shelf: RestingShelf, for now: @escaping () -> String?) -> PodcastCloudSync {
        PodcastCloudSync(carrier: StandCarrierTests.RecordingCarrier(), defaults: AppStorageKeys.store,
                         identity: now, shelf: shelf, standsMarked: { _ in false })
    }

    @Test("back at the account gpodder follows, with the stands still those of the account between: gpodder rests and is not gone on with, until the stands followed too")
    func heldStandsRestGPodder() async throws {
        try await onAShelf { subs, shelf in
            var account = "account-a"
            let stands = self.stands(on: shelf) { account }
            @MainActor func change(to next: String) {
                account = next
                stands.followOwner(previous: nil)
                #expect(subs.follow(owner: next), "the precondition: the subscriptions follow \(next)")
            }
            @MainActor func rest() -> GPodderRest { GPodderSync.rest(on: shelf, quietly: true, account: account, stands: stands) }
            let guid = OwnPodcastStore.show(Self.plain).episodes[0].guid
            change(to: "account-a")
            ListeningStore.store(guid, entry: [100, 1_000, 1800], epoch: nil)
            #expect(rest() == .runs, "the precondition: gpodder follows A")
            change(to: "account-b")
            #expect(rest() == .restsAfterSwitch)
            ListeningStore.store(guid, entry: [200, 2_000, 1800], epoch: nil)

            let ofA = shelf.directory.appendingPathComponent(PodcastCloudSync.shelfFamily, isDirectory: true).appendingPathComponent("account-a.json")
            let whole = try Data(contentsOf: ofA)
            try Data("not json".utf8).write(to: ofA)
            change(to: "account-a")
            try #require(ListeningStore.backup(guid) == [200, 2_000, 1800], "the precondition: the stands are still B's")
            #expect(rest() == .restsAfterSwitch, "gpodder runs for A over B's stands")
            #expect(GPodderSync().continueWithThisAccount(serverURLs: [], shelf: shelf, account: account, stands: stands) != nil,
                    "gpodder went on over B's stands")

            try whole.write(to: ofA)
            #expect(GPodderSync.takeUpHandOver(account: account, stands: stands), "the held hand-over was not tried again")
            #expect(ListeningStore.backup(guid) == [100, 1_000, 1800])
            #expect(rest() == .runs)
        }
    }

    @Test("a hand-over of the subscriptions held before the app ended still rests gpodder at the next start, and is taken up there")
    func aHoldOutlivesTheStart() async throws {
        try await onAShelf { subs, shelf in
            try await subscribe([Self.plain], in: subs)
            #expect(subs.follow(owner: "account-a"))
            #expect(GPodderSync.rest(on: shelf, quietly: true) == .runs, "the precondition: gpodder follows A")
            // Started again under B: nobody asked for the hand-over yet.
            let stands = self.stands(on: shelf) { "account-b" }
            stands.followOwner(previous: "account-b")
            #expect(GPodderSync.rest(on: shelf, quietly: true, account: "account-b", stands: stands) == .restsAfterSwitch,
                    "gpodder runs with A's subscriptions under B")
            #expect(GPodderSync.takeUpHandOver(account: "account-b", stands: stands))
            #expect(subs.shows.isEmpty, "A's subscriptions stand under B")
        }
    }

    @Test("the stands change hands while a round waits for the subscriptions: no action of the server lands in the next account's stand, and that stand goes to nobody")
    func aRoundEndsWithTheStands() async throws {
        let own = AppStorageKeys.storeOfThisTask
        let guid = OwnPodcastStore.show(Self.plain).episodes[0].guid
        let later = Date().timeIntervalSince1970 * 1000 - 60_000
        let action = #"{"podcast":"\#(Self.plain)","episode":"\#(Self.plain).mp3","action":"play","timestamp":"2099-01-01T00:00:00","position":700,"total":1800}"#
        let server = try await LoopbackServer.start { request in
            if request.path.contains("/subscriptions/") {
                ListeningStore.replaceForNewOwner(with: nil, where: { _ in true }, in: own())
                ListeningStore.store(guid, entry: [100, later, 1800], epoch: nil, in: own())
                return .answer(.json(#"["\#(Self.plain)"]"#))
            }
            guard request.path.contains("/episodes/") else { return .answer(.json("[]")) }
            return .answer(.json(request.method == "GET" ? #"{"actions":[\#(action)],"timestamp":7}"# : #"{"timestamp":7}"#))
        }
        defer { server.stop() }
        OwnPodcastStore.signIn(to: server)
        try #require(GPodderSync.followsTheSubscriptions(on: MaerDatabase.restingShelf, quietly: true),
                     "gpodder rests in this host, so no round runs")
        try await OwnPodcastStore.run { subs in
            try await subscribe([Self.plain], in: subs)
            setSynced([Self.plain])
            _ = await GPodderSync().reconcile()
            #expect(server.requests.contains { $0.path.contains("/subscriptions/") }, "the precondition: the round asked for the subscriptions")
            #expect(ListeningStore.backup(guid) == [100, later, 1800], "the server's action of A landed in B's stand")
            #expect(try Self.actions(at: server).isEmpty, "B's stand went to A's gpodder")
        }
    }

    @Test("disconnected once the actions of the server were taken in, with nothing left to send: the report of the round is stored for nobody")
    func aRoundWithNothingToSendEndsToo() async throws {
        let action = #"{"podcast":"\#(Self.plain)","episode":"\#(Self.pathAudio)","action":"play","timestamp":"2099-01-01T00:00:00","position":700,"total":1800}"#
        let server = try await LoopbackServer.start { request in
            if request.path.contains("/subscriptions/") { return .answer(.json(#"["\#(Self.plain)"]"#)) }
            guard request.path.contains("/episodes/") else { return .answer(.json("[]")) }
            return .answer(.json(request.method == "GET" ? #"{"actions":[\#(action)],"timestamp":7}"# : #"{"timestamp":7}"#))
        }
        defer { server.stop() }
        OwnPodcastStore.signIn(to: server)
        // The app's own runner of the stands stays out of the case, and the
        // private audio address leaves nothing to send.
        AppStorageKeys.set(false, for: AppStorageKeys.podcastICloudSync)
        setSwitch(false)
        try #require(GPodderSync.followsTheSubscriptions(on: MaerDatabase.restingShelf, quietly: true),
                     "gpodder rests in this host, so no round runs")
        try await OwnPodcastStore.run { subs in
            subs._testFeedFetcher = { _ in .show(Self.show(Self.plain, audio: [Self.pathAudio])) }
            let subscribed = await subs.subscribe(urlString: Self.plain, notesCloud: false)
            try #require(subscribed)
            let guid = try #require(subs.shows.first?.episodes.first?.guid)
            setSynced([Self.plain])
            let sync = GPodderSync()
            var left = false
            // Said in the round's own step, after its last question of the pull.
            let hearing = PodcastProgressStore.shared.objectWillChange.sink { _ in
                if !left, ListeningStore.backup(guid)?.first == 700 {
                    left = true
                    sync.disconnect(shelf: nil)
                }
            }
            defer { hearing.cancel() }
            let report = await sync.reconcile()
            try #require(left, "the precondition: the action was taken in, and the person disconnected")
            #expect(try Self.actions(at: server).isEmpty, "the precondition: nothing was sent")
            #expect(report == GPodderSync.Report())
            #expect(sync.storedReport == nil && GPodderSync.StoredReport.load() == nil, "the report of the account that was left stands again")
        }
    }

    @Test("another gpodder account signed in while the sign-in of a round is under way: the device is registered for neither by that round")
    func aLateSignInRegistersNoDevice() async throws {
        let gate = DispatchSemaphore(value: 0)
        let server = try await LoopbackServer.start { _ in
            gate.wait()
            gate.signal()
            return .answer(.json("[]"))
        }
        defer { server.stop() }
        OwnPodcastStore.signIn(to: server)
        try #require(GPodderSync.followsTheSubscriptions(on: MaerDatabase.restingShelf, quietly: true),
                     "gpodder rests in this host, so no round runs")
        try await OwnPodcastStore.run { _ in
            let sync = GPodderSync()
            async let round = sync.reconcile()
            await eventually("the round asks for its sign-in") { !server.requests.isEmpty }
            _ = GPodderSync.forgetAccessOnSwitch(to: AppStorageKeys.gpodderServerURLValue, user: "berta", typed: "gp-value-8")
            AppStorageKeys.gpodderUsernameValue = "berta"
            AppStorageKeys.setGpodderPassword("gp-value-8")
            gate.signal()
            _ = await round
            #expect(!server.requests.contains { $0.path.contains("/devices/") }, "the device was registered at the account before")
            #expect(AppStorageKeys.string(AppStorageKeys.gpodderDeviceRegisteredFor) == nil, "the next account counts as registered")
        }
    }

    @Test("a push asked for before a change of the account does not go out after it")
    func aPushEndsWithTheAccount() async throws {
        let server = try await OwnPodcastStore.gpodder()
        defer { server.stop() }
        OwnPodcastStore.signIn(to: server)
        try #require(GPodderSync.followsTheSubscriptions(on: MaerDatabase.restingShelf, quietly: true),
                     "gpodder rests in this host, so no push goes out")
        try await OwnPodcastStore.run { subs in
            let ofA = "https://cdn.example/of-a.mp3"
            subs._testFeedFetcher = { _ in .show(Self.show(Self.plain, audio: [ofA, Self.openAudio])) }
            let subscribed = await subs.subscribe(urlString: Self.plain, notesCloud: false)
            try #require(subscribed)
            let episodes = try #require(subs.shows.first).episodes
            let before = try #require(episodes.first { $0.audioURL == ofA }).guid
            let after = try #require(episodes.first { $0.audioURL == Self.openAudio }).guid
            let sync = GPodderSync()
            sync.notePlayback(itemId: before, position: 100, duration: 1800)
            ListeningStore.replaceForNewOwner(with: nil, where: { _ in true })
            // Once two later pushes arrived, the one before had its turn.
            for (position, count) in [(100.0, 1), (200.0, 2)] {
                sync.notePlayback(itemId: after, position: position, duration: 1800)
                await eventually("the episode of the next account is pushed") { Self.pushesOfTheOpenOne(at: server) == count }
            }
            #expect(try Self.actions(at: server).allSatisfy { $0.episode == Self.openAudio }, "A's position went out after the change")
        }
    }
}
#endif
