// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import CloudKit
import Foundation
import Testing
@testable import Maer

/// What the shared round owes every CloudKit carrier: what waited is
/// compared before it goes out, a pull from the start is whole or none, an
/// open account question is no "no account", another account gets nothing
/// of the one before, a refusal is said, and the change token is kept only
/// over rows that landed.
@MainActor
struct CloudZoneRoundTests {
    private func suite() -> (UserDefaults, String) {
        let name = "cloud-round-\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    private func stands(_ db: CloudKitStandCarrierTests.FakeDatabase, _ defaults: UserDefaults,
                        rows: CarrierStandRows? = nil) -> CloudKitStandCarrier {
        CloudKitStandCarrier(database: db, fallback: KeyValueStandCarrier(cloud: InMemoryCloudStore(), spacingSeconds: 0),
                             defaults: defaults, rows: rows)
    }

    private func choices(_ zone: CloudKitChoiceCarrierTests.FakeZone, _ defaults: UserDefaults) -> CloudKitChoiceCarrier {
        CloudKitChoiceCarrier(database: zone, fallback: KeyValueChoiceCarrier(store: InMemoryCloudStore()), defaults: defaults)
    }

    private func playlists(_ zone: CloudKitPlaylistCarrierTests.FakeZone, _ defaults: UserDefaults) -> CloudKitPlaylistCarrier {
        CloudKitPlaylistCarrier(database: zone, fallback: KeyValuePlaylistCarrier(store: InMemoryCloudStore()), defaults: defaults)
    }

    private func choice(_ key: String, _ value: String, _ t: Double) -> CloudChoiceRecord {
        CloudChoiceRecord(key: key, payload: CloudChoicePayload.encode(.string(value)), t: t, tombstone: false)
    }

    private func list(_ id: String, _ items: [String], _ t: Double) -> (MaerPlaylistMerge.Entry, CloudPlaylistRecord) {
        let entry = MaerPlaylistMerge.Entry(name: id, updatedAt: t, itemIds: items, device: "phone")
        return (entry, CloudPlaylistRecord(listId: id, payload: MaerPlaylistEntryWire.encode(entry), t: t, tombstone: false))
    }

    // MARK: - What waited is compared first

