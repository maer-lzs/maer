// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// What came after the order of the Podcasts tab: the titles of the two
/// switches of the subscriptions in their chosen words; the footer of the
/// shows' statistics true for each carrier (over iCloud only this
/// device's titles count); the measured seconds read once and grouped by
/// one rule; a work without movement numbers ends.
struct SliceTwoFollowUpTests {
    static func source(_ path: String) throws -> String {
        SyncContractFenceTests.stripped(try String(contentsOf: SourceTree.root.appendingPathComponent(path), encoding: .utf8))
    }

    static let titles: [(key: String, de: String, fr: String)] = [
        ("Show premium feeds in the subscription list", "Premium-Feeds in der Aboliste zeigen",
         "Afficher les flux premium dans la liste des abonnements"),
        ("Show Pinchflat feeds in the subscription list", "Pinchflat-Feeds in der Aboliste zeigen",
         "Afficher les flux Pinchflat dans la liste des abonnements"),
    ]

    @Test("the shows' seconds travel over Mär Sync and not over iCloud, so the footer names this device only there")
    func footerPerCarrier() {
        #expect(ListeningStatsSync.itemsTravel(hasRoomLimit: false), "Mär Sync carries every title's seconds")
        #expect(!ListeningStatsSync.itemsTravel(hasRoomLimit: true), "iCloud carries only the stations'")
        // With the sync switch off no other device is read, over any carrier.
        #expect(ListeningStatsSync.itemsTravel(hasRoomLimit: false, syncOn: true))
        #expect(!ListeningStatsSync.itemsTravel(hasRoomLimit: false, syncOn: false), "Mär Sync with the switch off reads no other device")
        #expect(!ListeningStatsSync.itemsTravel(hasRoomLimit: true, syncOn: false))
    }

    @Test("the episodes of each show, grouped once")
    func episodesByShow() {
        let grouped = ListeningByClass.episodesByShow(["rss:a:1", "rss:a:2", "abspod:b:9", "sub:song:1"],
                                                      showId: AppStorageKeys.podcastShowId(forEpisodeId:))
        #expect(grouped.mapValues { Set($0) } == ["rss:a": ["rss:a:1", "rss:a:2"], "abspod:b": ["abspod:b:9"]])
    }

    @Test("a work whose movements carry no number ends after each; nothing follows by guess")
    func noNumberEnds() {
        struct R { let id: String; let title: String }
        let items = [R(id: "1", title: "Suite in D - Allegro"), R(id: "2", title: "Suite in D - Adagio")]
        #expect(MusopenOrder.nextMovement(after: "1", in: items, id: \.id, title: \.title,
                                          composer: { _ in "Johann Sebastian Bach" }, performer: { _ in nil }) == nil)
    }
}
#endif
