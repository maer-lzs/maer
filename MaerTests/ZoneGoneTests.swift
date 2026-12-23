// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import CloudKit
@testable import Maer

/// When the person deletes the app's iCloud data, the zones go. CloudKit
/// then answers with `zoneNotFound` or `userDeletedZone`. That is a failure
/// of its own, no transport failure: each carrier makes the zone again on
/// its next pass and asks from the start.
@MainActor
struct ZoneGoneTests {
    @Test("the table: a gone zone is its own failure, the other codes stay what they were")
    func theTable() {
        #expect(CloudZoneFailures.failure(from: CKError(.zoneNotFound)) == .zoneGone)
        #expect(CloudZoneFailures.failure(from: CKError(.userDeletedZone)) == .zoneGone)
        #expect(CloudZoneFailures.failure(from: CKError(.changeTokenExpired)) == .tokenExpired)
        #expect(CloudZoneFailures.failure(from: CKError(.notAuthenticated)) == .noAccount)
        #expect(CloudZoneFailures.failure(from: CKError(.networkFailure)) == .transport("ck \(CKError.Code.networkFailure.rawValue)"))
    }

    @Test("stand carrier: after the zone is gone the next pass makes it again and sends what waits")
    func theStandZoneIsMadeAgain() async {
        let name = "zone-gone-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let db = CloudKitStandCarrierTests.FakeDatabase()
        let carrier = CloudKitStandCarrier(database: db, fallback: KeyValueStandCarrier(cloud: InMemoryCloudStore(), spacingSeconds: 0),
                                           defaults: defaults)
        carrier.start {}
        carrier.write(upserts: ["rss:a": [10, 1_000]], removing: [], by: "play")
        await carrier.refresh(by: "tick")
        #expect(db.zoneEnsured == 1, "the precondition: one zone made")

        db.failNextModify = .zoneGone
        carrier.write(upserts: ["rss:b": [20, 2_000]], removing: [], by: "play")
        await carrier.refresh(by: "gone")
        await carrier.refresh(by: "again")
        #expect(db.zoneEnsured == 2, "the zone was not made again")
        #expect(db.records["rss:b"] != nil, "what waited was not sent")
        #expect(defaults.data(forKey: CloudKitStandCarrier.tokenKey) != nil, "the fetch from the start set no new token")
    }

    @Test("forgetting a gone zone: not made, no token, no subscription, in memory and in the defaults; other keys stay")
    func forgettingAZone() {
        let name = "zone-forget-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(Data([1]), forKey: "tokenKey")
        defaults.set(true, forKey: "subscribedKey")
        defaults.set(true, forKey: "otherKey")
        var zoneReady = true
        var token: Data? = Data([1])
        var subscribed = true
        CloudZoneForgetting.forget(zoneReady: &zoneReady, token: &token, subscribed: &subscribed,
                                   defaults: defaults, tokenKey: "tokenKey", subscribedKey: "subscribedKey",
                                   family: "TEST", by: "witness")
        #expect(!zoneReady)
        #expect(token == nil)
        #expect(!subscribed)
        #expect(defaults.object(forKey: "tokenKey") == nil)
        #expect(defaults.object(forKey: "subscribedKey") == nil)
        #expect(defaults.bool(forKey: "otherKey"), "a key of something else went")
    }

    private struct Unfetched: Error {}

    @Test("a pull with a record that could not be fetched is no pull: the token stays where it was")
    func anUnfetchedRecordHoldsTheToken() {
        let whole: [Result<Int, any Error>] = [.success(1), .success(2)]
        let torn: [Result<Int, any Error>] = [.success(1), .failure(Unfetched()), .success(3)]
        #expect(CloudZoneFailures.firstFetchFailure(whole) == nil)
        #expect(CloudZoneFailures.firstFetchFailure(torn) is Unfetched, "a skipped record never comes back once the token moved past it")
    }

    private func stand(_ id: String, _ entry: [Double]) -> (value: CloudStandRecord, record: CKRecord) {
        let value = CloudStandRecord(itemId: id, entry: entry, tombstone: false)
        let record = CKRecord(recordType: CloudStandCodec.recordType,
                              recordID: CKRecord.ID(recordName: CloudStandCodec.recordName(for: value)))
        CloudStandCodec.fill(record, with: value)
        return (value, record)
    }

    @Test("a page with a record that could not be fetched throws and never asks for the token; a whole page carries records, deletions and token")
    func aTornPageTakesNoToken() throws {
        let first = stand("rss:a", [10, 1_000, 60]), second = stand("rss:b", [20, 2_000, 60])
        var tokensAsked = 0
        let token: () throws -> Data = { tokensAsked += 1; return Data([7]) }

        #expect(throws: Unfetched.self) {
            try CKStandDatabase.page(records: [.success(first.record), .failure(Unfetched()), .success(second.record)],
                                     deleted: [], token: token, moreComing: false)
        }
        #expect(tokensAsked == 0, "the token moved past a record that never came")

        let whole = try CKStandDatabase.page(records: [.success(first.record), .success(second.record)],
                                             deleted: ["gone"], token: token, moreComing: true)
        #expect(whole.changed == [first.value, second.value])
        #expect(whole.deletedRecordNames == ["gone"] && whole.token == Data([7]) && whole.moreComing)
    }

    /// The round is the one way every carrier hears of a gone zone.
    @Test("a round that hears its zone is gone holds nothing of it, and the next run makes the zone and asks for the push again")
    func aGoneZoneStartsTheRoundOver() async {
        let own = OwnDefaults()
        defer { own.remove() }
        let zone = CloudKitStandCarrierTests.FakeDatabase()
        let round = CloudZoneRound(database: zone, defaults: own.defaults, tokenKey: "token", subscribedKey: "subscribed",
                                   family: "TEST", fallbackName: "pot")
        await round.run(by: "first", waiting: "", steps: [{
            _ = await round.pull(by: "first", waiting: "", restart: {}, take: { _ in })
            round.noteToken()
        }])
        #expect(round.zoneReady && round.token != nil && own.defaults.bool(forKey: "subscribed"), "the precondition: a zone in use")
        #expect(own.defaults.data(forKey: "token") != nil, "the precondition: a kept token")

        round.note(CloudStandFailure.zoneGone, by: "witness", waiting: "")
        #expect(!round.zoneReady && round.token == nil && !round.fellBack)
        #expect(own.defaults.object(forKey: "token") == nil && own.defaults.object(forKey: "subscribed") == nil)

        await round.run(by: "again", waiting: "", steps: [])
        #expect(zone.zoneEnsured == 2, "the zone was not made again")
        #expect(zone.subscriptions == 2, "the push went with the zone and was not asked for again")
    }
}
#endif
