// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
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
        init(_ feeds: [String]) { self.feeds = feeds }
        func subscriptions() async throws -> [String] { feeds }
        func uploadSubscriptions(add: [String], remove: [String]) async throws {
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
}
#endif
