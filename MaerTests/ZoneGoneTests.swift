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
/// then answers with `zoneNotFound` or `userDeletedZone`; the carriers
/// read that as a transport failure, kept believing the zone was there
/// and never wrote again. Now it is its own failure, and each carrier
/// makes the zone again on its next pass and asks from the start.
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

    @Test("the forgetting is written once: no carrier keeps a copy, each one calls the one place on a gone zone", .needsTheSources)
    func theForgettingIsWrittenOnce() throws {
        var copies = 0
        for file in SourceTree.files(under: SourceTree.root.appendingPathComponent("Sources")) where file.pathExtension == "swift" {
            copies += try SourceTree.text(file).components(separatedBy: "func forgetZone(").count - 1
        }
        #expect(copies == 0, "a carrier keeps its own forgetting: \(copies)")
        // A carrier on the shared round reaches it through the round's note.
        for name in ["CloudKitStandCarrier", "CloudKitChoiceCarrier", "CloudKitStatsCarrier", "CloudZoneRound"] {
            let text = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/\(name).swift"))
            #expect(text.contains("failure == .zoneGone {\n            CloudZoneForgetting.forget("), "\(name): a gone zone does not reach the one place")
        }
    }

    private struct Unfetched: Error {}

    @Test("a pull with a record that could not be fetched is no pull: the token stays where it was")
    func anUnfetchedRecordHoldsTheToken() {
        let whole: [Result<Int, any Error>] = [.success(1), .success(2)]
        let torn: [Result<Int, any Error>] = [.success(1), .failure(Unfetched()), .success(3)]
        #expect(CloudZoneFailures.firstFetchFailure(whole) == nil)
        #expect(CloudZoneFailures.firstFetchFailure(torn) is Unfetched, "a skipped record never comes back once the token moved past it")
    }

    @Test("the pull of the zone asks the rule before it takes the token", .needsTheSources)
    func thePullAsksTheRule() throws {
        let text = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/CloudZoneDatabase.swift"))
        // The last one: the protocol above names the pull first.
        let pull = try #require(text.components(separatedBy: "func changes(since").last)
        let body = try #require(pull.components(separatedBy: "func modify(").first)
        let asks = try #require(body.range(of: "firstFetchFailure("))
        let takes = try #require(body.range(of: "out.token ="))
        #expect(asks.lowerBound < takes.lowerBound)
    }
}
#endif
