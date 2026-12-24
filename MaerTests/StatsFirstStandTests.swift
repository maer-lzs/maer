// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A start without rows (a fresh install) publishes the statistics only
/// after the carrier delivered the far side once: the far side may hold
/// this device's own pot from before, and the start takes it back instead
/// of replacing it unread. The wait has a limit only over a carrier that
/// cannot say whether it read, and it outlives the process; the service
/// reads the own pot it otherwise never lists.
@MainActor
@Suite(.ownStores)
struct StatsFirstStandTests {
    /// A carrier whose far side arrives when the witness says so.
    /// `ofService`: it names itself as the service's do, and signing out
    /// leaves it.
    private final class LateCarrier: StatsCarrier {
        let name: String
        init(ofService: Bool = false) { name = ofService ? "\(MaerSyncCarriers.carrierNameStem) late-fake" : "late-fake" }
        let hasRoomLimit = false
        var hasDeliveredFirst = false
        var saysFirstRead = true
        var held: [String: ListeningStatsData] = [:]
        var published: [ListeningStatsData] = []
        var firstPublish: ContinuousClock.Instant?
        var onChange: (@MainActor () -> Void)?
        func publish(_ pot: ListeningStatsData, deviceId: String, by caller: String) {
            published.append(pot)
            if firstPublish == nil { firstPublish = .now }
        }
        func pots() -> [String: ListeningStatsData] { held }
        func start(onChange: @escaping @MainActor () -> Void) { self.onChange = onChange }
        func stop() {}
        func refresh(by caller: String) async {}
    }

    private static let old = ListeningStatsData(secondsPerDay: ["2026-01-02": 900],
                                                secondsPerItem: ["rss:first-stand:old": 900])

