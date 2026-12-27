// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import CloudKit
import Foundation
@testable import Maer

/// The CloudKit carrier for the choices over a fake zone: the blob is
/// folded into records once and then only read; `loadBlob()` presents the
/// cloud with the blob beside it, per key the newer moment; `storeBlob()`
/// writes the difference, a dropped key leaves the cloud, a clear travels
/// as a tombstone record; a foreign device's record arrives by token and
/// wakes the runner; no account means the key-value carrier does the whole
/// job; a refused write stays queued and survives the restart.
@MainActor
struct CloudKitChoiceCarrierTests {
    @MainActor
    final class FakeZone: CloudZoneDatabase {
        typealias Value = CloudChoiceRecord
        var available = true
        var records: [String: (record: CloudChoiceRecord, version: Int)] = [:]
        var deleted: [String: Int] = [:]
        var version = 0
        var refuseEveryModify: CloudStandFailure?
        let hold = ModifyHold()
        var saves: [[CloudChoiceRecord]] = []
        /// Every record name a write deleted, in order.
        var deletes: [String] = []
        var modifies = 0
        var zoneEnsured = 0
        /// The next write meets a zone the person deleted.
        var goneOnce = false
        /// The token the last question for changes carried.
        var askedSince: [Data?] = []
        var onAccount: (@MainActor () -> Void)?
        var expireTokenOnce = false

        /// The name of the account signed in.
        var owner = "account-a"
        /// The account question has no answer now.
        var accountUnsure = false
        func account() async -> CloudAccount {
            if let onAccount { onAccount() }
            if accountUnsure { return .unsure }
            return available ? .available(owner: owner) : .none
        }
        func ensureZone() async throws { zoneEnsured += 1 }
        func ensureSubscription() async throws {}
        /// Runs while a page is asked: the window in which a stop lands
        /// inside the loop over the pages.
        var onPage: (@MainActor () -> Void)?
        var refuseEveryPage: CloudStandFailure?
        /// How many pages still follow the next one.
        var morePages = 0
        func changes(since token: Data?) async throws -> CloudZoneChanges<CloudChoiceRecord> {
            askedSince.append(token)
            if let onPage { onPage() }
            if let failure = refuseEveryPage { throw failure }
            if expireTokenOnce, token != nil {
                expireTokenOnce = false
                throw CloudStandFailure.tokenExpired
            }
            let since = token.flatMap { Int(String(decoding: $0, as: UTF8.self)) } ?? -1
            var out = CloudZoneChanges<CloudChoiceRecord>()
            out.changed = records.values.filter { $0.version > since }.map(\.record)
            // A pull from the start names no deletions, as the zone does.
            out.deletedRecordNames = token == nil ? [] : deleted.filter { $0.value > since }.map(\.key)
            out.token = Data(String(version).utf8)
            out.moreComing = morePages > 0
            morePages = max(0, morePages - 1)
            return out
        }
        func create(_ value: CloudChoiceRecord) async throws -> Bool {
            try await modify(save: [value], delete: [])
            return true
        }
        func modify(save: [CloudChoiceRecord], delete recordNames: [String]) async throws {
            await hold.enter()
            if let failure = refuseEveryModify { throw failure }
            if goneOnce { goneOnce = false; throw CloudStandFailure.zoneGone }
            saves.append(save)
            modifies += 1
            for record in save {
                version += 1
                records[CloudStandNaming.recordName(for: record.key)] = (record, version)
            }
            for name in recordNames {
                version += 1
                records[name] = nil
                deleted[name] = version
                deletes.append(name)
            }
        }
        func foreignWrite(_ record: CloudChoiceRecord) {
            version += 1
            records[CloudStandNaming.recordName(for: record.key)] = (record, version)
        }
        func record(forKey key: String) -> CloudChoiceRecord? {
            records[CloudStandNaming.recordName(for: key)]?.record
        }
    }

