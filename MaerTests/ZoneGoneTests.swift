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

    @Test("each of the four carriers forgets its zone, its token and its subscription on a gone zone", .needsTheSources)
    func everyCarrierForgetsItsZone() throws {
        for name in ["Stand", "Choice", "Playlist", "Stats"] {
            let text = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/CloudKit\(name)Carrier.swift"))
            let parts = text.components(separatedBy: "private func forgetZone(")
            #expect(parts.count == 2, "\(name): no forgetZone")
            let body = parts.count == 2 ? (parts[1].components(separatedBy: "\n    }\n").first ?? "") : ""
            #expect(body.contains("zoneReady = false"), "\(name)")
            #expect(body.contains("token = nil") && body.contains("removeObject(forKey: Self.tokenKey)"), "\(name)")
            #expect(body.contains("subscribed = false") && body.contains("removeObject(forKey: Self.subscribedKey)"), "\(name)")
            #expect(text.contains("failure == .zoneGone { forgetZone(by: caller); return }"), "\(name): note does not call it")
        }
    }
}
#endif
