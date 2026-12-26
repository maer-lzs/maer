// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The subscriptions follow the account (a new
/// beginning): at a switch the holder's shows rest on the shelf with their
/// episodes and the feeds waiting for a sign-in, nothing is unsubscribed,
/// and the way back brings every show back as it was. gpodder, whose
/// account is the device's, rests while another account holds them.
@MainActor
struct SubscriptionOwnerTests {
    private static func show(_ name: String, episodes: Int) -> PodcastShow {
        let url = "https://feeds.example/\(name).xml"
        let key = PodcastIdentity.feedKey(url)
        return PodcastShow(id: "feed:\(key)", title: name, author: nil, artworkURL: nil,
                           description: nil, feedURL: url,
                           episodes: (0..<episodes).map {
                               PodcastEpisode(guid: "rss:\(key):\($0)", title: "Folge \($0)",
                                              audioURL: "https://feeds.example/\(name)/\($0).mp3",
                                              pubDate: Double($0 + 1) * 1000, duration: 600)
                           })
    }

    private struct Rig {
        let folder: URL
        let suite: String
        let defaults: UserDefaults
        var database: MaerDatabase { MaerDatabase(path: folder.appendingPathComponent("maer.sqlite").path) }
        func store() async -> PodcastSubscriptions {
            let subs = PodcastSubscriptions(fileURL: folder.appendingPathComponent("podcast_subscriptions.json"),
                                            database: database, defaults: defaults, isTheApp: false)
            await subs.ensureLoaded()
            return subs
        }
        func cleanup() {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private func rig() throws -> Rig {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("subs-owner-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suite = "subs-owner-\(UUID().uuidString)"
        return Rig(folder: folder, suite: suite, defaults: try #require(UserDefaults(suiteName: suite)))
    }

    private func sorted(_ shows: [PodcastShow]) -> [PodcastShow] { shows.sorted { $0.id < $1.id } }

    /// Asks again until the shows are handed over: a round holds while the
    /// unread rows are read off the main actor.
    private func handedOver(_ subs: PodcastSubscriptions, to owner: String) async -> Bool {
        await eventually("the hand-over to \(owner)") { subs.follow(owner: owner) }
    }

    @Test("A's subscriptions rest together with episodes and waiting feeds, B sees none of them, nothing is unsubscribed, the way back brings every show back row for row")
    func theSubscriptionsRestUnderTheirAccount() async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        try await PodcastRowStore(connection: try rig.database.connection())
            .replaceAll([Self.show("moor", episodes: 3), Self.show("hafen", episodes: 2)])
        FeedAdoptionPending.mark(feedKey: "wartet", feedURL: "https://feeds.example/wartet.xml",
                                 reason: .signIn, defaults: rig.defaults)
        let subs = await rig.store()
        #expect(subs.follow(owner: "account-a"), "the first account takes the shows")
        let ofA = sorted(subs.shows)
        let waitingOfA = subs.feedsNotFollowed
        #expect(ofA.count == 2 && waitingOfA.count == 1)

        #expect(subs.follow(owner: "account-b"))
        #expect(subs.shows.isEmpty, "B sees A's shows")
        #expect(subs.feedsNotFollowed.isEmpty, "B would follow A's waiting feeds")
        #expect(subs.subscriptionsForCloud() == [:], "the choice family reads A's shows under B")
        #expect(rig.defaults.object(forKey: AppStorageKeys.gpodderUnsubscribes) == nil,
                "the switch told gpodder of removals")

        #expect(subs.follow(owner: "account-a"))
        #expect(sorted(subs.shows) == ofA, "A's shows did not come back as they were")
        #expect(subs.feedsNotFollowed == waitingOfA)

        // Row for row: a new start on the same rows reads A's shows.
        await subs.awaitPendingWrites()
        #expect(sorted(await rig.store().shows) == ofA)
    }

    @Test("rows that this build does not read rest with A, never stand under B and come back unread on the way back")
    func unreadRowsRestWithTheirAccount() async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        let moor = Self.show("moor", episodes: 2)
        try await PodcastRowStore(connection: try rig.database.connection()).replaceAll([moor])
        // A show of a later form with its episode, and an episode of a later
        // form under a show this build reads.
        let later = Data("a show in a form of a later build".utf8)
        let laterEpisode = Data("an episode in a form of a later build".utf8)
        let connection = try rig.database.connection()
        _ = try await connection.run("INSERT INTO show (id, position, payload) VALUES (?, ?, ?)",
                                     [.text("feed:later"), .integer(9), .blob(later)])
        _ = try await connection.run("INSERT INTO episode (guid, show_id, position, pub_date, payload) VALUES (?, ?, ?, ?, ?)",
                                     [.text("later-1"), .text("feed:later"), .integer(0), .real(1), .blob(laterEpisode)])
        _ = try await connection.run("INSERT INTO episode (guid, show_id, position, pub_date, payload) VALUES (?, ?, ?, ?, ?)",
                                     [.text("later-2"), .text(moor.id), .integer(5), .real(2), .blob(laterEpisode)])
        func undecoded() throws -> PodcastRowStore.RawRows {
            try PodcastRowStore.undecodedNow(reader: try #require(try rig.database.readerNow()))
        }
        let before = try undecoded()
        #expect(before.shows.map(\.id) == ["feed:later"] && before.episodes.map(\.guid) == ["later-1", "later-2"],
                "the precondition: one show and two episodes unread")
        let subs = await rig.store()
        #expect(subs.shows.map(\.title) == ["moor"])
        #expect(subs.follow(owner: "account-a"))
        // The unread rows are read off the main actor: the first round holds,
        // a later one hands over.
        #expect(!subs.follow(owner: "account-b"), "the hand-over read every episode on the main actor")
        let handed = await handedOver(subs, to: "account-b")
        #expect(handed, "the hand-over never came after the read")
        await subs.awaitPendingWrites()
        let shelf = try #require(rig.database.restingShelf)
        let rest = try #require(try shelf.rest(PodcastSubscriptions.Resting.self, of: PodcastSubscriptions.shelfFamily, owner: "account-a"))
        #expect(rest.unread == before, "A's unread rows did not rest with A")
        #expect(try undecoded().isEmpty, "A's unread rows stand under B")
        #expect(subs.shows.isEmpty)

        // After each replacement the unread rows are read again (the memo
        // follows the table, not the intent): a hand-over holds once, a later
        // round goes.
        func handOver(to owner: String) async throws -> Bool {
            let handed = await handedOver(subs, to: owner)
            return handed
        }
        #expect(try await handOver(to: "account-a"))
        await subs.awaitPendingWrites()
        #expect(try undecoded() == before, "A's unread rows did not come back as they were")
        #expect(subs.startIncomplete, "this process takes its rows for whole after rows came back unread")
        #expect(sorted(await rig.store().shows) == [moor], "the way back lost A's show")

        // The rows read before still name the unread episode under moor.
        // Unsubscribed, moor takes it out of the rows (cascade); a switch and
        // the way back must not try to put it back under a show that is gone,
        // or the foreign key fails the whole replacement at every start.
        subs.unsubscribe(id: moor.id, notesCloud: false)
        await subs.awaitPendingWrites()
        #expect(try undecoded().episodes.map(\.guid) == ["later-1"], "the precondition: the cascade took the episode under moor")
        #expect(try await handOver(to: "account-b"))
        await subs.awaitPendingWrites()
        let restAgain = try #require(try shelf.rest(PodcastSubscriptions.Resting.self, of: PodcastSubscriptions.shelfFamily, owner: "account-a"))
        #expect(restAgain.unread?.episodes.map(\.guid) == ["later-1"], "an episode whose show is gone rested with A")
        #expect(try await handOver(to: "account-a"))
        await subs.awaitPendingWrites()
        // The mark lands inside the write, which may have been handed over
        // after the wait began.
        await eventually("the holding settles") {
            // bearable, because an unreadable holding is not the settled one and the expectation below reads it again
            (try? shelf.holding(of: PodcastSubscriptions.shelfFamily)) == .init(owner: "account-a")
        }
        #expect(try shelf.holding(of: PodcastSubscriptions.shelfFamily) == .init(owner: "account-a"),
                "the replacement of the way back did not land")
        #expect(try undecoded().shows.map(\.id) == ["feed:later"] && undecoded().episodes.map(\.guid) == ["later-1"],
                "the unread rows of the way back did not land")
    }

    @Test("an unread episode package inserts only episodes whose show stands")
    func carriedEpisodesNeedTheirShow() {
        let raw = PodcastRowStore.RawRows(
            shows: [.init(id: "feed:raw", position: 0, payload: Data("x".utf8))],
            episodes: [.init(guid: "under-raw", showId: "feed:raw", position: 0, pubDate: 1, payload: Data("y".utf8)),
                       .init(guid: "under-kept", showId: "feed:kept", position: 0, pubDate: 1, payload: Data("y".utf8)),
                       .init(guid: "under-gone", showId: "feed:gone", position: 0, pubDate: 1, payload: Data("y".utf8))])
        let statements = PodcastRowStore.carriedRows(leaving: .init(), coming: raw, keptShows: ["feed:kept"], keptEpisodes: [])
        let inserted = statements.filter { $0.sql.contains("INTO episode") }.compactMap { $0.params.first?.string }
        #expect(inserted == ["under-raw", "under-kept"], "an episode without its show was inserted: \(inserted)")
        #expect(raw.standing(under: ["feed:kept"]).episodes.map(\.guid) == ["under-raw", "under-kept"])
    }

    /// An unfinished replacement of a run before, met at a start whose rows
    /// hold a row this build cannot read: the hand-over asks `replace`
    /// without `current()` before, so the read of the unread rows starts
    /// there. The first round holds and touches nothing; a later one replaces.
    @Test("an interrupted replacement over an unread row holds without touching anything, and replaces afterwards")
    func anUnfinishedReplacementOverAnUnreadRowTouchesNothingFirst() async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        let moor = Self.show("moor", episodes: 1)
        try await PodcastRowStore(connection: try rig.database.connection()).replaceAll([moor])
        _ = try await rig.database.connection().run("INSERT INTO show (id, position, payload) VALUES (?, ?, ?)",
                                                    [.text("feed:later"), .integer(9), .blob(Data("a later form".utf8))])
        let shelf = try #require(rig.database.restingShelf)
        let family = PodcastSubscriptions.shelfFamily
        try shelf.lay(PodcastSubscriptions.Resting(shows: [Self.show("deich", episodes: 1)], waiting: nil),
                      of: family, owner: "account-b")
        try shelf.setHolding(.init(owner: "account-b", replacing: true, from: "account-a", replacement: "open"), of: family)
        let subs = await rig.store()
        #expect(subs.shows.map(\.title) == ["moor"], "the precondition: the rows of before are live")
        #expect(!subs.follow(owner: "account-b"), "the first round did not hold for the unread rows")
        #expect(subs.shows.map(\.title) == ["moor"], "a replacement that threw swapped the shows")
        let handed = await handedOver(subs, to: "account-b")
        #expect(handed, "the replacement never came after the read")
        await subs.awaitPendingWrites()
        #expect(subs.shows.map(\.title) == ["deich"])
        #expect(try PodcastRowStore.undecodedNow(reader: try #require(try rig.database.readerNow())).shows.isEmpty,
                "the unread row stands under the account replaced in")
    }

    /// After a replacement the memo of the unread rows does not say what
    /// should stand: the next question reads the table. A row that appears
    /// there after the hand-over rests with its account at the next one.
    @Test("after a replacement the next question reads the table anew, instead of believing the memo of the intent")
    func theUnreadMemoFollowsTheTableAfterAReplacement() async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        try await PodcastRowStore(connection: try rig.database.connection()).replaceAll([Self.show("moor", episodes: 1)])
        _ = try await rig.database.connection().run("INSERT INTO show (id, position, payload) VALUES (?, ?, ?)",
                                                    [.text("feed:early"), .integer(9), .blob(Data("a later form".utf8))])
        let subs = await rig.store()
        #expect(subs.follow(owner: "account-a"))
        func handOver(to owner: String) async throws -> Bool {
            let handed = await handedOver(subs, to: owner)
            await subs.awaitPendingWrites()
            return handed
        }
        #expect(try await handOver(to: "account-b"), "the precondition: the hand-over to B")
        // A row appears under B after the hand-over, as a write of a later
        // build would leave it.
        _ = try await rig.database.connection().run("INSERT INTO show (id, position, payload) VALUES (?, ?, ?)",
                                                    [.text("feed:late"), .integer(10), .blob(Data("a later form".utf8))])
        #expect(try await handOver(to: "account-a"))
        let shelf = try #require(rig.database.restingShelf)
        let restOfB = try #require(try shelf.rest(PodcastSubscriptions.Resting.self, of: PodcastSubscriptions.shelfFamily, owner: "account-b"))
        #expect(restOfB.unread?.shows.map(\.id) == ["feed:late"], "B's unread row did not rest with B: \(String(describing: restOfB.unread))")
    }

    /// An unsubscribe given while a show stood narrows its own write; a save
    /// queued afterwards that is refused empty speaks as a suspicion and
    /// leaves its note.
    @Test("with the subscriptions a devalued permission covers only its own write")
    func aNarrowedUnsubscribeCoversItsOwnWrite() async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        try await PodcastRowStore(connection: try rig.database.connection())
            .replaceAll([Self.show("moor", episodes: 1), Self.show("deich", episodes: 1)])
        let subs = await rig.store()
        #expect(subs.shows.count == 2, "the precondition: two shows stand")
        let note = rig.folder.appendingPathComponent("podcast_subscriptions.json").appendingPathExtension("wipe-refused.txt")
        subs.unsubscribe(id: try #require(subs.shows.first).id, notesCloud: false)
        subs._seedForUITest([])
        _ = await RowKeepers.awaitAll()
        #expect(subs.lastWipeRefusal == .narrowedPermission, "\(String(describing: subs.lastWipeRefusal))")
        #expect(!FileManager.default.fileExists(atPath: note.path), "the narrowed refusal left a note")
        subs._testSave()
        _ = await RowKeepers.awaitAll()
        #expect(subs.lastWipeRefusal == .suspected, "a later save rode on the narrowing: \(String(describing: subs.lastWipeRefusal))")
        #expect(FileManager.default.fileExists(atPath: note.path), "the suspicion left no note")
    }

    /// Why both filters stand: the database refuses an episode whose show
    /// is not there (`foreign_keys=ON`, `REFERENCES show(id)`), and the whole
    /// transaction with it, so an unfiltered carry would break the
    /// replacement on every start.
    @Test("an episode without its show in apply(also:) throws, and nothing from the same transaction lands")
    func anEpisodeWithoutItsShowBreaksTheTransaction() async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        let rows = try await PodcastRowStore(connection: try rig.database.connection())
        try await rows.replaceAll([Self.show("moor", episodes: 2)])
        let before = try await rows.counts()
        // Told the show is kept, the carry inserts the episode as it stands.
        let orphan = PodcastRowStore.RawRows(shows: [], episodes: [
            .init(guid: "under-gone", showId: "feed:gone", position: 0, pubDate: 1, payload: Data("y".utf8))])
        let carried = PodcastRowStore.carriedRows(leaving: .init(), coming: orphan, keptShows: ["feed:gone"], keptEpisodes: [])
        let fresh = PodcastRowStore.RawRows(shows: [.init(id: "feed:fresh", position: 9, payload: Data("x".utf8))], episodes: [])
        let alongside = PodcastRowStore.carriedRows(leaving: .init(), coming: fresh, keptShows: [], keptEpisodes: [])
        #expect(carried.contains { $0.sql.contains("INTO episode") }, "the precondition: the episode is inserted")
        await #expect(throws: (any Error).self, "an episode without its show was written") {
            try await rows.apply(PodcastRowDiff(), also: alongside + carried)
        }
        #expect(try await rows.counts() == before, "a statement of the broken transaction landed")
    }

    @Test("an open replacement of an earlier run and a third account: B's rest carries no show of A, A's stay with A")
    func aThirdAccountAfterAnOpenReplacement() async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        let family = PodcastSubscriptions.shelfFamily
        // The replacement of a run before never landed: the rows hold A's.
        try await PodcastRowStore(connection: try rig.database.connection()).replaceAll([Self.show("moor", episodes: 2)])
        let shelf = try #require(rig.database.restingShelf)
        let restOfA = PodcastSubscriptions.Resting(shows: [Self.show("moor", episodes: 2)], waiting: nil)
        let restOfB = PodcastSubscriptions.Resting(shows: [Self.show("deich", episodes: 1)], waiting: nil)
        try shelf.lay(restOfA, of: family, owner: "account-a")
        try shelf.lay(restOfB, of: family, owner: "account-b")
        try shelf.setHolding(.init(owner: "account-b", replacing: true, from: "account-a", replacement: "open"), of: family)
        let subs = await rig.store()
        #expect(subs.shows.map(\.title) == ["moor"], "the precondition: A's shows are live")
        #expect(subs.follow(owner: "account-c"))
        #expect(try shelf.rest(PodcastSubscriptions.Resting.self, of: family, owner: "account-b") == restOfB,
                "A's shows were laid as B's")
        #expect(try shelf.rest(PodcastSubscriptions.Resting.self, of: family, owner: "account-a") == restOfA)
        #expect(subs.shows.isEmpty, "C sees a show of another account")
    }

    @Test("the replacement of the subscriptions lands with its mark, only then the holder settles; a restart before it does not replace again what B subscribed to afterwards")
    func theReplacementLandsWithItsMark() async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        let family = PodcastSubscriptions.shelfFamily
        try await PodcastRowStore(connection: try rig.database.connection()).replaceAll([Self.show("moor", episodes: 2)])
        let shelf = try #require(rig.database.restingShelf)
        let subs = await rig.store()
        #expect(subs.follow(owner: "account-a"))
        #expect(subs.follow(owner: "account-b"))
        let name = try #require(try shelf.holding(of: family)?.replacement)
        await subs.awaitPendingWrites()
        #expect(try OwnerMark.stands(family: family, replacement: name, database: rig.database),
                "the rows of the replacement landed without its mark")
        #expect(try shelf.holding(of: family) == .init(owner: "account-b"), "the holding did not settle with the mark")

        // B subscribes; then a restart finds the holding unsettled.
        subs._testFeedFetcher = { _ in .show(Self.show("deich", episodes: 1)) }
        try #require(await subs.subscribe(urlString: "https://feeds.example/deich.xml", notesCloud: false))
        await subs.awaitPendingWrites()
        try shelf.setHolding(.init(owner: "account-b", replacing: true, from: "account-a", replacement: name), of: family)
        let restarted = await rig.store()
        #expect(restarted.follow(owner: "account-b"))
        #expect(restarted.shows.map(\.title) == ["deich"], "a landed replacement was done again over B's subscription")
        #expect(try shelf.holding(of: family) == .init(owner: "account-b"))
    }

    @Test("a switch with sync off and no holder: A's subscriptions and choices rest under A, B sees none of them")
    func aSwitchWithSyncOffAndNoHolder() async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        try await PodcastRowStore(connection: try rig.database.connection()).replaceAll([Self.show("moor", episodes: 2)])
        let subs = await rig.store()
        rig.defaults.set("title", forKey: "librarySortOption")
        let shelf = try #require(rig.database.restingShelf)
        let sync = UserChoiceCloudSync(defaults: rig.defaults, cloud: UserChoiceFakeCloud(), syncEnabled: { false },
                                       identity: { "account-b" }, shelf: shelf, idFormSettled: { true })
        sync.subscriptionsFollow = { subs.follow(owner: $0, previous: $1) }
        sync.sourcesAdopted = {}
        sync.followOwner(previous: "account-a")
        let showsOfA = try shelf.rest(PodcastSubscriptions.Resting.self, of: PodcastSubscriptions.shelfFamily, owner: "account-a")
        let choicesOfA = try shelf.rest(UserChoiceCloudSync.Resting.self, of: "choices", owner: "account-a")
        #expect(showsOfA?.shows.map(\.title) == ["moor"], "A's shows do not rest under A")
        #expect(subs.shows.isEmpty, "B sees A's shows")
        #expect(choicesOfA?.values["librarySortOption"] != nil, "A's choice does not rest under A")
        #expect(rig.defaults.object(forKey: "librarySortOption") == nil, "B sees A's choice")
        await subs.awaitPendingWrites()
    }

    @Test("as long as the stock is not loaded, nothing rests and the round of the choices holds")
    func anUnloadedStockHoldsTheChoices() async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        let subs = await rig.store()
        #expect(subs.follow(owner: "account-a"))
        subs._testSetLoaded(false)
        #expect(!subs.follow(owner: "account-b"), "an unloaded stock was handed over")
        #expect(try rig.database.restingShelf?.holding(of: PodcastSubscriptions.shelfFamily) == .init(owner: "account-a"))

        // The choice runner asks the subscriptions first and holds its round.
        var scope: String? = "account-a"
        let cloud = UserChoiceFakeCloud()
        let sync = UserChoiceCloudSync(defaults: rig.defaults, cloud: cloud, syncEnabled: { true },
                                       identity: { scope }, shelf: RestingShelf(directory: rig.folder.appendingPathComponent("choices")), idFormSettled: { true })
        sync.sourcesAdopted = {}
        sync.subscriptionsFollow = { subs.follow(owner: $0, previous: $1) }
        rig.defaults.set("title", forKey: "librarySortOption")
        scope = "account-b"
        sync.noteScalar(key: "librarySortOption", value: "title")
        sync.reconcile()
        #expect(cloud.storage.isEmpty, "the round ran while the subscriptions could not follow")
    }

    /// The rule on a shelf of its own. The round of gpodder and the push of
    /// a playback ask it on the app's shelf, which no case may hand to
    /// another account: that both ask is a row of `OnePlaceFenceTests`.
    @Test("gpodder rests as long as another account holds the subscriptions than the one it ran for")
    func gpodderRestsUnderAnotherAccount() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gpodder-rest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let shelf = RestingShelf(directory: folder)
        #expect(GPodderSync.followsTheSubscriptions(on: shelf), "no holder yet: gpodder runs")
        try shelf.setHolding(.init(owner: "account-a"), of: PodcastSubscriptions.shelfFamily)
        #expect(GPodderSync.followsTheSubscriptions(on: shelf), "gpodder takes the first holder")
        try shelf.setHolding(.init(owner: "account-b"), of: PodcastSubscriptions.shelfFamily)
        #expect(!GPodderSync.followsTheSubscriptions(on: shelf), "gpodder ran under another account")
        try shelf.setHolding(.init(owner: "account-a"), of: PodcastSubscriptions.shelfFamily)
        #expect(GPodderSync.followsTheSubscriptions(on: shelf))
    }

    @Test("the quiet question of the single push of a playback answers as the round's")
    func gpodderPlaybackPushRestsToo() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gpodder-push-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let shelf = RestingShelf(directory: folder)
        try shelf.setHolding(.init(owner: "account-a"), of: PodcastSubscriptions.shelfFamily)
        #expect(GPodderSync.followsTheSubscriptions(on: shelf, quietly: true))
        try shelf.setHolding(.init(owner: "account-b"), of: PodcastSubscriptions.shelfFamily)
        #expect(!GPodderSync.followsTheSubscriptions(on: shelf, quietly: true), "the quiet question answers otherwise")
    }

    /// The rows a hand-over carries went
    /// only with the write that carried them; when it did not land, the
    /// next write went without them.
    @Test("unread rows carried back by a write that did not land go with the next write")
    func carriedShowsGoWithTheNextWrite() async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        let moor = Self.show("moor", episodes: 1)
        let heath = Self.show("heath", episodes: 1)
        try await PodcastRowStore(connection: try rig.database.connection()).replaceAll([moor, heath])
        _ = try await rig.database.connection().run("INSERT INTO show (id, position, payload) VALUES (?, ?, ?)",
                                                    [.text("feed:later"), .integer(9), .blob(Data("a later form".utf8))])
        func undecodedShows() throws -> [String] {
            try PodcastRowStore.undecodedNow(reader: try #require(try rig.database.readerNow())).shows.map(\.id)
        }
        let subs = await rig.store()
        #expect(subs.follow(owner: "account-a"))
        func handOver(to owner: String) async throws -> Bool {
            let handed = await handedOver(subs, to: owner)
            return handed
        }
        #expect(try await handOver(to: "account-b"), "the precondition: the hand-over to B")
        await subs.awaitPendingWrites()
        #expect(try undecodedShows().isEmpty, "the precondition: A's unread show rests with A")
        // The write that carries A's unread show back does not land.
        let connection = try rig.database.connection()
        try await connection.execute("""
            CREATE TRIGGER refuse_once BEFORE INSERT ON show WHEN NEW.id = 'feed:later'
            BEGIN SELECT RAISE(ABORT, 'refused once'); END
            """)
        #expect(try await handOver(to: "account-a"), "the precondition: the hand-over back to A")
        await subs.awaitPendingWrites()
        #expect(try undecodedShows().isEmpty, "the precondition: the carrying write did not land")
        try await connection.execute("DROP TRIGGER refuse_once")
        subs.unsubscribe(id: heath.id, notesCloud: false)
        await subs.awaitPendingWrites()
        #expect(try undecodedShows() == ["feed:later"], "the unread show carried by the write that did not land is lost")
    }

    // MARK: - A switch while something for the account before is on its way

    private nonisolated static func feed(_ name: String) -> String { "https://feeds.example/\(name).xml" }

    /// What the feeds were asked, and the answers held until the case lets
    /// them go: the first ask of a feed in `held` waits at the gate.
    @MainActor private final class Feeds {
        var asked: [String] = []
        let gate = BulkImportTests.Gate()
        var held: Set<String>
        var answer: (String) -> FeedFetchOutcome
        init(held: Set<String> = [], answer: @escaping (String) -> FeedFetchOutcome) {
            self.held = held
            self.answer = answer
        }
        func fetch(_ url: URL) async -> FeedFetchOutcome {
            let name = url.deletingPathExtension().lastPathComponent
            asked.append(name)
            if held.remove(name) != nil { await gate.pass() }
            return answer(name)
        }
    }

    /// A's store with nothing on Audiobookshelf, and its feeds.
    private func account(_ rig: Rig, held: Set<String> = [],
                         answer: @escaping (String) -> FeedFetchOutcome = { .show(SubscriptionOwnerTests.show($0, episodes: 1)) })
        async -> (subs: PodcastSubscriptions, feeds: Feeds) {
        let subs = await rig.store()
        let feeds = Feeds(held: held, answer: answer)
        subs.serverShows = { [] }
        subs.serverShowsRead = { true }
        subs.serverShowsWhole = { true }
        subs.notesSubscription = { _, _ in }
        subs._testFeedFetcher = { await feeds.fetch($0) }
        return (subs, feeds)
    }

    private static func statements(_ names: String...) -> [(feedURL: String, t: Double)] {
        names.enumerated().map { (feed($0.element), Double($0.offset + 1) * 1000) }
    }

    @Test("a switch while the subscriptions load: A's adoption removes no show of B and adds none")
    func aSwitchWhileLoadingEndsTheAdoption() async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        let (subs, feeds) = await account(rig)
        #expect(subs.follow(owner: "account-a"))
        let shelf = try #require(rig.database.restingShelf)
        try shelf.lay(PodcastSubscriptions.Resting(shows: [Self.show("moor", episodes: 1)], waiting: nil),
                      of: PodcastSubscriptions.shelfFamily, owner: "account-b")
        let since = Date()
        subs._testSetLoaded(false)
        let adopting = subs.adoptCloudSubscriptions(added: Self.statements("hafen"),
                                                    removed: [PodcastIdentity.feedKey(Self.feed("moor"))])
        subs._testSetLoaded(true)
        #expect(subs.follow(owner: "account-b") && subs.shows.map(\.title) == ["moor"], "the precondition: B's own show stands")
        await adopting.value
        #expect(subs.shows.map(\.title) == ["moor"], "A's statements changed B's shows: \(subs.shows.map(\.title))")
        #expect(feeds.asked.isEmpty, "a feed of A was asked under B: \(feeds.asked)")
        #expect(PodcastSubscriptions.userRemovedFeeds(defaults: rig.defaults).isEmpty, "gpodder would hear of a removal of B's")
        let dropped = try AppLogLines.rss(since: since, prefix: "SUBSCRIBE cloud change dropped")
        #expect(dropped.contains { $0.contains("offered=1 removed=1") }, "what fell away leaves no count: \(dropped)")
        await subs.awaitPendingWrites()
    }

    @Test("a switch while a feed is fetched: neither the show nor its failure lands with B, and A's other feeds are not asked",
          arguments: [true, false])
    func aSwitchWhileFetchingEndsTheAdoption(feedAnswers: Bool) async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        let (subs, feeds) = await account(rig, held: ["moor"]) {
            feedAnswers ? .show(Self.show($0, episodes: 1)) : .status(404)
        }
        #expect(subs.follow(owner: "account-a"))
        let adopting = subs.adoptCloudSubscriptions(added: Self.statements("moor", "hafen"), removed: [])
        await eventually("A's first feed is asked") { feeds.asked == ["moor"] }
        #expect(subs.follow(owner: "account-b"))
        feeds.gate.open()
        await adopting.value
        #expect(subs.shows.isEmpty, "B follows A's feed: \(subs.shows.map(\.title))")
        #expect(subs.feedsNotFollowed.isEmpty, "B's waiting list holds a feed of A")
        #expect(feeds.asked == ["moor"], "the pass went on under B: \(feeds.asked)")
        await subs.awaitPendingWrites()
    }

    @Test("a switch in the pause between two feeds ends the pass; at A's next sign-in the rest is offered and followed")
    func aSwitchInThePauseEndsTheAdoption() async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        let (subs, feeds) = await account(rig)
        #expect(subs.follow(owner: "account-a"))
        let adopting = subs.adoptCloudSubscriptions(added: Self.statements("moor", "hafen"), removed: [])
        await eventually("A follows the first feed") { subs.shows.map(\.title) == ["moor"] }
        #expect(subs.follow(owner: "account-b"))
        await adopting.value
        #expect(subs.shows.isEmpty && feeds.asked == ["moor"], "the pass went on under B: \(feeds.asked)")

        #expect(subs.follow(owner: "account-a"))
        await subs.adoptCloudSubscriptions(added: Self.statements("moor", "hafen"), removed: []).value
        #expect(Set(subs.shows.map(\.title)) == ["moor", "hafen"], "A's rest did not come: \(subs.shows.map(\.title))")
        await subs.awaitPendingWrites()
    }

    @Test("B follows the same feed itself while A's fetch of it still runs")
    func theNextAccountFetchesTheSameFeed() async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        let (subs, feeds) = await account(rig, held: ["moor"])
        #expect(subs.follow(owner: "account-a"))
        let ofA = subs.adoptCloudSubscriptions(added: Self.statements("moor"), removed: [])
        await eventually("A's feed is asked") { feeds.asked == ["moor"] }
        #expect(subs.follow(owner: "account-b"))
        await subs.adoptCloudSubscriptions(added: Self.statements("moor"), removed: []).value
        #expect(subs.shows.map(\.title) == ["moor"], "A's fetch kept B from asking: \(feeds.asked)")
        feeds.gate.open()
        await ofA.value
        #expect(subs.shows.map(\.title) == ["moor"] && feeds.asked == ["moor", "moor"])
        await subs.awaitPendingWrites()
    }

    @Test("the same account asked again while a feed is fetched is no switch: the pass goes on and nothing is lost")
    func theSameAccountGoesOn() async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        let (subs, feeds) = await account(rig, held: ["moor"]) {
            $0 == "watt" ? .status(404) : .show(Self.show($0, episodes: 1))
        }
        #expect(subs.follow(owner: "account-a"))
        let adopting = subs.adoptCloudSubscriptions(added: Self.statements("moor", "hafen", "watt"), removed: [])
        await eventually("the first feed is asked") { feeds.asked == ["moor"] }
        // Held while the store is unread, then handed over again.
        subs._testSetLoaded(false)
        #expect(!subs.follow(owner: "account-a"))
        subs._testSetLoaded(true)
        #expect(subs.follow(owner: "account-a"))
        feeds.gate.open()
        await adopting.value
        #expect(Set(subs.shows.map(\.title)) == ["moor", "hafen"], "\(subs.shows.map(\.title))")
        #expect(subs.feedsNotFollowed.values.map(\.feedURL) == [Self.feed("watt")])
        await subs.awaitPendingWrites()
    }

    @Test("a tap of A whose feed answers under B subscribes nothing and says so, also while the hand-over is held",
          arguments: [false, true])
    func aTapLandsWithItsAccountOrIsSaid(handOverHeld: Bool) async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        let (subs, feeds) = await account(rig, held: ["moor"])
        var stated: [String] = []
        subs.notesSubscription = { feed, _ in stated.append(feed) }
        #expect(subs.follow(owner: "account-a"))
        let tapping = Task { await subs.subscribeUnlessOnServer(urlString: Self.feed("moor")) }
        await eventually("the tapped feed is asked") { feeds.asked == ["moor"] }
        subs._testSetLoaded(!handOverHeld)
        #expect(subs.follow(owner: "account-b") == !handOverHeld)
        subs._testSetLoaded(true)
        feeds.gate.open()
        let answer = await tapping.value
        let sentence = ErrorSentence.of(SignInLeft())
        #expect(SubscribeTap.local(answer) == .failed(sentence: sentence), "\(answer.logName)")
        #expect(LocalFeedMark().after(answer) == LocalFeedMark(subscribed: false, refusal: sentence), "\(answer.logName)")
        #expect(subs.shows.isEmpty && stated.isEmpty, "A's tap landed under B: \(subs.shows.map(\.title)), stated \(stated)")
        await subs.awaitPendingWrites()
    }

    @Test("a switch while a tap reads Audiobookshelf: the tap asks no feed and says so", .ownStores)
    func aSwitchWhileTheTapReadsTheServer() async throws {
        try await OwnPodcastStore.run { subs in
            #expect(subs.follow(owner: "account-a"))
            var asked: [String] = []
            let (tap, _) = await SubscribeTap.subscribe(Self.feed("moor"), read: { _ = subs.follow(owner: "account-b") },
                                                        goesToServer: { _ in false },
                                                        here: { asked.append($0); return .subscribed })
            #expect(asked.isEmpty, "A's tap went on under B")
            #expect(tap == .failed(sentence: ErrorSentence.of(SignInLeft())))
        }
    }

    @Test("a retry and a new link of A that end under B leave B's marks and shows alone; the new link says so",
          arguments: [true, false])
    func aRetryAndANewLinkEndWithTheSwitch(newLink: Bool) async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        let key = PodcastIdentity.feedKey(Self.feed("moor"))
        FeedAdoptionPending.mark(feedKey: key, feedURL: Self.feed("moor"), reason: .signIn, defaults: rig.defaults)
        let (subs, feeds) = await account(rig, held: ["moor", "hafen"])
        var stated: [String] = []
        subs.notesSubscription = { feed, _ in stated.append(feed) }
        #expect(subs.follow(owner: "account-a"))
        // B waits for the same feed.
        let shelf = try #require(rig.database.restingShelf)
        let waiting = try PropertyListSerialization.data(
            fromPropertyList: try #require(rig.defaults.object(forKey: AppStorageKeys.podcastFeedsNeedingSignIn)),
            format: .binary, options: 0)
        try shelf.lay(PodcastSubscriptions.Resting(shows: [], waiting: waiting),
                      of: PodcastSubscriptions.shelfFamily, owner: "account-b")
        var retrying: Task<Void, Never>?
        if newLink {
            subs.replaceAdoption(feedKey: key, newURL: Self.feed("hafen"))
        } else {
            retrying = subs.retryAdoption(feedKey: key)
        }
        await eventually("the feed is asked") { feeds.asked.count == 1 }
        #expect(subs.follow(owner: "account-b"))
        feeds.gate.open()
        if newLink {
            await eventually("the person hears of it") { subs.tapFailureNotice != nil }
            #expect(subs.tapFailureNotice == ErrorSentence.of(SignInLeft()))
        }
        // may be nil: the new link hands back no task, its end is waited for above
        await retrying?.value
        #expect(subs.shows.isEmpty && stated.isEmpty, "\(subs.shows.map(\.title)), stated \(stated)")
        #expect(subs.feedsNotFollowed[key]?.reason == .signIn, "B's own mark went or changed")
        await subs.awaitPendingWrites()
    }

    @Test("an import that meets a switch ends there: no show, no mark and no further feed under B, and the result says so")
    func anImportEndsWithTheSwitch() async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        let names = (0..<(FeedFetchPatience.bulkWidth + 2)).map { "import\($0)" }
        let (subs, feeds) = await account(rig, held: Set(names)) {
            $0 == "import0" ? .failed(.timeout) : .show(Self.show($0, episodes: 1))
        }
        #expect(subs.follow(owner: "account-a"))
        let importing = Task { await subs.importForeignLibrary(ForeignLibrary(feedURLs: names.map { Self.feed($0) }, states: [])) }
        await eventually("the first feeds are asked") { feeds.asked.count == FeedFetchPatience.bulkWidth }
        #expect(subs.follow(owner: "account-b"))
        feeds.gate.open()
        let result = await importing.value
        #expect(result.accountChanged, "the import does not say that it ended")
        #expect(result.stoppedAt == nil && result.subscribed == 0)
        #expect(subs.shows.isEmpty, "B follows A's import: \(subs.shows.map(\.title))")
        #expect(subs.feedsNotFollowed.isEmpty, "B's waiting list holds a feed of A's import")
        #expect(feeds.asked.count == FeedFetchPatience.bulkWidth, "the import went on under B")
        await subs.awaitPendingWrites()
    }

    @Test("a holding that does not read, or none, refuses nothing to the account that always was here", arguments: [true, false])
    func anUnreadableHoldingRefusesNoFeed(damaged: Bool) async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        let (subs, _) = await account(rig)
        let shelf = try #require(rig.database.restingShelf)
        if damaged {
            let folder = shelf.directory.appendingPathComponent(PodcastSubscriptions.shelfFamily, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("not json".utf8).write(to: folder.appendingPathComponent("holding.json"))
        } else {
            // A file where the folder belongs: no holding can be written.
            try Data().write(to: shelf.directory)
        }
        #expect(!subs.follow(owner: "account-a", previous: "account-a"), "the precondition: the hand-over holds")
        #expect(await subs.subscribeUnlessOnServer(urlString: Self.feed("moor")) == .subscribed)
        #expect(subs.shows.map(\.title) == ["moor"])
        await subs.awaitPendingWrites()
    }

    @Test("a tap of B while its hand-over is held lands with B: the tap tries the hand-over itself, and one that happened meanwhile is no second switch",
          arguments: [true, false])
    func aTapOfTheNewAccountLands(handedOverMeanwhile: Bool) async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        let (subs, feeds) = await account(rig, held: ["moor"])
        #expect(subs.follow(owner: "account-a"))
        subs._testSetLoaded(false)
        #expect(!subs.follow(owner: "account-b", previous: "account-a"), "the precondition: the hand-over is held")
        let tapping = Task { await subs.subscribeUnlessOnServer(urlString: Self.feed("moor")) }
        await eventually("the tapped feed is asked") { feeds.asked == ["moor"] }
        subs._testSetLoaded(true)
        if handedOverMeanwhile { #expect(subs.follow(owner: "account-b", previous: "account-a")) }
        feeds.gate.open()
        let answer = await tapping.value
        #expect(answer == .subscribed, "\(answer.logName)")
        #expect(subs.shows.map(\.title) == ["moor"])
        let holder = try rig.database.restingShelf?.holding(of: PodcastSubscriptions.shelfFamily)?.owner
        #expect(holder == "account-b", "B's tap landed with A")
        await subs.awaitPendingWrites()
    }

    @Test("signed out while a hand-over is held: a tap goes into the stock of this device")
    func aSignOutEndsTheHold() async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        let (subs, _) = await account(rig)
        let sync = UserChoiceCloudSync(defaults: rig.defaults, cloud: UserChoiceFakeCloud(), syncEnabled: { false },
                                       identity: { nil }, idFormSettled: { true })
        sync.subscriptionsSignedOut = { subs.signedOut() }
        #expect(subs.follow(owner: "account-a"))
        subs._testSetLoaded(false)
        #expect(!subs.follow(owner: "account-b", previous: "account-a"), "the precondition: the hand-over is held")
        sync.followAccess(signedIn: false, identityChanged: false, by: "witness")
        #expect(await subs.subscribeUnlessOnServer(urlString: Self.feed("moor")) == .subscribed)
        subs._testSetLoaded(true)
        await subs.awaitPendingWrites()
    }

    @Test("back at A without a sign-out while the hand-over to B is held: a tap lands with A and nothing goes to B, also when A came back before the shows were read",
          arguments: [true, false])
    func theWayBackEndsTheHold(readBefore: Bool) async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        let (subs, _) = await account(rig)
        var scope = "account-a"
        let sync = UserChoiceCloudSync(defaults: rig.defaults, cloud: UserChoiceFakeCloud(), syncEnabled: { false },
                                       identity: { scope }, shelf: rig.database.restingShelf, idFormSettled: { true })
        sync.sourcesAdopted = {}
        sync.subscriptionsFollow = { subs.follow(owner: $0, previous: $1) }
        sync.followOwner(previous: nil)
        #expect(await subs.subscribeUnlessOnServer(urlString: Self.feed("moor")) == .subscribed)
        subs._testSetLoaded(false)
        scope = "account-b"
        sync.followOwner(previous: "account-a")
        #expect(subs.awaitsHandOver, "the precondition: the hand-over to B is held")
        subs._testSetLoaded(readBefore)
        scope = "account-a"
        sync.followOwner(previous: "account-b")
        subs._testSetLoaded(true)
        #expect(!subs.awaitsHandOver, "A's shows still wait for B")
        #expect(await subs.subscribeUnlessOnServer(urlString: Self.feed("hafen")) == .subscribed)
        #expect(Set(subs.shows.map(\.title)) == ["moor", "hafen"], "A's shows went to the shelf: \(subs.shows.map(\.title))")
        let holder = try rig.database.restingShelf?.holding(of: PodcastSubscriptions.shelfFamily)?.owner
        #expect(holder == "account-a")
        await subs.awaitPendingWrites()
    }

    @Test("a tap of B under a held hand-over ends with the hold: after a sign-out and after A came back nothing lands, and nothing is stated",
          arguments: [true, false])
    func aTapEndsWithTheHold(signsOut: Bool) async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        let (subs, feeds) = await account(rig, held: ["moor"])
        var stated: [String] = []
        subs.notesSubscription = { feed, _ in stated.append(feed) }
        #expect(subs.follow(owner: "account-a"))
        subs._testSetLoaded(false)
        #expect(!subs.follow(owner: "account-b", previous: "account-a"), "the precondition: the hand-over is held")
        let tapping = Task { await subs.subscribeUnlessOnServer(urlString: Self.feed("moor")) }
        await eventually("the tapped feed is asked") { feeds.asked == ["moor"] }
        subs._testSetLoaded(true)
        if signsOut { subs.signedOut() } else { #expect(subs.follow(owner: "account-a", previous: "account-b")) }
        feeds.gate.open()
        let answer = await tapping.value
        #expect(answer == .accountChanged, "\(answer.logName)")
        #expect(subs.shows.isEmpty && stated.isEmpty, "B's tap landed with A: \(subs.shows.map(\.title)), stated \(stated)")
        await subs.awaitPendingWrites()
    }

    nonisolated enum Act: CaseIterable, Sendable { case unsubscribe, hide, replace }

    @Test("an act on a show of A while the hand-over to B is held takes nothing from A or from B and states nothing, also when the hand-over succeeds with it",
          arguments: Act.allCases, [true, false])
    func anActUnderAHoldEnds(act: Act, handsOver: Bool) async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        let (subs, _) = await account(rig)
        #expect(subs.follow(owner: "account-a"))
        for name in ["moor", "hafen"] {
            #expect(await subs.subscribeUnlessOnServer(urlString: Self.feed(name), notesCloud: false) == .subscribed)
        }
        let shelf = try #require(rig.database.restingShelf)
        try shelf.lay(PodcastSubscriptions.Resting(shows: subs.shows, waiting: nil), of: PodcastSubscriptions.shelfFamily, owner: "account-b")
        var stated: [String] = []
        subs.notesSubscription = { feed, _ in stated.append(feed) }
        subs._testSetLoaded(false)
        #expect(!subs.follow(owner: "account-b", previous: "account-a"), "the precondition: the hand-over is held")
        subs._testSetLoaded(handsOver)
        let free = Self.show("moor", episodes: 1), paid = Self.show("hafen", episodes: 1)
        switch act {
        case .unsubscribe: subs.unsubscribe(id: free.id)
        case .hide: subs.hideMirrored(feedURL: free.feedURL)
        case .replace: subs.replaceFreeWithPremium(PremiumReplacementOffer(freeShowId: free.id, premiumShowId: paid.id, showTitle: free.title))
        }
        #expect(Set(subs.shows.map(\.title)) == ["moor", "hafen"], "\(subs.shows.map(\.title))")
        #expect(stated.isEmpty, "stated for the next account: \(stated)")
        if handsOver {
            #expect(!subs.awaitsHandOver, "the act did not try the hand-over")
            let ofA = try shelf.rest(PodcastSubscriptions.Resting.self, of: PodcastSubscriptions.shelfFamily, owner: "account-a")
            #expect(Set(ofA?.shows.map(\.title) ?? []) == ["moor", "hafen"], "A lost a show")
        }
        subs._testSetLoaded(true)
        await subs.awaitPendingWrites()
    }

    @Test("a sign-in of B while the hand-over is held follows no waiting feed of A for B; B's own is asked once the shows are handed over",
          arguments: [true, false])
    func aSignInUnderAHoldFollowsNothingOfTheAccountBefore(handsOver: Bool) async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        let ofA = PodcastIdentity.feedKey(Self.feed("moor")), ofB = PodcastIdentity.feedKey(Self.feed("hafen"))
        FeedAdoptionPending.mark(feedKey: ofB, feedURL: Self.feed("hafen"), reason: .signIn, defaults: rig.defaults)
        let waiting = try Self.waitingFeeds(rig)
        FeedAdoptionPending.clear(feedKey: ofB, defaults: rig.defaults)
        FeedAdoptionPending.mark(feedKey: ofA, feedURL: Self.feed("moor"), reason: .signIn, defaults: rig.defaults)
        let (subs, feeds) = await account(rig)
        #expect(subs.follow(owner: "account-a"))
        try #require(rig.database.restingShelf).lay(PodcastSubscriptions.Resting(shows: [], waiting: waiting),
                                                    of: PodcastSubscriptions.shelfFamily, owner: "account-b")
        subs._testSetLoaded(false)
        #expect(!subs.follow(owner: "account-b", previous: "account-a"), "the precondition: the hand-over is held")
        subs._testSetLoaded(handsOver)
        subs.retryAfterAccess(by: "witness")
        if handsOver {
            await eventually("B's waiting feed is followed") { subs.shows.map(\.title) == ["hafen"] }
        } else {
            subs._testSetLoaded(true)
            #expect(subs.follow(owner: "account-b", previous: "account-a"))
            let retry = try #require(subs.retryAdoption(feedKey: ofB), "B's waiting feed did not come")
            await retry.value
        }
        #expect(feeds.asked == ["hafen"], "a feed of A was asked for B")
        #expect(subs.shows.map(\.title) == ["hafen"], "\(subs.shows.map(\.title))")
        await subs.awaitPendingWrites()
    }

    /// The marks of the feeds not followed yet, as they rest on the shelf.
    private static func waitingFeeds(_ rig: Rig) throws -> Data {
        try PropertyListSerialization.data(
            fromPropertyList: try #require(rig.defaults.object(forKey: AppStorageKeys.podcastFeedsNeedingSignIn)),
            format: .binary, options: 0)
    }

    nonisolated enum Tap: CaseIterable, Sendable { case retry, newLink, dismiss, showLink, freeTwin }

    @Test("a tap on a waiting feed or a refused show of A while the hand-over to B is held asks nothing and changes nothing at A or B, also when the hand-over succeeds with it",
          arguments: Tap.allCases, [true, false])
    func aTapOnWhatIsOfTheAccountBeforeEnds(tap: Tap, handsOver: Bool) async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        let paid = Self.show("moor", episodes: 1)
        let refused = PodcastIdentity.feedKey(paid.feedURL), waits = PodcastIdentity.feedKey(Self.feed("wartet"))
        try await PodcastRowStore(connection: try rig.database.connection()).replaceAll([paid])
        FeedAdoptionPending.mark(feedKey: waits, feedURL: Self.feed("wartet"), reason: .signIn, statementT: 1000, defaults: rig.defaults)
        // What the free twin is offered for: a paid show, refused for good,
        // with the free address remembered.
        rig.defaults.set([refused: [Double(FeedRefusal.attempts), 0, FeedRefusal.span, 403]], forKey: AppStorageKeys.podcastFeedRefusals)
        rig.defaults.set([refused], forKey: AppStorageKeys.premiumMarkedFeeds)
        rig.defaults.set(Self.feed("hafen"), forKey: AppStorageKeys.podcastFreeTwin(paid.id))
        let (subs, feeds) = await account(rig)
        var stated: [String] = []
        subs.notesSubscription = { feed, _ in stated.append(feed) }
        #expect(subs.follow(owner: "account-a"))
        #expect(subs.freeTwinOffer(paid) != nil, "the precondition: the free twin is offered")
        let marks = subs.feedsNotFollowed
        #expect(marks.keys.sorted() == [waits])
        // B follows the same show and waits for the same feed.
        let shelf = try #require(rig.database.restingShelf)
        try shelf.lay(PodcastSubscriptions.Resting(shows: subs.shows, waiting: try Self.waitingFeeds(rig)),
                      of: PodcastSubscriptions.shelfFamily, owner: "account-b")
        subs._testSetLoaded(false)
        #expect(!subs.follow(owner: "account-b", previous: "account-a"), "the precondition: the hand-over is held")
        subs._testSetLoaded(handsOver)
        switch tap {
        case .retry: await subs.retryAdoption(feedKey: waits)?.value // may be nil: the tap ends before its task
        case .newLink: subs.replaceAdoption(feedKey: waits, newURL: Self.feed("hafen"))
        case .dismiss: subs.removeNotFollowed(feedKey: waits)
        case .showLink: #expect(await subs.replaceShowLink(showId: paid.id, newURL: Self.feed("hafen")) == .failed)
        case .freeTwin: #expect(await subs.switchToFreeTwin(showId: paid.id) == false)
        }
        #expect(feeds.asked.isEmpty && stated.isEmpty, "asked \(feeds.asked), stated \(stated)")
        #expect(subs.shows.map(\.title) == ["moor"] && subs.feedsNotFollowed == marks)
        if handsOver {
            #expect(!subs.awaitsHandOver, "the tap did not try the hand-over")
            #expect(try shelf.rest(PodcastSubscriptions.Resting.self, of: PodcastSubscriptions.shelfFamily, owner: "account-a")?.shows.map(\.title) == ["moor"])
        }
        subs._testSetLoaded(true)
        await subs.awaitPendingWrites()
    }

    @Test("a channel hidden, a hidden one shown again and a show left on the page while a hand-over is held: neither the hidden list nor the shows change", .ownStores)
    func aGestureUnderAHoldEnds() async throws {
        try await OwnPodcastStore.run { subs in
            subs._testFeedFetcher = { _ in .show(Self.show("moor", episodes: 1)) }
            #expect(subs.follow(owner: "account-a"))
            #expect(await subs.subscribeUnlessOnServer(urlString: Self.feed("moor"), notesCloud: false) == .subscribed)
            let show = try #require(subs.shows.first)
            PinchflatSync.hide(feedURL: Self.feed("hafen"), title: "hafen")
            subs._testSetLoaded(false)
            defer { subs._testSetLoaded(true) }
            #expect(!subs.follow(owner: "account-b", previous: "account-a"), "the precondition: the hand-over is held")
            PinchflatSync.hide(feedURL: show.feedURL, title: show.title)
            #expect(PinchflatSync.hiddenFeeds() == [Self.feed("hafen")], "the channel is hidden and still in the group")
            #expect(!PinchflatSync.unhide(feedURL: Self.feed("hafen"), in: subs))
            #expect(PinchflatSync.hiddenFeeds() == [Self.feed("hafen")], "the channel left the list, and no pass brings it back")
            // Shown again before the hold, and the pass for it ended by it.
            PinchflatSync.staysHidden(feedURL: Self.feed("watt"), title: "watt")
            #expect(PinchflatSync.hiddenEntries().contains { $0.feedURL == Self.feed("watt") && $0.title == "watt" },
                    "the next pass brings a channel back that the page says stays hidden")
            podcastUnsubscribe(show)
            #expect(subs.shows.map(\.id) == [show.id])
        }
    }

    @Test("a removal made on another device is done before anything waits: a switch right after it does not bring the show back at A")
    func anAdoptedRemovalIsNotUndoneByASwitch() async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        let (subs, _) = await account(rig)
        #expect(subs.follow(owner: "account-a"))
        #expect(await subs.subscribeUnlessOnServer(urlString: Self.feed("moor")) == .subscribed)
        let adopting = subs.adoptCloudSubscriptions(added: [], removed: [PodcastIdentity.feedKey(Self.feed("moor"))])
        #expect(subs.follow(owner: "account-b"))
        await adopting.value
        #expect(subs.follow(owner: "account-a"))
        #expect(subs.shows.isEmpty, "the show another device left is back at A")
        await subs.awaitPendingWrites()
    }

    /// Audiobookshelf, whose progress answers once the case let it go.
    private final class WaitingServer: ForeignServerSide {
        var episodeHandles: [String: ServerEpisodeHandle] = [:]
        var before: () -> Void = {}
        func freshEpisodeProgress() async -> [String: BookProgress]? {
            before()
            return [:]
        }
        func writeEpisodeProgress(_ itemId: String, time: Double, duration: Double, finished: Bool) async throws {}
    }

    @Test("a switch while a show of A is handed to Audiobookshelf: B's own subscription to the same feed stays, also at the next read and when the hand-over was held as the pass began; A's note rests with its shows",
          arguments: [false, true])
    func aSwitchWhileSettlingLeavesTheNextAccount(held: Bool) async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        let (subs, _) = await account(rig)
        let moor = Self.feed("moor")
        #expect(subs.follow(owner: "account-b"))
        #expect(await subs.subscribeUnlessOnServer(urlString: moor) == .subscribed)
        #expect(subs.follow(owner: "account-a"))
        subs.serverShowsRead = { false }
        subs.readServerShows = {}
        #expect(await subs.subscribeUnlessOnServer(urlString: moor) == .subscribedUnchecked)
        let guid = try #require(subs.shows.first?.episodes.first?.guid)
        ListeningStore.store(guid, entry: [300, 5_000_000, 600], in: rig.defaults)

        let server = WaitingServer()
        server.episodeHandles["abspod:s:e1"] = ServerEpisodeHandle(guid: PodcastIdentity.originalGuid(guid), enclosure: nil)
        server.before = { #expect(subs.follow(owner: "account-b")) }
        subs.serverSide = { server }
        subs.serverShows = { [ServerHeldImportTests.serverShow(feedURL: moor, title: "moor")] }
        subs.serverShowsRead = { true }
        if held {
            subs._testSetLoaded(false)
            #expect(!subs.follow(owner: "account-b", previous: "account-a"), "the precondition: the hand-over is held")
            #expect(subs.awaitsHandOver, "B is signed in over A's shows and nothing waits for the hand-over")
            subs._testSetLoaded(true)
        }
        await subs.settleUnchecked()
        #expect(try rig.database.restingShelf?.holding(of: PodcastSubscriptions.shelfFamily)?.owner == "account-b", "the precondition: the switch came while the server was asked")
        #expect(subs.shows.map(\.title) == ["moor"], "settling A's show took B's")
        server.before = {}
        await subs.settleUnchecked()
        #expect(subs.shows.map(\.title) == ["moor"], "A's note settled B's show at the next read")
        #expect(subs.follow(owner: "account-a"))
        #expect(subs.uncheckedFeedKeys() == [PodcastIdentity.feedKey(moor)], "A's note did not come back with its show")
        await subs.awaitPendingWrites()
    }

    @Test("a refresh that began under A writes nothing into B's show of the same feed; one that begins while the hand-over is held asks for B's feeds",
          .ownStores, arguments: [false, true])
    func aRefreshEndsWithTheSwitch(held: Bool) async throws {
        try await OwnPodcastStore.run { subs in
            let moor = Self.feed("moor"), hafen = Self.feed("hafen")
            subs._testFeedFetcher = { .show(Self.show($0.absoluteString == moor ? "moor" : "hafen", episodes: 1)) }
            #expect(subs.follow(owner: "account-b"))
            #expect(await subs.subscribeUnlessOnServer(urlString: moor, notesCloud: false) == .subscribed)
            #expect(subs.follow(owner: "account-a"))
            for feed in [moor, hafen] {
                #expect(await subs.subscribeUnlessOnServer(urlString: feed, notesCloud: false) == .subscribed)
            }
            if held {
                subs._testSetLoaded(false)
                #expect(!subs.follow(owner: "account-b", previous: "account-a"), "the precondition: the hand-over is held")
                #expect(subs.awaitsHandOver, "B is signed in over A's shows and nothing waits for the hand-over")
                subs._testSetLoaded(true)
            }
            var asked: [String] = []
            subs._testFeedFetcher = { url in
                asked.append(url.absoluteString)
                #expect(subs.follow(owner: "account-b"))
                return .show(Self.show(url.absoluteString == moor ? "moor" : "hafen", episodes: 3))
            }
            await subs.refreshAll()
            #expect(asked.count == 1 && (!held || asked == [moor]), "asked: \(asked)")
            #expect(subs.shows.map(\.title) == ["moor"])
            #expect(subs.shows.first?.episodes.count == (held ? 3 : 1), "A's refresh wrote into B's show")
        }
    }

    @Test("a feed's block found under A is not said for B; without a switch it is noted", .ownStores, arguments: [true, false])
    func aFeedBlockIsSaidForItsAccount(switches: Bool) async throws {
        let own = AppStorageKeys.storeOfThisTask
        let feed = """
            <?xml version="1.0"?><rss xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd"><channel><title>Moor</title>\
            <itunes:block>Yes</itunes:block><item><title>One</title><guid>1</guid>\
            <enclosure url="https://feeds.example/1.mp3" type="audio/mpeg"/></item></channel></rss>
            """
        let server = try await LoopbackServer.start { _ in
            if switches { ListeningStore.replaceForNewOwner(with: nil, where: { _ in true }, in: own()) }
            return .answer(.init(headers: [("Content-Type", "application/rss+xml")], body: Data(feed.utf8)))
        }
        defer { server.stop() }
        let url = server.url("/feed.xml")
        let outcome = await PodcastFeedAuth.$reading.withValue({ _ in .missing }) {
            await PodcastSubscriptions.fetchOutcome(feedURL: url, patience: .bulk)
        }
        guard case .show(let show) = outcome else {
            Issue.record("the precondition: the feed is read: \(outcome)")
            return
        }
        #expect(PodcastSubscriptions.isFeedBlocked(show.feedURL, defaults: own()) == !switches)
    }

    @Test("a show asked again after its new sign-in under A writes no refusal and no episode into B's show of the same feed; without a switch it does",
          .ownStores, arguments: [true, false], [true, false])
    func aRecheckEndsWithTheSwitch(switches: Bool, refused: Bool) async throws {
        try await OwnPodcastStore.run { subs in
            let moor = Self.feed("moor"), defaults = subs._testDefaults, key = PodcastIdentity.feedKey(moor)
            subs._testFeedFetcher = { _ in .show(Self.show("moor", episodes: 1)) }
            #expect(subs.follow(owner: "account-b"))
            #expect(await subs.subscribeUnlessOnServer(urlString: moor, notesCloud: false) == .subscribed)
            #expect(subs.follow(owner: "account-a"))
            #expect(await subs.subscribeUnlessOnServer(urlString: moor, notesCloud: false) == .subscribed)
            let show = try #require(subs.shows.first)
            subs._testFeedFetcher = { _ in
                if switches { #expect(subs.follow(owner: "account-b")) }
                return refused ? .status(401) : .show(Self.show("moor", episodes: 3))
            }
            await subs.recheckAccess(showId: show.id)
            #expect((FeedRefusal.all(defaults: defaults)[key] != nil) == (refused && !switches))
            #expect(subs.shows.first?.episodes.count == (!refused && !switches ? 3 : 1))
        }
    }

    @Test("a retired token address is stated for the account that held it, not for the next one", arguments: [true, false])
    func aRetiredTwinIsStatedForItsAccount(switches: Bool) async throws {
        let rig = try rig()
        defer { rig.cleanup() }
        let (subs, _) = await account(rig)
        var stated: [String] = []
        subs.notesSubscription = { feed, _ in stated.append(feed) }
        // The first account takes the stock that is here; only the next one is a switch.
        #expect(subs.follow(owner: "account-a"))
        let turn = subs.stockTurn
        if switches { #expect(subs.follow(owner: "account-b")) }
        subs.stateRetired([(loser: Self.feed("old"), survivor: Self.feed("new"))], turn: turn)
        #expect(stated == (switches ? [] : [Self.feed("old"), Self.feed("new")]))
    }
}
#endif