    private func suite() -> (UserDefaults, String) {
        let name = "cloud-choice-\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    private func carrier(_ zone: FakeZone, _ defaults: UserDefaults,
                         store: InMemoryCloudStore = InMemoryCloudStore()) -> CloudKitChoiceCarrier {
        CloudKitChoiceCarrier(database: zone, fallback: KeyValueChoiceCarrier(store: store), defaults: defaults)
    }

    private func entries(_ blob: [String: Any]) -> [String: UserChoiceEntry] {
        var out: [String: UserChoiceEntry] = [:]
        for (key, raw) in blob { if let entry = UserChoiceEntry.from(plist: raw) { out[key] = entry } }
        return out
    }

    private var sample: [String: Any] {
        ["sort.books": UserChoiceEntry(value: .string("title"), t: 1000).plist,
         "playbackRate.a": UserChoiceEntry(value: .double(1.25), t: 2000).plist,
         "cleared": UserChoiceEntry(value: nil, t: 3000).plist]
    }

    @Test("the blob is folded into records once, then only read; the mirror carries value and tombstone")
    func theBlobIsFoldedOnce() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let zone = FakeZone()
        let store = InMemoryCloudStore()
        store.set(sample, forKey: KeyValueChoiceCarrier.blobKey)
        let carrier = carrier(zone, defaults, store: store)
        #expect(carrier.name == "cloudkit migrating")

        await carrier.refresh(by: "witness")
        #expect(zone.records.count == 3, "a value, a rate and a tombstone became records")
        #expect(zone.record(forKey: "cleared")?.tombstone == true)
        #expect(zone.record(forKey: "sort.books")?.tombstone == false)
        #expect(entries(carrier.loadBlob()) == entries(sample))
        #expect(carrier.name == "cloudkit")