    @Test("a choice that waited does not go over a newer one in the cloud, a newer one that waited goes out",
          arguments: ["round", "new process"])
    func aWaitingChoiceIsComparedFirst(sentBy way: String) async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let zone = CloudKitChoiceCarrierTests.FakeZone()
        var carrier = choices(zone, defaults)
        await carrier.refresh(by: "witness")
        zone.refuseEveryModify = .transport("offline")
        carrier.storeBlob(["sort.books": UserChoiceEntry(value: .string("title"), t: 2000).plist,
                           "sort.podcasts": UserChoiceEntry(value: .string("newest"), t: 9000).plist])
        await carrier.refresh(by: "tick")
        zone.foreignWrite(choice("sort.books", "author", 5000))
        zone.foreignWrite(choice("sort.podcasts", "name", 5000))
        zone.refuseEveryModify = nil
        if way == "new process" {
            carrier.stop()
            carrier = choices(zone, defaults)
        }
        await carrier.refresh(by: "send")
        #expect(zone.record(forKey: "sort.books") == choice("sort.books", "author", 5000), "the older choice went over the newer one")
        #expect(!zone.saves.joined().contains { $0.key == "sort.books" })
        #expect(UserChoiceEntry.from(plist: carrier.loadBlob()["sort.books"])?.value == .string("author"))
        #expect(zone.record(forKey: "sort.podcasts") == choice("sort.podcasts", "newest", 9000), "the newer choice that waited did not go out")
    }

    @Test("a playlist that waited does not go over a newer one in the cloud, a newer one that waited goes out",
          arguments: ["round", "new process"])
    func aWaitingPlaylistIsComparedFirst(sentBy way: String) async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let zone = CloudKitPlaylistCarrierTests.FakeZone()
        var carrier = playlists(zone, defaults)
        await carrier.refresh(by: "witness")
        zone.refuseEveryModify = .transport("offline")
        carrier.store(.init(lists: ["old": list("old", ["jam:1"], 2_000).0, "new": list("new", ["jam:9"], 9_000).0]))
        await carrier.refresh(by: "tick")
        zone.foreignWrite(list("old", ["jam:5"], 5_000).1)
        zone.foreignWrite(list("new", ["jam:5"], 5_000).1)
        zone.refuseEveryModify = nil
        if way == "new process" {
            carrier.stop()
            carrier = playlists(zone, defaults)
        }
        await carrier.refresh(by: "send")
        #expect(zone.records["old"]?.record == list("old", ["jam:5"], 5_000).1, "the older list went over the newer one")
        #expect(!zone.saves.joined().contains { $0.listId == "old" })
        #expect(carrier.held().lists["old"]?.itemIds == ["jam:5"])
        #expect(zone.records["new"]?.record.t == 9_000, "the newer list that waited did not go out")
    }

    // MARK: - The switch

    @Test("a carrier taken over while the switch is off asks nothing until it is on", .ownStores)
    func theSwitchHoldsTheFirstRound() async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let db = CloudKitStandCarrierTests.FakeDatabase()
        let carrier = stands(db, defaults)
        AppStorageKeys.set(false, for: AppStorageKeys.podcastICloudSync)
        carrier.start {}
        // The start's own task was made first, so it has run by the time
        // tasks made after it have.
        for _ in 0..<20 { await Task { @MainActor in }.value }
        #expect(db.pagesAsked == 0 && db.zoneEnsured == 0, "a round ran with the switch off")
        AppStorageKeys.set(true, for: AppStorageKeys.podcastICloudSync)
        await carrier.refresh(by: "switch on")
        #expect(db.pagesAsked > 0, "the switch on asks")
        carrier.stop()
    }

    // MARK: - A pull from the start is whole or none

    @Test("a pull from the start that broke off begins again: a record deleted meanwhile is gone after the next one")
    func aBrokenPullFromTheStartBeginsAgain() async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let db = CloudKitStandCarrierTests.FakeDatabase()
        let carrier = stands(db, defaults)
        db.foreignWrite(CloudStandRecord(itemId: "rss:gone", entry: [1, 1_000], tombstone: false))
        db.foreignWrite(CloudStandRecord(itemId: "rss:stays", entry: [2, 1_000], tombstone: false))
        await carrier.refresh(by: "start")
        #expect(carrier.stands().count == 2, "the precondition: both stand in the image")
        db.version += 1
        db.records["rss:gone"] = nil
        db.deleted["rss:gone"] = db.version
        // The token runs out, the first page from the start comes, the
        // second one does not.
        db.expireTokenOnce = true
        db.morePages = 1
        let asked = db.pagesAsked
        db.onPage = { if db.pagesAsked == asked + 2 { db.failPulls = true } }
        await carrier.refresh(by: "cut")
        #expect(db.pagesAsked == asked + 3, "the precondition: the pull broke off at its second page")
        db.onPage = nil
        db.failPulls = false
        await carrier.refresh(by: "whole")
        #expect(carrier.stands() == ["rss:stays": [2, 1_000]], "a record deleted meanwhile stays in the image for good")
        carrier.stop()
    }

    // MARK: - The account

    @Test("an account question without an answer ends the round, and the next one carries on with the cloud")
    func anUnansweredAccountIsNoMissingOne() async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let db = CloudKitStandCarrierTests.FakeDatabase()
        let carrier = stands(db, defaults)
        db.accountUnsure = true
        await carrier.refresh(by: "tick")
        #expect(!carrier.fellBack, "an open question turned the cloud off for the whole run")
        #expect(db.zoneEnsured == 0, "a round went on without an account")
        db.accountUnsure = false
        db.foreignWrite(CloudStandRecord(itemId: "rss:a", entry: [2, 1_000], tombstone: false))
        await carrier.refresh(by: "tick")
        #expect(carrier.stands()["rss:a"] == [2, 1_000])
        carrier.stop()
    }

    @Test("only a missing or barred account is none; an answer that may change is open")
    func theAccountTable() {
        #expect(CloudAccount.signedIn(.available) == true)
        #expect(CloudAccount.signedIn(.noAccount) == false)
        #expect(CloudAccount.signedIn(.restricted) == false)
        #expect(CloudAccount.signedIn(.couldNotDetermine) == nil)
        #expect(CloudAccount.signedIn(.temporarilyUnavailable) == nil)
        #expect(CloudZoneFailures.failure(from: CKError(.accountTemporarilyUnavailable)) != .noAccount)
        // The question for the account's name that ends in an error.
        #expect(CloudAccount.unanswered(CKError(.notAuthenticated)) == .none, "an account that is barred stays an open question for good")
        #expect(CloudAccount.unanswered(CKError(.networkFailure)) == .unsure)
        #expect(CloudAccount.unanswered(CKError(.accountTemporarilyUnavailable)) == .unsure)
    }

    @Test("another account gets nothing that waited for the one before, and its image and its push start anew",
          arguments: ["same run", "new process"])
    func anotherAccountStartsAnew(seen way: String) async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let first = CloudKitStandCarrierTests.FakeDatabase()
        var carrier = stands(first, defaults)
        await carrier.refresh(by: "start")
        carrier.write(upserts: ["rss:taken": [1, 1_000]], removing: [], by: "play")
        await carrier.refresh(by: "tick")
        first.refuseEveryModify = .transport("offline")
        carrier.write(upserts: ["rss:waits": [2, 2_000]], removing: ["rss:taken"], by: "play")
        await carrier.refresh(by: "tick")
        #expect(first.records["rss:waits"] == nil, "the precondition: the stand waits")
        #expect(first.subscriptions == 1, "the precondition: the push is asked for once")

        // The other account's zone holds the title the removal names.
        let fake = way == "same run" ? first : CloudKitStandCarrierTests.FakeDatabase()
        fake.refuseEveryModify = nil
        fake.records = [:]
        fake.deleted = [:]
        fake.modifies = []
        fake.owner = "account-b"
        fake.foreignWrite(CloudStandRecord(itemId: "rss:taken", entry: [9, 500], tombstone: false))
        let pushes = fake.subscriptions
        if way == "new process" {
            carrier.stop()
            carrier = stands(fake, defaults)
        }
        await carrier.refresh(by: "other account")
        #expect(fake.records["rss:waits"] == nil, "a stand of the account before went to the other one")
        #expect(fake.records["rss:taken"] != nil, "a removal of the account before reached the other one")
        #expect(carrier.stands() == ["rss:taken": [9, 500]], "the image still holds the account before")
        #expect(fake.subscriptions == pushes + 1, "the other account's zone has no push")
        carrier.write(upserts: ["rss:own": [3, 3_000]], removing: [], by: "play")
        await carrier.refresh(by: "tick")
        #expect(fake.records["rss:own"] != nil, "the other account's zone takes nothing")
        carrier.stop()
    }

    @Test("choices and playlists that waited for one account never reach another, and nothing of its image stays")
    func waitingChoicesAndListsStayWithTheirAccount() async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let choiceZone = CloudKitChoiceCarrierTests.FakeZone(), listZone = CloudKitPlaylistCarrierTests.FakeZone()
        let ofChoices = choices(choiceZone, defaults), ofLists = playlists(listZone, defaults)
        await ofChoices.refresh(by: "start")
        await ofLists.refresh(by: "start")
        choiceZone.refuseEveryModify = .transport("offline")
        listZone.refuseEveryModify = .transport("offline")
        ofChoices.storeBlob(["sort.books": UserChoiceEntry(value: .string("title"), t: 2000).plist])
        ofLists.store(.init(lists: ["waits": list("waits", ["jam:1"], 2_000).0]))
        await ofChoices.refresh(by: "tick")
        await ofLists.refresh(by: "tick")
        choiceZone.refuseEveryModify = nil
        listZone.refuseEveryModify = nil
        choiceZone.owner = "account-b"
        listZone.owner = "account-b"
        await ofChoices.refresh(by: "other account")
        await ofLists.refresh(by: "other account")
        #expect(choiceZone.records.isEmpty, "a choice of the account before went to the other one")
        #expect(listZone.records.isEmpty, "a list of the account before went to the other one")
        #expect(ofChoices.loadBlob().isEmpty, "the image still holds choices of the account before")
        #expect(ofLists.held().lists.isEmpty, "the image still holds lists of the account before")
        ofChoices.stop()
        ofLists.stop()
    }

    @Test("under another account the statistics count as unread until its zone was read whole")
    func anotherAccountsPotIsReadFirst() async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let zone = CloudKitStatsCarrierTests.FakeZone()
        let carrier = CloudKitStatsCarrier(database: zone, fallback: KeyValueStatsCarrier(store: InMemoryCloudStore()), defaults: defaults)
        await carrier.refresh(by: "start")
        #expect(carrier.hasDeliveredFirst, "the precondition: the first account's zone was read")
        zone.owner = "account-b"
        var whileAsked: [Bool] = []
        zone.onPage = { whileAsked.append(carrier.hasDeliveredFirst) }
        await carrier.refresh(by: "other account")
        #expect(whileAsked == [false], "the store writes its pot over one of the other account it never read")
        #expect(carrier.hasDeliveredFirst)
        zone.onPage = nil
        carrier.stop()
    }

    @Test("an account that changes between two batches ends the send: the rest was not meant for the other one")
    func aSendEndsAtTheChangeOfAccount() async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let db = CloudKitStandCarrierTests.FakeDatabase()
        let accounts = CloudAccountWatch()
        let carrier = CloudKitStandCarrier(database: db, fallback: KeyValueStandCarrier(cloud: InMemoryCloudStore(), spacingSeconds: 0),
                                           defaults: defaults, accounts: accounts)
        await carrier.refresh(by: "start")
        db.holdNextModify = true
        let many = Dictionary(uniqueKeysWithValues: (0...CloudStandLimits.batch).map { ("rss:\($0)", [1.0, 1_000]) })
        carrier.write(upserts: many, removing: [], by: "play")
        await db.modifyHeld()
        accounts.noteChange()
        db.owner = "account-b"
        db.records = [:]
        db.releaseModify()
        await carrier.refresh(by: "other account")
        #expect(db.modifies.count == 1, "the second batch of one account went to the other")
        carrier.stop()
    }

    @Test("a page asked while the account changes is not taken")
    func aPullEndsAtTheChangeOfAccount() async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let db = CloudKitStandCarrierTests.FakeDatabase()
        db.foreignWrite(CloudStandRecord(itemId: "rss:a", entry: [2, 1_000], tombstone: false))
        let accounts = CloudAccountWatch()
        let round = CloudZoneRound<CloudStandRecord>(database: db, defaults: defaults, tokenKey: "t", subscribedKey: "s", family: "STAND",
                                   fallbackName: "pot", accounts: accounts)
        db.onPage = { accounts.noteChange() }
        var taken = 0
        await round.run(by: "witness", waiting: "", steps: [{
            let end = await round.pull(by: "witness", waiting: "", restart: {}) { _ in taken += 1 }
            if case .whole = end { Issue.record("the pull counts as whole") }
        }])
        #expect(taken == 0, "a page of one account went into the image of the other")
        #expect(round.token == nil, "the token of one account stands for the other")
    }

    @Test("a changed account holds a send until the round looked who is signed in")
    func aChangedAccountHoldsASend() async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let db = CloudKitStandCarrierTests.FakeDatabase()
        let accounts = CloudAccountWatch()
        let round = CloudZoneRound<CloudStandRecord>(database: db, defaults: defaults, tokenKey: "t", subscribedKey: "s", family: "STAND",
                                   fallbackName: "pot", accounts: accounts)
        await round.run(by: "witness", waiting: "", steps: [])
        #expect(round.zoneReady)
        accounts.noteChange()
        #expect(!round.zoneReady, "a send goes out to an account nobody looked at")
        await round.run(by: "witness", waiting: "", steps: [])
        #expect(round.zoneReady)
    }

    // MARK: - A refusal is said

    @Test("full storage and an answer that stays are told apart from a broken line")
    func theRefusals() {
        #expect(CloudZoneFailures.failure(from: CKError(.quotaExceeded)) == .full)
        for code in [CKError.Code.permissionFailure, .invalidArguments, .serverRejectedRequest, .badContainer] {
            #expect(CloudZoneFailures.failure(from: CKError(code)) == .refused(code.rawValue, "ck \(code.rawValue)"), "\(code.rawValue)")
        }
        for code in [CKError.Code.networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited, .zoneBusy] {
            #expect(CloudZoneFailures.failure(from: CKError(code)) == .transport("ck \(code.rawValue)"), "\(code.rawValue)")
        }
    }

    @Test("a refused write reaches the one who says it, a broken line does not")
    func aRefusedWriteIsSaid() async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let heard = Heard()
        let round = CloudZoneRound<CloudStandRecord>(database: CloudKitStandCarrierTests.FakeDatabase(), defaults: defaults, tokenKey: "t",
                                   subscribedKey: "s", family: "STAND", fallbackName: "pot", onRefusal: { heard.failures.append($0) })
        round.noteUnsent(CloudStandFailure.full, by: "witness", waiting: "")
        round.noteUnsent(CloudStandFailure.refused(12, "ck 12"), by: "witness", waiting: "")
        #expect(heard.failures.contains(.full))
        #expect(heard.failures.contains(.refused(12, "ck 12")))
        #expect(CloudQuotaWatch.sentence(for: .transport("ck 4")) == nil)
        #expect(CloudQuotaWatch.sentence(for: .full) != nil)
        #expect(CloudQuotaWatch.sentence(for: .refused(12, "ck 12"))?.hasSuffix("(12)") == true)
    }

    @Test("a pull that is refused says nothing about a write")
    func aRefusedPullIsNoRefusedWrite() async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let heard = Heard()
        let zone = CloudKitChoiceCarrierTests.FakeZone()
        zone.refuseEveryPage = .refused(12, "ck 12")
        let round = CloudZoneRound<CloudChoiceRecord>(database: zone, defaults: defaults, tokenKey: "t", subscribedKey: "s",
                                   family: "CHOICE", fallbackName: "store", onRefusal: { heard.failures.append($0) })
        await round.run(by: "witness", waiting: "", steps: [{
            _ = await round.pull(by: "witness", waiting: "", restart: {}) { _ in }
        }])
        #expect(zone.askedSince.count == 1, "the precondition: the page was asked")
        #expect(heard.failures.isEmpty, "a failed read stands in the history as a refused write")
    }

    @MainActor private final class Heard { var failures: [CloudStandFailure] = [] }

    @Test("a refusal six observers bring stands once in the sync history, and again only after the silence")
    func oneRefusalIsOneEntry() async {
        let history = SyncHistoryStore(database: MaerDatabase(path: FileManager.default.temporaryDirectory
            .appendingPathComponent("refusals-\(UUID().uuidString).db").path))
        let now = Date()
        for second in 0..<6 { CloudQuotaWatch.record("full", into: history, now: now.addingTimeInterval(Double(second))) }
        #expect(history.entries.count == 1, "one refusal stands \(history.entries.count) times in the history")
        CloudQuotaWatch.record("another", into: history, now: now)
        #expect(history.entries.count == 2, "another refusal is its own entry")
        CloudQuotaWatch.record("full", into: history, now: now.addingTimeInterval(CloudQuotaWatch.silence + 10))
        #expect(history.entries.count == 3, "a refusal that goes on is said again")
        await history.awaitPendingWrites()
    }

    // MARK: - The token stands over rows that landed

    @Test("rows that did not land keep no change token: after a restart the records come again")
    func theTokenWaitsForTheRows() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("rows-\(UUID().uuidString).db").path
        let database = MaerDatabase(path: path)
        let connection = try database.connection()
        _ = try await KeyedRowStore<[Double]>(connection: connection, table: .carrierStand)
        try await connection.execute("CREATE TRIGGER full BEFORE INSERT ON carrier_stand BEGIN SELECT RAISE(ABORT, 'full'); END")
        let db = CloudKitStandCarrierTests.FakeDatabase()
        db.foreignWrite(CloudStandRecord(itemId: "rss:a", entry: [2, 1_000], tombstone: false))

        let first = stands(db, defaults, rows: CarrierStandRows(database: database, defaults: defaults))
        await first.refresh(by: "start")
        #expect(first.stands()["rss:a"] == [2, 1_000], "the precondition: the record came")
        #expect(defaults.data(forKey: CloudKitStandCarrier.tokenKey) == nil, "the token says this device has what its rows do not hold")
        first.stop()

        try await connection.execute("DROP TRIGGER full")
        let rows = CarrierStandRows(database: MaerDatabase(path: path), defaults: defaults)
        let second = stands(db, defaults, rows: rows)
        #expect(second.stands()["rss:a"] == nil, "the precondition: the rows lost the record")
        await second.refresh(by: "start")
        #expect(second.stands()["rss:a"] == [2, 1_000], "a record whose row did not land never comes back")
        #expect(defaults.data(forKey: CloudKitStandCarrier.tokenKey) != nil, "rows that landed keep the token")
        second.stop()
    }
}
#endif