    private static func freshDatabase(_ name: String) throws -> (MaerDatabase, URL) {
        let directory = try NavidromeRekeyTests.temporaryDirectory(name)
        return (MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path), directory)
    }

    @Test("a start without rows waits for the first stand of the carrier, otherwise not")
    func whoWaits() {
        let seen = ListeningStatsData(secondsPerDay: ["d": 1], secondsPerItem: [:])
        let table: [(RowBase<ListeningStatsData>, Bool, Bool)] = [
            (.fresh, false, true),
            (.fresh, true, false),
            (.unknown(seen: nil), false, true),
            (.unknown(seen: seen), false, false),
            (.known(seen), false, false),
        ]
        for (base, delivered, waits) in table {
            let takesBack = ListeningStatsSync.takesOwnPotBack(base)
            #expect(ListeningStatsSync.waitsForFirstStand(takesBack: takesBack, delivered: delivered) == waits,
                    "\(base.basis) delivered=\(delivered)")
        }
    }

    @Test("the same question for hold and taking back: only a start that could read no row takes the pot back")
    func whoTakesThePotBack() {
        let seen = ListeningStatsData(secondsPerDay: ["d": 1], secondsPerItem: [:])
        let pot = ListeningStatsData(secondsPerDay: ["d": 5], secondsPerItem: [:])
        let table: [(RowBase<ListeningStatsData>, Bool)] = [
            (.fresh, true),
            (.unknown(seen: nil), true),
            (.unknown(seen: seen), false),
            (.known(seen), false),
        ]
        for (base, takes) in table {
            let takesBack = ListeningStatsSync.takesOwnPotBack(base)
            #expect(takesBack == takes, "\(base.basis)")
            #expect(ListeningStatsSync.waitsForFirstStand(takesBack: takesBack, delivered: false) == takes, "\(base.basis)")
            #expect((ListeningStatsSync.adoptedOwnPot(takesBack: takesBack, own: seen, pot: pot) != nil) == takes,
                    "\(base.basis)")
        }
    }

    @Test("after a reinstall the own pot that arrives late is taken back, not overwritten")
    func aLatePotIsTakenBackNotReplaced() async throws {
        let (database, directory) = try Self.freshDatabase("first-stand-late")
        defer { try? FileManager.default.removeItem(at: directory) }
        let carrier = LateCarrier()
        let stats = ListeningStatsStore(carrier: carrier, database: database,
                                        history: ListeningStatsSyncTests.RecordingHistory())
        stats.start()
        stats.addSeconds(30, itemId: "rss:first-stand:new")
        stats.flush()
        await stats.awaitPendingWrites()
        #expect(carrier.published.isEmpty, "nothing is published before the far side was read")

        carrier.held[SyncHistoryStore.deviceId] = Self.old
        carrier.hasDeliveredFirst = true
        carrier.onChange?()
        await stats.awaitPendingWrites()
        #expect(stats.ownData.secondsPerItem["rss:first-stand:old"] == 900, "the pot from before is taken back")
        #expect(stats.ownData.secondsPerItem["rss:first-stand:new"] == 30, "what this run counted stays")
        let sent = try #require(carrier.published.last)
        #expect(sent.secondsPerDay["2026-01-02"] == 900, "the published pot keeps the days from before")
    }

    @Test("after the hold the pot from before is added as a sum: the same day and the same title give 930")
    func theHeldStartAddsThePot() async throws {
        let (database, directory) = try Self.freshDatabase("first-stand-sum")
        defer { try? FileManager.default.removeItem(at: directory) }
        let carrier = LateCarrier()
        let stats = ListeningStatsStore(carrier: carrier, database: database,
                                        history: ListeningStatsSyncTests.RecordingHistory())
        stats.start()
        let title = "rss:first-stand:same"
        stats.addSeconds(30, itemId: title)
        stats.flush()
        await stats.awaitPendingWrites()
        let today = try #require(stats.ownData.secondsPerDay.first { $0.value == 30 }?.key, "the precondition: one day counted")

        carrier.held[SyncHistoryStore.deviceId] = ListeningStatsData(secondsPerDay: [today: 900], secondsPerItem: [title: 900])
        carrier.hasDeliveredFirst = true
        carrier.onChange?()
        await stats.awaitPendingWrites()
        #expect(stats.ownData.secondsPerDay[today] == 930, "the same day before and after")
        #expect(stats.ownData.secondsPerItem[title] == 930, "the same title before and after")
    }

    /// A fresh start, held, takes the first carrier's pot back as a sum and
    /// publishes; the write has not landed, so the rows still count as
    /// fresh, and the store takes another carrier holding the same history.
    /// Returns the store and the day counted.
    private func secondCarrierAfterSum(firstPot: (String) -> ListeningStatsData?,
                                       secondPot: (String) -> ListeningStatsData,
                                       name: String) throws -> (ListeningStatsStore, String, URL) {
        let (database, directory) = try Self.freshDatabase(name)
        let first = LateCarrier()
        let stats = ListeningStatsStore(carrier: first, database: database,
                                        history: ListeningStatsSyncTests.RecordingHistory())
        stats.start()
        stats.addSeconds(30, itemId: "rss:first-stand:same")
        let today = try #require(stats.ownData.secondsPerDay.first { $0.value == 30 }?.key, "the precondition: one day counted")
        first.held[SyncHistoryStore.deviceId] = firstPot(today)
        first.hasDeliveredFirst = true
        first.onChange?()
        #expect(!first.published.isEmpty, "the precondition: the first carrier got the pot")

        let second = LateCarrier()
        stats.follow(second, signedIn: true, by: "witness")
        second.held[SyncHistoryStore.deviceId] = secondPot(today)
        second.hasDeliveredFirst = true
        second.onChange?()
        return (stats, today, directory)
    }

    @Test("after the first publish no hold adds any more: a second carrier with the same day counts it once")
    func theSumRunsBeforeTheFirstPublishOnly() async throws {
        let title = "rss:first-stand:same"
        let history = { (day: String) in ListeningStatsData(secondsPerDay: [day: 900], secondsPerItem: [title: 900]) }
        let (stats, today, directory) = try secondCarrierAfterSum(firstPot: history, secondPot: history,
                                                                 name: "first-stand-twice")
        defer { try? FileManager.default.removeItem(at: directory) }
        await stats.awaitPendingWrites()
        #expect(stats.ownData.secondsPerDay[today] == 930, "the day counts once, not 1830")
        #expect(stats.ownData.secondsPerItem[title] == 930, "the title counts once, not 1830")
    }

    /// The publish after the sum waits: the stock belongs to another account
    /// than the one signed in, and the shelf the handing over writes to is
    /// not writable. The sum stands in the stock all the same, so the second
    /// carrier's pot with the same history is not added again.
    @Test("if the publish after the sum holds because the owner waits, the next carrier does not add again")
    func aWaitingOwnerKeepsTheSumOnce() async throws {
        let (database, directory) = try Self.freshDatabase("first-stand-owner")
        defer { try? FileManager.default.removeItem(at: directory) }
        let shelf = try #require(database.restingShelf)
        try shelf.setHolding(.init(owner: "account-a"), of: "stats")
        let manager = FileManager.default
        let locked = [shelf.directory.appendingPathComponent("stats"), shelf.directory]
        for folder in locked { try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path) }
        defer { for folder in locked { try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) } }

        let first = LateCarrier()
        let stats = ListeningStatsStore(carrier: first, database: database,
                                        history: ListeningStatsSyncTests.RecordingHistory(),
                                        identity: { "account-b" }, shelf: shelf)
        stats.start()
        let title = "rss:first-stand:same"
        stats.addSeconds(30, itemId: title)
        let today = try #require(stats.ownData.secondsPerDay.first { $0.value == 30 }?.key, "the precondition: one day counted")
        let history = ListeningStatsData(secondsPerDay: [today: 900], secondsPerItem: [title: 900])
        first.held[SyncHistoryStore.deviceId] = history
        first.hasDeliveredFirst = true
        first.onChange?()
        #expect(stats.ownData.secondsPerDay[today] == 930, "the precondition: the sum")
        #expect(first.published.isEmpty, "the precondition: the publish waits for the owner")

        let second = LateCarrier()
        stats.follow(second, signedIn: true, by: "witness")
        second.held[SyncHistoryStore.deviceId] = history
        second.hasDeliveredFirst = true
        second.onChange?()
        await stats.awaitPendingWrites()
        #expect(stats.ownData.secondsPerDay[today] == 930, "the day counts once, not 1830")
        #expect(stats.ownData.secondsPerItem[title] == 930, "the title counts once, not 1830")
    }

    @Test("an empty first pot: after the publish the second carrier takes the maximum, this run drops out on a shared day")
    func anEmptyFirstPotTakesTheLargerValueLater() async throws {
        let title = "rss:first-stand:same"
        let (stats, today, directory) = try secondCarrierAfterSum(
            firstPot: { _ in nil },
            secondPot: { day in ListeningStatsData(secondsPerDay: [day: 900], secondsPerItem: [title: 900]) },
            name: "first-stand-empty")
        defer { try? FileManager.default.removeItem(at: directory) }
        await stats.awaitPendingWrites()
        // Chosen: the sum would be right only while the second carrier holds
        // nothing of this run; a switch back to the first would count it twice.
        #expect(stats.ownData.secondsPerDay[today] == 900, "the larger value, this run's 30 s are under it")
        #expect(stats.ownData.secondsPerItem[title] == 900)
    }

    /// The planned end never comes here, so only the question at the next
    /// pause can end the hold.
    @Test("a carrier that cannot say whether it read holds the pot only until the limit")
    func theWaitEndsAtItsLimit() async throws {
        let (database, directory) = try Self.freshDatabase("first-stand-limit")
        defer { try? FileManager.default.removeItem(at: directory) }
        let carrier = LateCarrier()
        carrier.saysFirstRead = false
        let limit = Duration.milliseconds(200)
        let stats = ListeningStatsStore(carrier: carrier, database: database,
                                        history: ListeningStatsSyncTests.RecordingHistory(),
                                        firstStandLimit: limit, planLimit: { _, _ in })
        let started = ContinuousClock.now
        stats.start()
        stats.addSeconds(30, itemId: "rss:first-stand:limit")
        await eventually("a pause after the limit publishes") {
            stats.flush()
            return !carrier.published.isEmpty
        }
        let published = try #require(carrier.firstPublish)
        #expect(published - started >= limit, "the hold ended before its limit: \(published - started)")
        #expect(carrier.published.last?.secondsPerItem["rss:first-stand:limit"] == 30, "the next pause after the limit publishes")
    }

    /// The limit ends the hold by itself, without a write or a change of the
    /// far side after it: the hold plans its limit, and the witness moves
    /// the planner on instead of waiting on the clock.
    @Test("the limit ends the hold by itself, with no write and no change after it")
    func theLimitEndsTheHoldByItself() async throws {
        let (database, directory) = try Self.freshDatabase("first-stand-planned")
        defer { try? FileManager.default.removeItem(at: directory) }
        let carrier = LateCarrier()
        carrier.saysFirstRead = false
        var planned: [(Duration, @MainActor () -> Void)] = []
        let stats = ListeningStatsStore(carrier: carrier, database: database,
                                        history: ListeningStatsSyncTests.RecordingHistory(),
                                        firstStandLimit: .seconds(3600),
                                        planLimit: { duration, run in planned.append((duration, run)) })
        stats.start()
        stats.addSeconds(30, itemId: "rss:first-stand:planned")
        stats.flush()
        #expect(carrier.published.isEmpty, "the precondition: held at first")
        #expect(planned.map(\.0) == [.seconds(3600)], "the hold planned no limit: \(planned.map(\.0))")
        for (_, run) in planned { run() }
        await stats.awaitPendingWrites()
        #expect(carrier.published.last?.secondsPerItem["rss:first-stand:planned"] == 30,
                "the limit came and the pot was not published")
    }

    /// The service does not answer for longer than the limit: the pot from
    /// before is unread, so nothing is written over it, however long it takes.
    @Test("a carrier that says when it read is waited for past the limit, and the pot from before is added then")
    func noAnswerPublishesNothing() async throws {
        let (database, directory) = try Self.freshDatabase("first-stand-silent")
        defer { try? FileManager.default.removeItem(at: directory) }
        let carrier = LateCarrier()
        var planned: [@MainActor () -> Void] = []
        let stats = ListeningStatsStore(carrier: carrier, database: database,
                                        history: ListeningStatsSyncTests.RecordingHistory(),
                                        firstStandLimit: .zero, planLimit: { _, run in planned.append(run) })
        stats.start()
        stats.addSeconds(30, itemId: "rss:first-stand:new")
        for run in planned { run() }
        stats.flush()
        stats.cloudChanged()
        await stats.awaitPendingWrites()
        #expect(carrier.published.isEmpty, "the small pot went out over an unread one: \(carrier.published)")

        carrier.held[SyncHistoryStore.deviceId] = Self.old
        carrier.hasDeliveredFirst = true
        carrier.onChange?()
        await stats.awaitPendingWrites()
        let sent = try #require(carrier.published.last)
        #expect(sent.secondsPerItem["rss:first-stand:old"] == 900 && sent.secondsPerItem["rss:first-stand:new"] == 30)
    }

    /// The first run ends before the far side answered. Its rows are known at
    /// the next start, which must not take them for the whole device.
    @Test("the wait outlives the process: the next start holds too and adds the pot from before once")
    func theWaitOutlivesTheProcess() async throws {
        let (database, directory) = try Self.freshDatabase("first-stand-restart")
        defer { try? FileManager.default.removeItem(at: directory) }
        let shelf = try #require(database.restingShelf)
        let title = "rss:first-stand:same"
        func store(_ carrier: LateCarrier) -> ListeningStatsStore {
            ListeningStatsStore(carrier: carrier, database: database,
                                history: ListeningStatsSyncTests.RecordingHistory(), shelf: shelf, planLimit: { _, _ in })
        }
        let silent = LateCarrier()
        let first = store(silent)
        first.start()
        first.addSeconds(30, itemId: title)
        first.flush()
        await first.awaitPendingWrites()
        #expect(silent.published.isEmpty, "the precondition: nothing went out")

        let carrier = LateCarrier()
        let second = store(carrier)
        #expect(second.ownData.secondsPerItem[title] == 30, "the precondition: the rows are known")
        second.start()
        second.flush()
        #expect(carrier.published.isEmpty, "the second start published over an unread pot: \(carrier.published)")
        carrier.held[SyncHistoryStore.deviceId] = ListeningStatsData(secondsPerDay: ["2026-01-02": 900], secondsPerItem: [title: 900])
        carrier.hasDeliveredFirst = true
        carrier.onChange?()
        await second.awaitPendingWrites()
        #expect(carrier.published.last?.secondsPerItem[title] == 930, "\(carrier.published)")

        let again = LateCarrier()
        again.held[SyncHistoryStore.deviceId] = carrier.published.last
        again.hasDeliveredFirst = true
        let third = store(again)
        third.start()
        await third.awaitPendingWrites()
        #expect(third.ownData.secondsPerItem[title] == 930, "the pot was counted again: \(third.ownData)")
    }

    @Test("an account that comes with nothing resting here: its pot from before is read before this device writes under it")
    func aNewAccountsPotIsReadFirst() async throws {
        let (database, directory) = try Self.freshDatabase("first-stand-account")
        defer { try? FileManager.default.removeItem(at: directory) }
        var scope = "account-a"
        let first = LateCarrier()
        first.hasDeliveredFirst = true
        let stats = ListeningStatsStore(carrier: first, database: database,
                                        history: ListeningStatsSyncTests.RecordingHistory(),
                                        identity: { scope }, shelf: database.restingShelf, planLimit: { _, _ in })
        stats.start()
        stats.addSeconds(30, itemId: "rss:first-stand:a")
        stats.flush()
        await stats.awaitPendingWrites()

        scope = "account-b"
        stats.followOwner(previous: "account-a")
        let second = LateCarrier()
        stats.follow(second, signedIn: true, identityChanged: true, by: "witness")
        stats.flush()
        #expect(second.published.isEmpty, "a pot went out over the account's unread one: \(second.published)")
        second.held[SyncHistoryStore.deviceId] = Self.old
        second.hasDeliveredFirst = true
        second.onChange?()
        await stats.awaitPendingWrites()
        #expect(second.published.last == Self.old, "the account's pot is not what it was: \(second.published)")
        #expect(stats.ownData.secondsPerItem["rss:first-stand:a"] == 30, "the device's rows lost a second")
    }

    @Test("a pot that arrives after the limit is taken in, the larger value per key, and is no other device writing")
    func aPotAfterTheLimitIsTakenIn() async throws {
        let (database, directory) = try Self.freshDatabase("first-stand-after")
        defer { try? FileManager.default.removeItem(at: directory) }
        let carrier = LateCarrier()
        carrier.saysFirstRead = false
        var planned: [@MainActor () -> Void] = []
        var left = false
        let stats = ListeningStatsStore(carrier: carrier, database: database,
                                        history: ListeningStatsSyncTests.RecordingHistory(),
                                        planLimit: { _, run in planned.append(run) },
                                        deviceIds: StatsDeviceIds(lasting: { "dev-own" }, leave: { left = true; return true }))
        stats.start()
        stats.addSeconds(30, itemId: "rss:first-stand:new")
        for run in planned { run() }
        #expect(carrier.published.last?.secondsPerItem["rss:first-stand:new"] == 30, "the precondition: the limit let the pot out")
        carrier.held["dev-own"] = carrier.published.last
        stats.cloudChanged()

        carrier.held["dev-own"] = Self.old
        carrier.hasDeliveredFirst = true
        carrier.onChange?()
        await stats.awaitPendingWrites()
        let sent = try #require(carrier.published.last)
        #expect(sent.secondsPerItem["rss:first-stand:old"] == 900 && sent.secondsPerItem["rss:first-stand:new"] == 30)
        #expect(!left, "the own pot from before counted as another device's")
    }

    /// Both tables read, one row does not decode: the stock is a part. The
    /// pot from before still holds what the row held, so it is waited for,
    /// and the whole goes out; the row never decodes, and nothing may stand
    /// still for it.
    @Test("a row that does not decode: the pot from before is read first, its value counts, and the pot goes out")
    func aSkippedRowTakesItsValueFromThePot() async throws {
        let (database, directory) = try Self.freshDatabase("first-stand-skipped")
        defer { try? FileManager.default.removeItem(at: directory) }
        let connection = try database.connection()
        _ = try await KeyedRowStore<String>(connection: connection, table: .statsItem)
            .apply(previous: [:], current: ["rss:first-stand:old": "not a number"])
        _ = try await KeyedRowStore<Int>(connection: connection, table: .statsDay)
            .apply(previous: [:], current: ["2026-01-02": 960])
        _ = try await connection.checkpoint()
        let carrier = LateCarrier()
        let stats = ListeningStatsStore(carrier: carrier, database: database,
                                        history: ListeningStatsSyncTests.RecordingHistory(), planLimit: { _, _ in })
        #expect(stats.startMissedRows && stats.ownData.secondsPerDay["2026-01-02"] == 960, "the precondition: a part was read")
        stats.start()
        stats.addSeconds(30, itemId: "rss:first-stand:new")
        stats.flush()
        await stats.awaitPendingWrites()
        #expect(carrier.published.isEmpty, "a part of this device went out as its whole pot: \(carrier.published)")

        carrier.held[SyncHistoryStore.deviceId] = Self.old
        carrier.hasDeliveredFirst = true
        carrier.onChange?()
        await stats.awaitPendingWrites()
        let sent = try #require(carrier.published.last, "a row that never decodes holds the pot for good")
        #expect(sent.secondsPerItem["rss:first-stand:old"] == 900, "the unread row's value is lost")
        #expect(sent.secondsPerDay["2026-01-02"] == 960, "the larger value counts")
        #expect(sent.secondsPerItem["rss:first-stand:new"] == 30)
        let again = ListeningStatsStore(carrier: LateCarrier(), database: database,
                                        history: ListeningStatsSyncTests.RecordingHistory())
        #expect(!again.startMissedRows && again.ownData.secondsPerItem["rss:first-stand:old"] == 900, "the row stays unread")
    }

    /// The title whose row does not decode is heard before the answer: the
    /// seconds take the row's place, and the next start reads every row. It
    /// still has to know that the pot from before holds more.
    @Test("a row that does not decode is heard on before the answer: the next start waits too, and the pot's value counts")
    func aSkippedRowHeardOnWaitsOverTheRestart() async throws {
        let (database, directory, _) = try await skippedRow("first-stand-skipped-heard")
        defer { try? FileManager.default.removeItem(at: directory) }
        let shelf = try #require(database.restingShelf)
        let title = "rss:first-stand:old"
        func store(_ carrier: LateCarrier) -> ListeningStatsStore {
            ListeningStatsStore(carrier: carrier, database: database,
                                history: ListeningStatsSyncTests.RecordingHistory(), shelf: shelf, planLimit: { _, _ in })
        }
        let silent = LateCarrier()
        let first = store(silent)
        #expect(first.startMissedRows, "the precondition: a row was missed")
        first.start()
        first.addSeconds(30, itemId: title)
        first.flush()
        await first.awaitPendingWrites()
        #expect(silent.published.isEmpty, "the precondition: nothing went out")
        #expect(try await titleRow(database) == JSONEncoder().encode(30), "the precondition: the seconds took the row's place")

        let carrier = LateCarrier()
        let second = store(carrier)
        #expect(!second.startMissedRows, "the precondition: every row decodes now")
        second.start()
        second.flush()
        await second.awaitPendingWrites()
        #expect(carrier.published.isEmpty, "a few seconds went out over an unread pot: \(carrier.published)")
        carrier.held[SyncHistoryStore.deviceId] = Self.old
        carrier.hasDeliveredFirst = true
        carrier.onChange?()
        await second.awaitPendingWrites()
        #expect(carrier.published.last?.secondsPerItem[title] == 900, "\(carrier.published)")
        #expect(try await titleRow(database) == JSONEncoder().encode(900), "the value does not land")
    }

    /// A database whose one title row does not decode, and its bytes.
    private func skippedRow(_ name: String) async throws -> (MaerDatabase, URL, Data) {
        let (database, directory) = try Self.freshDatabase(name)
        let connection = try database.connection()
        _ = try await KeyedRowStore<String>(connection: connection, table: .statsItem)
            .apply(previous: [:], current: ["rss:first-stand:old": "not a number"])
        _ = try await connection.checkpoint()
        return (database, directory, try JSONEncoder().encode("not a number"))
    }

    private func titleRow(_ database: MaerDatabase) async throws -> Data? {
        try await database.connection().query("SELECT payload FROM stats_item WHERE key = 'rss:first-stand:old'").first?["payload"]?.data
    }

    @Test("before the pot's value takes the place of a row that does not decode, the row's bytes lie aside")
    func theUnreadBytesGoAsideFirst() async throws {
        let (database, directory, bytes) = try await skippedRow("first-stand-aside")
        defer { try? FileManager.default.removeItem(at: directory) }
        let carrier = LateCarrier()
        carrier.held[SyncHistoryStore.deviceId] = Self.old
        carrier.hasDeliveredFirst = true
        let stats = ListeningStatsStore(carrier: carrier, database: database,
                                        history: ListeningStatsSyncTests.RecordingHistory())
        stats.start()
        await stats.awaitPendingWrites()
        #expect(try await titleRow(database) == JSONEncoder().encode(900), "the precondition: the value took the row's place")
        let shelf = try #require(database.restingShelf)
        let aside = try shelf.rest(ListeningStatsStore.UnreadRows.self, of: ListeningStatsStore.unreadFamily, owner: "device")
        #expect(aside?.items == ["rss:first-stand:old": bytes], "the row was replaced and its bytes are gone")
    }

    @Test("bytes that cannot be laid aside: the row stays as it is, the other rows and the pot go; once it can, the value lands")
    func aRowThatCannotGoAsideStays() async throws {
        let (database, directory, bytes) = try await skippedRow("first-stand-aside-fails")
        defer { try? FileManager.default.removeItem(at: directory) }
        let shelf = try #require(database.restingShelf)
        let manager = FileManager.default
        try manager.createDirectory(at: shelf.directory, withIntermediateDirectories: true)
        try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: shelf.directory.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shelf.directory.path) }
        let carrier = LateCarrier()
        carrier.held[SyncHistoryStore.deviceId] = Self.old
        carrier.hasDeliveredFirst = true
        let stats = ListeningStatsStore(carrier: carrier, database: database,
                                        history: ListeningStatsSyncTests.RecordingHistory())
        stats.start()
        stats.addSeconds(30, itemId: "rss:first-stand:new")
        stats.flush()
        await stats.awaitPendingWrites()
        #expect(try await titleRow(database) == bytes, "the row was replaced although its bytes lie nowhere else")
        let reader = try #require(try database.readerNow())
        #expect(try KeyedRowStore<Int>.loadNow(table: .statsItem, reader: reader).rows["rss:first-stand:new"] == 30,
                "one row that stays holds the others back")
        #expect(carrier.published.last?.secondsPerItem["rss:first-stand:old"] == 900, "the pot waits for the row")

        try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shelf.directory.path)
        stats.flush()
        await stats.awaitPendingWrites()
        #expect(try await titleRow(database) == JSONEncoder().encode(900), "the value never lands")
        let aside = try shelf.rest(ListeningStatsStore.UnreadRows.self, of: ListeningStatsStore.unreadFamily, owner: "device")
        #expect(aside?.items == ["rss:first-stand:old": bytes])
    }

    @Test("a row that does not decode and a far side without a pot: what was read goes out")
    func aSkippedRowWithoutAPotHoldsNothing() async throws {
        let (database, directory) = try Self.freshDatabase("first-stand-skipped-none")
        defer { try? FileManager.default.removeItem(at: directory) }
        let connection = try database.connection()
        _ = try await KeyedRowStore<String>(connection: connection, table: .statsItem)
            .apply(previous: [:], current: ["rss:first-stand:old": "not a number"])
        _ = try await connection.checkpoint()
        let carrier = LateCarrier()
        carrier.hasDeliveredFirst = true
        let stats = ListeningStatsStore(carrier: carrier, database: database,
                                        history: ListeningStatsSyncTests.RecordingHistory())
        #expect(stats.startMissedRows, "the precondition: a row was missed")
        stats.start()
        stats.addSeconds(30, itemId: "rss:first-stand:new")
        stats.flush()
        #expect(carrier.published.last?.secondsPerItem["rss:first-stand:new"] == 30)
        await stats.awaitPendingWrites()
    }

    /// Signed out of the service, the store goes back to iCloud, where this
    /// device's pot from before the sign-in still stands.
    @Test("back from the service: the own pot at the other carrier is read before it is written, the larger value counts")
    func theWayBackReadsFirst() async throws {
        let (database, directory) = try Self.freshDatabase("first-stand-back")
        defer { try? FileManager.default.removeItem(at: directory) }
        var scope: String? = "account-a"
        let service = LateCarrier(ofService: true)
        service.hasDeliveredFirst = true
        let stats = ListeningStatsStore(carrier: service, database: database,
                                        history: ListeningStatsSyncTests.RecordingHistory(),
                                        identity: { scope }, shelf: database.restingShelf, planLimit: { _, _ in })
        stats.start()
        stats.addSeconds(30, itemId: "rss:first-stand:new")
        stats.flush()
        await stats.awaitPendingWrites()

        scope = nil
        let back = LateCarrier()
        stats.follow(back, signedIn: false, by: "witness")
        stats.flush()
        #expect(back.published.isEmpty, "a pot went out over an unread one: \(back.published)")
        back.held[SyncHistoryStore.deviceId] = Self.old
        back.hasDeliveredFirst = true
        back.onChange?()
        await stats.awaitPendingWrites()
        let sent = try #require(back.published.last)
        #expect(sent.secondsPerItem["rss:first-stand:old"] == 900 && sent.secondsPerItem["rss:first-stand:new"] == 30)
        #expect(stats.ownData.secondsPerItem["rss:first-stand:old"] == 900, "the device's rows lack its own listening")
    }

    /// Two accounts were here: the device's rows hold both, the ledger parts
    /// them, and the pot at iCloud is of neither. It is no row of the account
    /// that holds the device, and it does not shrink either.
    @Test("back from the service after two accounts: the pot there keeps its seconds, the account's totals take none of them, also after a restart")
    func theWayBackMixesNoAccounts() async throws {
        let (database, directory) = try Self.freshDatabase("first-stand-back-two")
        defer { try? FileManager.default.removeItem(at: directory) }
        var scope: String? = "account-a"
        let service = LateCarrier(ofService: true)
        service.hasDeliveredFirst = true
        let stats = ListeningStatsStore(carrier: service, database: database,
                                        history: ListeningStatsSyncTests.RecordingHistory(),
                                        identity: { scope }, shelf: database.restingShelf, planLimit: { _, _ in })
        stats.start()
        stats.addSeconds(100, itemId: "rss:first-stand:a")
        stats.flush()
        scope = "account-b"
        stats.followOwner(previous: "account-a")
        stats.addSeconds(30, itemId: "rss:first-stand:b")
        stats.flush()
        await stats.awaitPendingWrites()
        let rows = stats.ownData
        #expect(stats.ownerPot.secondsPerItem == ["rss:first-stand:b": 30], "the precondition: B's totals")

        func answers(_ carrier: LateCarrier) {
            carrier.held[SyncHistoryStore.deviceId] = Self.old
            carrier.hasDeliveredFirst = true
        }
        scope = nil
        let back = LateCarrier()
        answers(back)
        stats.follow(back, signedIn: false, by: "witness")
        await stats.awaitPendingWrites()
        #expect(back.published.last?.secondsPerItem == ["rss:first-stand:old": 900, "rss:first-stand:b": 30], "\(back.published)")
        #expect(stats.ownData == rows, "a pot of nobody here went into the rows")
        #expect(stats.ownerPot.secondsPerItem == ["rss:first-stand:b": 30])

        let later = LateCarrier()
        answers(later)
        let again = ListeningStatsStore(carrier: later, database: database,
                                        history: ListeningStatsSyncTests.RecordingHistory(),
                                        identity: { scope }, shelf: database.restingShelf, planLimit: { _, _ in })
        again.start()
        #expect(later.published.last?.secondsPerItem["rss:first-stand:old"] == 900, "the next start shrank the pot: \(later.published)")
        await again.awaitPendingWrites()
    }

    /// The answer of iCloud in between says nothing about the pot at the
    /// service: that one is still unread when the same account comes back.
    @Test("an account whose pot stayed unread signs out and in again in one run: its pot is read before it is written")
    func anotherCarriersAnswerIsNotThisOnes() async throws {
        let (database, directory) = try Self.freshDatabase("first-stand-again")
        defer { try? FileManager.default.removeItem(at: directory) }
        var scope: String? = nil
        let start = LateCarrier()
        start.hasDeliveredFirst = true
        let stats = ListeningStatsStore(carrier: start, database: database,
                                        history: ListeningStatsSyncTests.RecordingHistory(),
                                        identity: { scope }, shelf: database.restingShelf, planLimit: { _, _ in })
        stats.start()
        stats.addSeconds(30, itemId: "rss:first-stand:new")
        stats.flush()
        await stats.awaitPendingWrites()

        scope = "account-a"
        stats.followOwner(previous: nil)
        let silent = LateCarrier(ofService: true)
        stats.follow(silent, signedIn: true, by: "witness")
        stats.flush()
        #expect(silent.published.isEmpty, "the precondition: the service is silent and nothing went out")

        scope = nil
        let cloud = LateCarrier()
        cloud.hasDeliveredFirst = true
        stats.follow(cloud, signedIn: false, by: "witness")
        await stats.awaitPendingWrites()

        scope = "account-a"
        stats.followOwner(previous: "account-a")
        let service = LateCarrier()
        service.held[SyncHistoryStore.deviceId] = Self.old
        service.hasDeliveredFirst = true
        stats.follow(service, signedIn: true, by: "witness")
        await stats.awaitPendingWrites()
        let sent = try #require(service.published.first)
        #expect(sent.secondsPerItem["rss:first-stand:old"] == 900, "the unread pot was written over: \(sent)")
        #expect(sent.secondsPerItem["rss:first-stand:new"] == 30)
    }

    /// The rows are counted before and after the sign-in, the app ends
    /// before the service answers: nothing of them was published anywhere.
    @Test("a fresh install that signs in and ends before the answer adds the pot from before, not the larger value", arguments: [false, true])
    func aSignInKeepsTheSum(rowsLandedBefore: Bool) async throws {
        let (database, directory) = try Self.freshDatabase("first-stand-sign-in-\(rowsLandedBefore)")
        defer { try? FileManager.default.removeItem(at: directory) }
        var scope: String? = nil
        let title = "rss:first-stand:same"
        func store(_ carrier: LateCarrier) -> ListeningStatsStore {
            ListeningStatsStore(carrier: carrier, database: database, history: ListeningStatsSyncTests.RecordingHistory(),
                                identity: { scope }, shelf: database.restingShelf, planLimit: { _, _ in })
        }
        let first = store(LateCarrier())
        first.start()
        if rowsLandedBefore {
            first.addSeconds(30, itemId: title)
            await first.awaitPendingWrites()
        }
        scope = "account-a"
        first.followOwner(previous: nil)
        first.follow(LateCarrier(), signedIn: true, by: "witness")
        if !rowsLandedBefore { first.addSeconds(30, itemId: title) }
        first.flush()
        await first.awaitPendingWrites()

        let service = LateCarrier()
        service.held[SyncHistoryStore.deviceId] = ListeningStatsData(secondsPerDay: ["2026-01-02": 900], secondsPerItem: [title: 900])
        service.hasDeliveredFirst = true
        let second = store(service)
        #expect(second.ownData.secondsPerItem[title] == 30, "the precondition: the rows are known")
        second.start()
        await second.awaitPendingWrites()
        #expect(service.published.last?.secondsPerItem[title] == 930, "\(service.published)")
    }

    @Test("a held start that takes a carrier which delivered already: the pot is added once, the old hold does not add it again", arguments: [false, true])
    func aHoldEndsWithItsCarrier(rowsLanded: Bool) async throws {
        let (database, directory) = try Self.freshDatabase("first-stand-switch-\(rowsLanded)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let title = "rss:first-stand:same"
        let stats = ListeningStatsStore(carrier: LateCarrier(), database: database,
                                        history: ListeningStatsSyncTests.RecordingHistory(),
                                        shelf: database.restingShelf, planLimit: { _, _ in })
        stats.start()
        stats.addSeconds(30, itemId: title)
        if rowsLanded { await stats.awaitPendingWrites() }
        let next = LateCarrier()
        next.held[SyncHistoryStore.deviceId] = ListeningStatsData(secondsPerDay: ["2026-01-02": 900], secondsPerItem: [title: 900])
        next.hasDeliveredFirst = true
        stats.follow(next, signedIn: true, by: "witness")
        #expect(next.published.last?.secondsPerItem[title] == 930, "\(next.published)")
        stats.flush()
        stats.cloudChanged()
        await stats.awaitPendingWrites()
        #expect(stats.ownData.secondsPerItem[title] == 930, "the pot was added twice: \(stats.ownData)")
        #expect(stats.ownData.secondsPerDay["2026-01-02"] == 900)
    }

    /// The rows took one pot in and went out with it. That the account had
    /// signed in before, over rows published nowhere, no longer counts: the
    /// same listening stands in its pot too.
    @Test("a pot taken in at one carrier: the account's pot with the same listening is not added after a restart")
    func aPotIsAddedOnceForTheDevice() async throws {
        let (database, directory) = try Self.freshDatabase("first-stand-once")
        defer { try? FileManager.default.removeItem(at: directory) }
        var scope: String? = "account-a"
        let title = "rss:first-stand:same"
        let history = ListeningStatsData(secondsPerDay: ["2026-01-02": 900], secondsPerItem: [title: 900])
        func store(_ carrier: LateCarrier) -> ListeningStatsStore {
            ListeningStatsStore(carrier: carrier, database: database, history: ListeningStatsSyncTests.RecordingHistory(),
                                identity: { scope }, shelf: database.restingShelf, planLimit: { _, _ in })
        }
        let first = store(LateCarrier(ofService: true))
        first.start()
        first.followOwner(previous: nil)
        first.addSeconds(30, itemId: title)
        first.flush()
        await first.awaitPendingWrites()

        scope = nil
        let cloud = LateCarrier()
        cloud.held[SyncHistoryStore.deviceId] = history
        cloud.hasDeliveredFirst = true
        first.follow(cloud, signedIn: false, by: "witness")
        await first.awaitPendingWrites()
        let once = try #require(cloud.published.last?.secondsPerItem[title])
        #expect(once == 930, "the precondition: the pot of iCloud is in the rows")

        scope = "account-a"
        first.followOwner(previous: "account-a")
        let silent = LateCarrier()
        first.follow(silent, signedIn: true, by: "witness")
        first.flush()
        await first.awaitPendingWrites()
        #expect(silent.published.isEmpty, "the precondition: the service is still silent")

        let service = LateCarrier()
        service.held[SyncHistoryStore.deviceId] = history
        service.hasDeliveredFirst = true
        let second = store(service)
        second.start()
        await second.awaitPendingWrites()
        #expect(service.published.last?.secondsPerItem[title] == once, "the same listening counts twice: \(service.published)")
    }

    @Test("the pot kept beside another account's totals moves with the Navidrome titles")
    func thePotBesideMovesWithTheTitles() async throws {
        let (database, directory) = try Self.freshDatabase("first-stand-beside-move")
        defer { try? FileManager.default.removeItem(at: directory) }
        let shelf = try #require(database.restingShelf)
        try shelf.lay(ListeningStatsStore.Ledger(since: ListeningStatsData(secondsPerItem: ["rss:first-stand:a": 100])),
                      of: "statsLedger", owner: "device")
        let earlier = ListeningStatsStore(carrier: LateCarrier(), database: database,
                                          history: ListeningStatsSyncTests.RecordingHistory(), shelf: shelf)
        earlier.addSeconds(130, itemId: "rss:first-stand:a")
        await earlier.awaitPendingWrites()

        let carrier = LateCarrier()
        carrier.held[SyncHistoryStore.deviceId] = ListeningStatsData(secondsPerDay: ["2026-01-02": 900], secondsPerItem: ["sub:song:old": 900])
        carrier.hasDeliveredFirst = true
        let stats = ListeningStatsStore(carrier: carrier, database: database,
                                        history: ListeningStatsSyncTests.RecordingHistory(), shelf: shelf)
        stats.start()
        #expect(carrier.published.last?.secondsPerItem["sub:song:old"] == 900, "the precondition: the pot goes out beside")
        #expect(await stats.rekeyItems { $0 == "sub:song:old" ? "sub:song:new" : $0 } != nil)
        stats.flush()
        let sent = try #require(carrier.published.last)
        #expect(sent.secondsPerItem["sub:song:new"] == 900 && sent.secondsPerItem["sub:song:old"] == nil, "\(sent)")
        await stats.awaitPendingWrites()
    }

    @Test("a pot from before the Navidrome move is taken in under the new titles")
    func anOldPotComesUnderTheNewTitles() async throws {
        let (database, directory) = try Self.freshDatabase("first-stand-renamed")
        defer { try? FileManager.default.removeItem(at: directory) }
        let carrier = LateCarrier()
        let stats = ListeningStatsStore(carrier: carrier, database: database,
                                        history: ListeningStatsSyncTests.RecordingHistory())
        stats.titleNow = { $0 == "sub:song:old" ? "sub:song:new" : $0 }
        carrier.held[SyncHistoryStore.deviceId] = ListeningStatsData(secondsPerDay: ["2026-01-02": 900], secondsPerItem: ["sub:song:old": 900])
        carrier.hasDeliveredFirst = true
        stats.start()
        await stats.awaitPendingWrites()
        #expect(stats.ownData.secondsPerItem == ["sub:song:new": 900], "the title stands under its old id")
        #expect(carrier.published.last?.secondsPerItem == ["sub:song:new": 900])
    }

    @Test("CloudKit: the own record from before is read before the new pot goes out")
    func cloudKitReadsTheOwnRecordFirst() async throws {
        let (database, directory) = try Self.freshDatabase("first-stand-cloud")
        defer { try? FileManager.default.removeItem(at: directory) }
        let name = "first-stand-cloud-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let zone = CloudKitStatsCarrierTests.FakeZone()
        let own = SyncHistoryStore.deviceId
        zone.foreignWrite(CloudStatsRecord(deviceId: own, payload: try MaerSyncStatsWire.encode(Self.old), t: 1))
        let carrier = CloudKitStatsCarrier(database: zone, fallback: KeyValueStatsCarrier(store: InMemoryCloudStore()),
                                           defaults: defaults)
        #expect(!carrier.hasDeliveredFirst, "the precondition: nothing fetched yet")
        let stats = ListeningStatsStore(carrier: carrier, database: database,
                                        history: ListeningStatsSyncTests.RecordingHistory())
        stats.start()
        stats.addSeconds(30, itemId: "rss:first-stand:cloud")
        stats.flush()
        // The start's own round runs in a task of its own; the witness asks
        // again until the published pot stands in the zone.
        func standing() -> ListeningStatsData? {
            zone.records[own].flatMap { MaerSyncStatsWire.decode($0.record.payload) }
        }
        // Before the cloud took the own record once the carrier has a
        // ceiling, and only live items travel; the days travel whole.
        func counted(_ pot: ListeningStatsData?) -> Int {
            (pot?.secondsPerDay ?? [:]).filter { $0.key != "2026-01-02" }.values.reduce(0, +)
        }
        await eventually("this run's listening stands in the zone") {
            await carrier.refresh(by: "witness")
            return counted(standing()) >= 30
        }
        #expect(carrier.hasDeliveredFirst)
        let pot = try #require(standing())
        #expect(pot.secondsPerDay["2026-01-02"] == 900, "the record from before was replaced unread: \(pot.secondsPerDay)")
        #expect(counted(pot) >= 30, "and this run's listening is in it")
    }

    @Test("Mär Sync: the own pot from before is read once, and the next write names its version")
    func theServiceReadsTheOwnPotOnce() async throws {
        let name = "first-stand-service-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let transport = MaerSyncCarrierTests.FakeTransport()
        let stored = transport.foreignWrite(kind: MaerSyncSession.statsKind, scope: "dev-a",
                                            body: try MaerSyncStatsWire.encode(Self.old))
        let access = MaerSyncAccess(baseURL: URL(string: "https://sync.example.test")!, token: "a-token")
        let session = MaerSyncSession(transport: transport, announcer: MaerSyncCarrierTests.FakeAnnouncer(),
                                      access: { access }, deviceId: { "dev-a" }, defaults: defaults)
        let carrier = MaerSyncStatsCarrier(session: session)
        carrier.start {}
        #expect(!carrier.hasDeliveredFirst, "the precondition: not listed yet")
        await session.refresh(by: "witness")
        #expect(carrier.hasDeliveredFirst)
        #expect(carrier.pots()["dev-a"] == Self.old, "the own pot from before is read")
        var grown = Self.old
        grown.secondsPerItem["rss:first-stand:service"] = 30
        carrier.publish(grown, deviceId: "dev-a", by: "witness")
        await session.refresh(by: "witness")
        let write = try #require(transport.writes.last { $0.kind == MaerSyncSession.statsKind })
        #expect(write.ifMatch == stored, "the write names the version it read")
    }

    @Test("the key store: the iCloud store waits for its notice, one in memory does not")
    func theKeyValueStoreWaitsOnlyForICloud() {
        #expect(KeyValueStatsCarrier(store: InMemoryCloudStore()).hasDeliveredFirst, "a store in memory has no far side")
        #expect(!KeyValueStatsCarrier(store: NSUbiquitousKeyValueStore.default).hasDeliveredFirst,
                "the iCloud store has delivered nothing before its change note")
    }

    /// The days did not read and the titles did: the stock is a part, and
    /// sent as this device's pot it took its days from every other device.
    @Test("a start that read one of its two tables publishes nothing until the other one reads, then the whole pot")
    func aHalfReadStartPublishesNoPart() async throws {
        let (database, directory) = try Self.freshDatabase("first-stand-half")
        defer { try? FileManager.default.removeItem(at: directory) }
        let connection = try database.connection()
        _ = try await KeyedRowStore<Int>(connection: connection, table: .statsItem).replaceAll(["rss:first-stand:old": 900])
        try await connection.execute("CREATE TABLE stats_day (other TEXT)")
        try await connection.execute("INSERT INTO stats_day (other) VALUES ('x')")
        _ = try await connection.checkpoint()
        let carrier = LateCarrier()
        carrier.hasDeliveredFirst = true
        let stats = ListeningStatsStore(carrier: carrier, database: database,
                                        history: ListeningStatsSyncTests.RecordingHistory(),
                                        deviceIds: StatsDeviceIds(lasting: { "dev-own" }, leave: { true }))
        #expect(stats.ownData.secondsPerItem["rss:first-stand:old"] == 900, "the precondition: the titles read")
        stats.start()
        stats.addSeconds(30, itemId: "rss:first-stand:new")
        stats.flush()
        await stats.awaitPendingWrites()
        #expect(carrier.published.isEmpty, "a part of this device went out as its whole pot: \(carrier.published)")

        try await connection.execute("DROP TABLE stats_day")
        _ = try await KeyedRowStore<Int>(connection: connection, table: .statsDay).replaceAll(["2026-01-02": 900])
        stats.flush()
        await stats.awaitPendingWrites()
        let sent = try #require(carrier.published.last, "the pot stays back after the days read")
        #expect(sent.secondsPerDay["2026-01-02"] == 900 && sent.secondsPerItem["rss:first-stand:old"] == 900)
        #expect(sent.secondsPerItem["rss:first-stand:new"] == 30, "what this run counted is missing")
    }

    /// A fresh install ends before the answer, and at the next start the days
    /// do not read. No pot can be taken in then, so the start still owes it
    /// once the days read, whether the answer came before or comes after.
    @Test("a half read start keeps the pot from before owed: after the read it is waited for and added", arguments: [false, true])
    func aHalfReadStartStillOwesThePot(answeredAtStart: Bool) async throws {
        let (database, directory) = try Self.freshDatabase("first-stand-half-owed")
        defer { try? FileManager.default.removeItem(at: directory) }
        let shelf = try #require(database.restingShelf)
        let title = "rss:first-stand:new"
        func store(_ carrier: LateCarrier) -> ListeningStatsStore {
            ListeningStatsStore(carrier: carrier, database: database,
                                history: ListeningStatsSyncTests.RecordingHistory(), shelf: shelf, planLimit: { _, _ in },
                                deviceIds: StatsDeviceIds(lasting: { "dev-own" }, leave: { true }))
        }
        let silent = LateCarrier()
        let first = store(silent)
        first.start()
        first.addSeconds(30, itemId: title)
        first.flush()
        await first.awaitPendingWrites()
        #expect(silent.published.isEmpty, "the precondition: nothing went out")
        let days = first.ownData.secondsPerDay

        let connection = try database.connection()
        try await connection.execute("DROP TABLE stats_day")
        try await connection.execute("CREATE TABLE stats_day (other TEXT)")
        try await connection.execute("INSERT INTO stats_day (other) VALUES ('x')")
        _ = try await connection.checkpoint()
        let before = ListeningStatsData(secondsPerDay: ["2026-01-02": 1800],
                                        secondsPerItem: ["rss:first-stand:old": 900, title: 900])
        let carrier = LateCarrier()
        if answeredAtStart {
            carrier.held["dev-own"] = before
            carrier.hasDeliveredFirst = true
        }
        let second = store(carrier)
        #expect(second.ownData == ListeningStatsData(secondsPerDay: [:], secondsPerItem: [title: 30]),
                "the precondition: the titles read, the days did not")
        second.start()
        second.addSeconds(30, itemId: title)
        second.flush()
        await second.awaitPendingWrites()
        #expect(carrier.published.isEmpty, "a part of this device went out as its whole pot: \(carrier.published)")

        try await connection.execute("DROP TABLE stats_day")
        _ = try await KeyedRowStore<Int>(connection: connection, table: .statsDay).replaceAll(days)
        second.flush()
        await second.awaitPendingWrites()
        if !answeredAtStart {
            #expect(carrier.published.isEmpty, "the small pot went out over an unread one: \(carrier.published)")
            carrier.held["dev-own"] = before
            carrier.hasDeliveredFirst = true
            carrier.onChange?()
            await second.awaitPendingWrites()
        }
        let sent = try #require(carrier.published.last, "the pot stays back after the days read")
        #expect(sent.secondsPerDay["2026-01-02"] == 1800 && sent.secondsPerItem["rss:first-stand:old"] == 900,
                "the pot from before was replaced: \(sent)")
        #expect(sent.secondsPerItem[title] == 960, "the rows held this device's own counting alone, so both add up")
        #expect(carrier.published.allSatisfy { $0.secondsPerItem["rss:first-stand:old"] == 900 },
                "a smaller pot went out in between: \(carrier.published)")
    }
}
#endif