        // A second round writes nothing: the mirror already holds the fold.
        let before = zone.modifies
        await carrier.refresh(by: "again")
        #expect(zone.modifies == before)
    }

    @Test("store writes only the difference; a dropped key leaves the cloud; a foreign record wakes the runner")
    func storeWritesTheDifference() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let zone = FakeZone()
        let carrier = carrier(zone, defaults)
        var woken = 0
        carrier.start { woken += 1 }
        await carrier.refresh(by: "witness")

        carrier.storeBlob(sample)
        await carrier.refresh(by: "settle")
        #expect(zone.records.count == 3)
        let modifiesAfterFirst = zone.modifies

        // The same blob again: nothing differs, nothing is written.
        carrier.storeBlob(sample)
        await carrier.refresh(by: "same")
        #expect(zone.modifies == modifiesAfterFirst)

        // A changed value, a cleared key, and a rate the cap dropped.
        var next = sample
        next["sort.books"] = UserChoiceEntry(value: .string("author"), t: 4000).plist
        next["radio.fav"] = UserChoiceEntry(value: nil, t: 4500).plist
        next["playbackRate.a"] = nil
        carrier.storeBlob(next)
        await carrier.refresh(by: "settle")
        #expect(zone.record(forKey: "sort.books")?.t == 4000)
        #expect(zone.record(forKey: "radio.fav")?.tombstone == true)
        #expect(zone.record(forKey: "playbackRate.a") == nil, "the dropped rate left the cloud")
        #expect(zone.deleted[CloudStandNaming.recordName(for: "playbackRate.a")] != nil)
        #expect(entries(carrier.loadBlob())["playbackRate.a"] == nil, "and the mirror does not bring it back")

        // Another device writes a key; the next round takes it and wakes.
        let wokenBefore = woken
        zone.foreignWrite(CloudChoiceRecord(key: "sort.podcasts", payload: CloudChoicePayload.encode(.string("newest")),
                                            t: 5000, tombstone: false))
        await carrier.refresh(by: "tick")
        #expect(entries(carrier.loadBlob())["sort.podcasts"]?.value == .string("newest"))
        #expect(woken > wokenBefore)
    }

    /// An entry of an unknown kind that came from the key-value blob (or the
    /// service) has no record payload, so the store makes no record for it.
    /// Read as "the runner dropped it", its record would leave the cloud,
    /// and that record is a newer device's statement.
    @Test("an entry of an unknown kind without a record payload does not delete the record")
    func anUnknownEntryWithoutAPayloadDeletesNoRecord() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let zone = FakeZone()
        let carrier = carrier(zone, defaults)
        await carrier.refresh(by: "witness")
        let held = CloudChoiceRecord(key: "sort.books", payload: CloudChoicePayload.encode(.string("title")),
                                     t: 1000, tombstone: false)
        zone.foreignWrite(held)
        await carrier.refresh(by: "fetch")
        #expect(entries(carrier.loadBlob())["sort.books"]?.value == .string("title"), "the precondition: the mirror holds the record")

        // The blob as the runner hands it back: the key carries a newer
        // entry of an unknown kind in the key-value form, and a second key
        // the runner really dropped is gone.
        let unknown: [String: Any] = ["sort.books": ["t": 9000.0, "v": Date()]]
        #expect(CloudKitChoiceCarrier.records(for: unknown).isEmpty, "the precondition: no record is made for it")
        carrier.storeBlob(unknown)
        await carrier.refresh(by: "settle")
        #expect(zone.record(forKey: "sort.books") == held, "the record stays as the other device wrote it")
        #expect(zone.deleted[CloudStandNaming.recordName(for: "sort.books")] == nil, "no removal went out")

        // The rule, pure: a held key is neither saved nor removed, a dropped
        // key still leaves.
        let dropped = CloudChoiceRecord(key: "playbackRate.a", payload: CloudChoicePayload.encode(.double(1.5)),
                                        t: 500, tombstone: false)
        let changes = CloudKitChoiceCarrier.changes(desired: [:], mirror: ["sort.books": held, "playbackRate.a": dropped],
                                                    held: CloudKitChoiceCarrier.heldAsTheyAre(in: unknown),
                                                    known: ["sort.books", "playbackRate.a"])
        #expect(changes.save.isEmpty)
        #expect(changes.remove == ["playbackRate.a"], "\(changes.remove)")
    }

    /// A fetch over several pages puts each page into the mirror at once.
    /// When it does not finish, or the person changes something while it
    /// runs, the runner stores a state that never held those keys: they
    /// are not its to remove.
    @Test("what an unfinished fetch put into the mirror never becomes a deletion; a key the runner held does")
    func whatAnUnfinishedFetchBroughtIsNeverARemoval() {
        func record(_ key: String) -> CloudChoiceRecord {
            CloudChoiceRecord(key: key, payload: CloudChoicePayload.encode(.double(1.5)), t: 500, tombstone: false)
        }
        // The first page of a fetch stands in the mirror; the runner holds
        // one key of its own and stores it.
        let mirror = ["playbackRate.a": record("playbackRate.a"), "playbackRate.b": record("playbackRate.b"),
                      "own": record("own")]
        let unfinished = CloudKitChoiceCarrier.changes(desired: ["own": record("own")], mirror: mirror,
                                                       held: [], known: ["own"])
        #expect(unfinished.remove.isEmpty, "keys the runner never held go out as removals: \(unfinished.remove.sorted())")
        #expect(unfinished.save.isEmpty)
        // After the fetch ran to its end the runner knows them: a key it
        // then drops leaves the cloud as before.
        let settled = CloudKitChoiceCarrier.changes(desired: ["own": record("own"), "playbackRate.a": record("playbackRate.a")],
                                                    mirror: mirror, held: [],
                                                    known: ["own", "playbackRate.a", "playbackRate.b"])
        #expect(settled.remove == ["playbackRate.b"], "\(settled.remove.sorted())")
    }

    @Test("a key of a pull that broke off stays in the cloud when the runner stores without it; after a whole pull the same store removes it")
    func theCarrierKnowsAKeyOnlyAfterAWholeFetch() async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let zone = FakeZone()
        let carrier = carrier(zone, defaults)
        await carrier.refresh(by: "witness")
        // Another device's choice comes with the first of two pages, the
        // second one is never answered.
        zone.foreignWrite(choice("sort.books", "title", 1000))
        zone.morePages = 1
        let asked = zone.askedSince.count
        zone.onPage = { if zone.askedSince.count == asked + 2 { zone.refuseEveryPage = .transport("cut") } }
        await carrier.refresh(by: "cut")
        #expect(zone.askedSince.count == asked + 2, "the precondition: the pull broke off at its second page")
        #expect(entries(carrier.loadBlob())["sort.books"]?.value == .string("title"), "the precondition: the first page stands in the image")
        carrier.storeBlob(podcastsOnly)
        await carrier.refresh(by: "settle")
        #expect(zone.record(forKey: "sort.podcasts") != nil, "the precondition: the store went out")
        #expect(zone.record(forKey: "sort.books") != nil, "a key the runner never held left the cloud")

        zone.onPage = nil
        zone.refuseEveryPage = nil
        await carrier.refresh(by: "whole")
        carrier.storeBlob(podcastsOnly)
        await carrier.refresh(by: "settle")
        #expect(zone.deletes == [CloudStandNaming.recordName(for: "sort.books")], "a key the runner held and dropped stays in the cloud")
    }

    /// The same entry in the service's form: after a switch from the Mär
    /// sync service to iCloud the blob carries an unknown value as the
    /// service's tag (`rawWire`), not as an unknown "v". It is held too.
    @Test("an entry of an unknown kind in the service's form does not delete the record either")
    func anUnknownEntryInTheServiceFormDeletesNoRecord() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let zone = FakeZone()
        let carrier = carrier(zone, defaults)
        await carrier.refresh(by: "witness")
        let held = CloudChoiceRecord(key: "sort.books", payload: CloudChoicePayload.encode(.string("title")),
                                     t: 1000, tombstone: false)
        zone.foreignWrite(held)
        await carrier.refresh(by: "fetch")
        #expect(entries(carrier.loadBlob())["sort.books"]?.value == .string("title"), "the precondition: the mirror holds the record")

        let fromService: [String: Any] = ["sort.books": ["t": 9000.0, UserChoiceEntry.rawWireKey: ["z": "neu"]]]
        #expect(UserChoiceEntry.from(plist: fromService["sort.books"])?.unknownKind == true,
                "the precondition: the service's tag reads as an unknown kind")
        #expect(CloudKitChoiceCarrier.records(for: fromService).isEmpty, "the precondition: no record is made for it")
        #expect(CloudKitChoiceCarrier.heldAsTheyAre(in: fromService) == ["sort.books"], "the service form is held")
        carrier.storeBlob(fromService)
        await carrier.refresh(by: "settle")
        #expect(zone.record(forKey: "sort.books") == held, "the record stays as the other device wrote it")
        #expect(zone.deleted[CloudStandNaming.recordName(for: "sort.books")] == nil, "no removal went out")
    }

    @Test("a capped key does not come back from the frozen blob; what an older build writes afterwards arrives")
    func aPrunedKeyDoesNotReturnFromTheFrozenBlob() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let zone = FakeZone()
        let store = InMemoryCloudStore()
        // The premise: the blob holds three rates BEFORE the first round, so
        // the fold has them and the blob stays frozen with them.
        let rates: [String: Any] = ["playbackRate.a": UserChoiceEntry(value: .double(1.0), t: 100).plist,
                                    "playbackRate.b": UserChoiceEntry(value: .double(1.25), t: 200).plist,
                                    "playbackRate.c": UserChoiceEntry(value: .double(1.5), t: 300).plist]
        store.set(rates, forKey: KeyValueChoiceCarrier.blobKey)
        let carrier = carrier(zone, defaults, store: store)
        await carrier.refresh(by: "fold")
        #expect(zone.records.count == 3)
        #expect(carrier.name == "cloudkit")

        // The runner's cap drops one: it leaves the cloud, and the blob is
        // frozen (never written again), so it still holds the key.
        var desired = rates
        desired["playbackRate.a"] = nil
        carrier.storeBlob(desired)
        await carrier.refresh(by: "settle")
        #expect(zone.record(forKey: "playbackRate.a") == nil)
        #expect((store.dictionary(forKey: KeyValueChoiceCarrier.blobKey) ?? [:])["playbackRate.a"] != nil,
                "the blob is frozen after the fold")
        #expect(entries(carrier.loadBlob())["playbackRate.a"] == nil, "and does not bring the key back")

        // A device on an older build writes into the blob after the fold: a
        // new key, and a folded key with a newer time. Both arrive.
        var older = store.dictionary(forKey: KeyValueChoiceCarrier.blobKey) ?? [:]
        older["sort.books"] = UserChoiceEntry(value: .string("title"), t: 900).plist
        older["playbackRate.b"] = UserChoiceEntry(value: .double(2.0), t: 950).plist
        store.set(older, forKey: KeyValueChoiceCarrier.blobKey)
        let read = entries(carrier.loadBlob())
        #expect(read["sort.books"]?.value == .string("title"))
        #expect(read["playbackRate.b"]?.value == .double(2.0))
        #expect(read["playbackRate.a"] == nil, "still gone: unchanged since the fold")

        // The stamps survive a restart with the rest of the door.
        let again = self.carrier(zone, defaults, store: store)
        #expect(entries(again.loadBlob())["playbackRate.a"] == nil)
    }

    @Test("without an account the key-value store carries the whole")
    func withoutAnAccountTheKeyValueStoreCarries() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let zone = FakeZone()
        zone.available = false
        let store = InMemoryCloudStore()
        let carrier = carrier(zone, defaults, store: store)
        await carrier.refresh(by: "witness")
        #expect(carrier.fellBack)
        #expect(carrier.name == "kvs fallback")
        carrier.storeBlob(sample)
        #expect(entries(store.dictionary(forKey: KeyValueChoiceCarrier.blobKey) ?? [:]) == entries(sample))
        #expect(entries(carrier.loadBlob()) == entries(sample))
        #expect(zone.records.isEmpty)
    }

    @Test("a refused write stays in the queue and survives the restart, the fold stays open")
    func aRefusedWriteStaysQueued() async throws {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let zone = FakeZone()
        zone.refuseEveryModify = .transport("refused")
        let store = InMemoryCloudStore()
        // Something to fold, which the zone then refuses: the fold stays open.
        store.set(sample, forKey: KeyValueChoiceCarrier.blobKey)
        let first = carrier(zone, defaults, store: store)
        await first.refresh(by: "witness")
        #expect(zone.records.isEmpty)
        #expect(first.name == "cloudkit migrating")

        // Before the fold is done the blob still carries for every device: a
        // newer state written now reaches the blob, and the queue keeps it.
        var next = sample
        next["sort.books"] = UserChoiceEntry(value: .string("author"), t: 4000).plist
        first.storeBlob(next)
        await first.refresh(by: "settle")
        #expect(entries(store.dictionary(forKey: KeyValueChoiceCarrier.blobKey) ?? [:]) == entries(next))
        #expect(zone.records.isEmpty)

        // A new carrier over the same door finds the queue and sends it once the zone takes writes.
        zone.refuseEveryModify = nil
        let second = carrier(zone, defaults, store: store)
        await second.refresh(by: "restart")
        #expect(zone.records.count == 3)
        #expect(zone.record(forKey: "sort.books")?.t == 4000)
        #expect(second.name == "cloudkit")
    }

    @Test("records, blob and door rows go there and back without loss, every value type exactly")
    func recordsAndBlobRoundTrip() {
        let every: [String: Any] = [
            "s": UserChoiceEntry(value: .string("x"), t: 1).plist,
            "b": UserChoiceEntry(value: .bool(true), t: 2).plist,
            "i": UserChoiceEntry(value: .int(1), t: 3).plist,
            "d": UserChoiceEntry(value: .double(1), t: 4).plist,
            "l": UserChoiceEntry(value: .stringList(["a", "b"]), t: 5).plist,
            "x": UserChoiceEntry(value: .data(Data([0, 255])), t: 6).plist,
            "gone": UserChoiceEntry(value: nil, t: 7).plist,
        ]
        let records = CloudKitChoiceCarrier.records(for: every)
        #expect(records.count == 7)
        #expect(records["gone"]?.tombstone == true && records["gone"]?.payload.isEmpty == true)
        let back = CloudKitChoiceCarrier.blob(of: records)
        #expect(entries(back) == entries(every))
        #expect(entries(back)["i"]?.value == .int(1))
        #expect(entries(back)["d"]?.value == .double(1))
        let rows = CloudKitChoiceCarrier.rows(of: records)
        #expect(CloudKitChoiceCarrier.records(of: rows) == records)
        // An unreadable payload is a value of an unknown kind: kept as it
        // came, not turned into a tombstone and not dropped.
        let broken = ["k": CloudChoiceRecord(key: "k", payload: Data("nonsense".utf8), t: 9, tombstone: false)]
        let kept = CloudKitChoiceCarrier.blob(of: broken)
        #expect(entries(kept)["k"]?.unknownKind == true)
        #expect(CloudKitChoiceCarrier.records(for: kept) == broken)
        // A long key still names a record under the cap.
        let long = String(repeating: "feed/", count: 80)
        #expect(CloudChoiceCodec.recordName(for: CloudChoiceRecord(key: long, payload: Data(), t: 1, tombstone: false)).count == 64)
    }

    @Test("the union: per key the younger event time wins, a tie goes to the cloud") @MainActor
    func unionAndLegacy() {
        let cloud: [String: Any] = ["k": UserChoiceEntry(value: .string("cloud"), t: 10).plist,
                                    "only.cloud": UserChoiceEntry(value: .bool(true), t: 1).plist,
                                    "tie": UserChoiceEntry(value: .string("cloud"), t: 5).plist]
        let blob: [String: Any] = ["k": UserChoiceEntry(value: .string("blob"), t: 20).plist,
                                   "only.blob": UserChoiceEntry(value: nil, t: 2).plist,
                                   "tie": UserChoiceEntry(value: .string("blob"), t: 5).plist]
        let united = entries(CloudKitChoiceCarrier.united(cloud: cloud, blob: blob))
        #expect(united["k"]?.value == .string("blob"), "the older build's newer statement wins")
        #expect(united["tie"]?.value == .string("cloud"), "a tie goes to the cloud")
        #expect(united["only.cloud"]?.value == .bool(true))
        #expect(united["only.blob"]?.value == nil && united["only.blob"]?.t == 2)
    }

    /// The person deleted the app's iCloud data: the zone is gone. The
    /// carrier read that as a transport failure, still believed its zone
    /// was there and never wrote again.
    @Test("after the zone is gone the next pass creates it again, asks from the start and sends what waits")
    func aGoneZoneIsCreatedAgain() async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let zone = FakeZone()
        let carrier = carrier(zone, defaults)
        carrier.start {}
        await carrier.refresh(by: "witness")
        carrier.storeBlob(sample)
        await carrier.refresh(by: "settle")
        #expect(zone.zoneEnsured == 1, "the precondition: one zone made")
        let saved = zone.saves.count
        let askedBefore = zone.askedSince.count

        zone.goneOnce = true
        var next = sample
        next["sort.books"] = UserChoiceEntry(value: .string("author"), t: 4000).plist
        carrier.storeBlob(next)
        await carrier.refresh(by: "gone")
        await carrier.refresh(by: "again")
        #expect(zone.zoneEnsured == 2, "the zone was not made again")
        #expect(zone.saves.count > saved, "what waited was not sent")
        #expect(zone.askedSince.dropFirst(askedBefore).contains { $0 == nil },
                "after the zone was gone nothing asked from the start")
    }

    @Test("a stop during the account question ends the round: no zone, no write")
    func aStopDuringTheAccountQuestionEndsTheRound() async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let zone = FakeZone()
        let carrier = carrier(zone, defaults)
        zone.onAccount = { carrier.stop() }
        await carrier.refresh(by: "tick")
        #expect(zone.zoneEnsured == 0, "the stopped carrier made its zone")
        #expect(zone.modifies == 0, "the stopped carrier wrote")
    }

    @Test("a stop while a page is asked ends the fetch: no further page, no stored token")
    func aStopDuringAPageEndsTheFetch() async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let zone = FakeZone()
        let carrier = carrier(zone, defaults)
        zone.foreignWrite(CloudChoiceRecord(key: "sort.books", payload: CloudChoicePayload.encode(.string("title")), t: 1000, tombstone: false))
        zone.morePages = 1
        zone.onPage = { carrier.stop() }
        await carrier.refresh(by: "tick")
        #expect(zone.askedSince.count == 1, "the stopped carrier asked \(zone.askedSince.count) pages")
        #expect(defaults.data(forKey: CloudKitChoiceCarrier.tokenKey) == nil, "the stopped carrier stored its token")
    }

    @Test("a pull from the start after an expired token replaces the image: a record deleted meanwhile is gone")
    func aPullFromTheStartReplacesTheImage() async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let zone = FakeZone()
        let carrier = carrier(zone, defaults)
        zone.foreignWrite(CloudChoiceRecord(key: "sort.books", payload: CloudChoicePayload.encode(.string("title")), t: 1000, tombstone: false))
        zone.foreignWrite(CloudChoiceRecord(key: "sort.podcasts", payload: CloudChoicePayload.encode(.string("newest")), t: 1000, tombstone: false))
        await carrier.refresh(by: "start")
        #expect(entries(carrier.loadBlob())["sort.books"]?.value == .string("title"), "the precondition: the record is in the image")
        // Another device deletes it while this one's token runs out.
        zone.version += 1
        let gone = CloudStandNaming.recordName(for: "sort.books")
        zone.records[gone] = nil
        zone.deleted[gone] = zone.version
        zone.expireTokenOnce = true
        await carrier.refresh(by: "tick")
        #expect(entries(carrier.loadBlob())["sort.books"] == nil, "a deleted record stayed in the image for good")
        #expect(entries(carrier.loadBlob())["sort.podcasts"]?.value == .string("newest"))
    }

    // MARK: - What waits outlasts a pull from the start

    private func choice(_ key: String, _ value: String, _ t: Double) -> CloudChoiceRecord {
        CloudChoiceRecord(key: key, payload: CloudChoicePayload.encode(.string(value)), t: t, tombstone: false)
    }

    /// The cloud holds two choices, then refuses writes: what the device
    /// stores waits in the queue while its token runs out, and the next
    /// round pulls from the start.
    private func waitThroughAPullFromTheStart(_ zone: FakeZone, _ carrier: CloudKitChoiceCarrier,
                                              storing blob: [String: Any], deletedElsewhere: String? = nil) async {
        zone.foreignWrite(choice("sort.books", "title", 1000))
        zone.foreignWrite(choice("sort.podcasts", "newest", 1000))
        await carrier.refresh(by: "start")
        zone.refuseEveryModify = .transport("refused")
        carrier.storeBlob(blob)
        await carrier.refresh(by: "settle")
        if let key = deletedElsewhere {
            let name = CloudStandNaming.recordName(for: key)
            zone.version += 1
            zone.records[name] = nil
            zone.deleted[name] = zone.version
        }
        zone.expireTokenOnce = true
        await carrier.refresh(by: "tick")
    }

    private var podcastsOnly: [String: Any] {
        ["sort.podcasts": UserChoiceEntry(value: .string("newest"), t: 1000).plist]
    }

    private var booksByAuthor: [String: Any] {
        podcastsOnly.merging(["sort.books": UserChoiceEntry(value: .string("author"), t: 4000).plist]) { a, _ in a }
    }

    @Test("a queued removal stays out of the image after a pull from the start")
    func aQueuedRemovalStaysOutAfterAPullFromTheStart() async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let zone = FakeZone()
        let carrier = carrier(zone, defaults)
        await waitThroughAPullFromTheStart(zone, carrier, storing: podcastsOnly, deletedElsewhere: "sort.books")
        #expect(entries(carrier.loadBlob())["sort.books"] == nil, "a queued removal came back into the image")
    }

    @Test("a queued value stays new in the image after a pull from the start")
    func aQueuedValueStaysNewAfterAPullFromTheStart() async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let zone = FakeZone()
        let carrier = carrier(zone, defaults)
        await waitThroughAPullFromTheStart(zone, carrier, storing: booksByAuthor)
        #expect(entries(carrier.loadBlob())["sort.books"]?.value == .string("author"), "the image showed the old value of a queued one")
    }

    @Test("a removal still queued after a pull from the start goes out, then the round is quiet")
    func aQueuedRemovalGoesOutAfterAPullFromTheStart() async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let zone = FakeZone()
        let carrier = carrier(zone, defaults)
        await waitThroughAPullFromTheStart(zone, carrier, storing: podcastsOnly)
        zone.refuseEveryModify = nil
        await carrier.refresh(by: "send")
        #expect(zone.record(forKey: "sort.books") == nil, "the queued removal never left")
        #expect(zone.record(forKey: "sort.podcasts") != nil)
        let sent = zone.modifies
        await carrier.refresh(by: "quiet")
        await self.carrier(zone, defaults).refresh(by: "restart")
        #expect(zone.modifies == sent, "the queue was not empty after the send")
    }

    @Test("a value still queued after a pull from the start goes out, then the round is quiet")
    func aQueuedValueGoesOutAfterAPullFromTheStart() async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let zone = FakeZone()
        let carrier = carrier(zone, defaults)
        await waitThroughAPullFromTheStart(zone, carrier, storing: booksByAuthor)
        zone.refuseEveryModify = nil
        await carrier.refresh(by: "send")
        #expect(zone.record(forKey: "sort.books") == choice("sort.books", "author", 4000), "the queued value never left")
        let sent = zone.modifies
        await carrier.refresh(by: "quiet")
        await self.carrier(zone, defaults).refresh(by: "restart")
        #expect(zone.modifies == sent, "the queue was not empty after the send")
    }

    @Test("a newer write of another device still drops a queued removal, also on a pull from the start")
    func aNewerForeignWriteDropsAQueuedRemoval() async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let zone = FakeZone()
        let carrier = carrier(zone, defaults)
        zone.foreignWrite(choice("sort.books", "title", 1000))
        zone.foreignWrite(choice("sort.podcasts", "newest", 1000))
        await carrier.refresh(by: "start")
        zone.refuseEveryModify = .transport("refused")
        carrier.storeBlob(podcastsOnly)
        await carrier.refresh(by: "settle")
        // Another device sets the choice anew while this one's token runs out.
        zone.foreignWrite(choice("sort.books", "series", 5000))
        zone.expireTokenOnce = true
        await carrier.refresh(by: "tick")
        zone.refuseEveryModify = nil
        await carrier.refresh(by: "send")
        #expect(zone.record(forKey: "sort.books") == choice("sort.books", "series", 5000), "the older removal deleted the newer write")
        #expect(entries(carrier.loadBlob())["sort.books"]?.value == .string("series"))
    }

    @Test("a queued removal outlasts two pulls from the start: exactly one deletion goes out, then the round is quiet")
    func aQueuedRemovalOutlastsTwoPullsFromTheStart() async {
        let (defaults, name) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let zone = FakeZone()
        let carrier = carrier(zone, defaults)
        await waitThroughAPullFromTheStart(zone, carrier, storing: podcastsOnly)
        zone.expireTokenOnce = true
        await carrier.refresh(by: "again")
        zone.refuseEveryModify = nil
        await carrier.refresh(by: "send")
        #expect(zone.record(forKey: "sort.books") == nil, "the queued removal was dropped by the second pull")
        #expect(zone.deletes == [CloudStandNaming.recordName(for: "sort.books")], "not exactly one deletion went out")
        let sent = zone.modifies
        await carrier.refresh(by: "quiet")
        await self.carrier(zone, defaults).refresh(by: "restart")
        #expect(zone.modifies == sent, "the round was not quiet after the deletion")
        #expect(entries(carrier.loadBlob())["sort.books"] == nil)
    }
}
#endif
