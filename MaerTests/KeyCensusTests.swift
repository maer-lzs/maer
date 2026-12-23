// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The measurement before the choice between two forms of keeping two
/// feeds apart: how many subscriptions carry capitals the key writes small,
/// and how many keys addresses share that differ. Numbers only.
struct KeyCensusTests {
    private typealias Census = PodcastIdentity.KeyCensus

    @Test("the census counts capitals in the path and in a kept value, and keys shared by different addresses")
    func theCensusAsATable() {
        #expect(PodcastIdentity.keyCensus(["https://feeds.test/Show.xml", "https://feeds.test/show.xml"])
                == Census(withCapitals: 1, collisions: 1), "a path in two spellings: one with capitals, one key shared")
        #expect(PodcastIdentity.keyCensus(["https://feeds.test/show.xml?token=AbC"])
                == Census(withCapitals: 1, collisions: 0), "a kept value with capitals")
        #expect(PodcastIdentity.keyCensus(["https://Feeds.Test/show.xml"]) == Census(),
                "capitals in the host are no loss: a host has no case")
        #expect(PodcastIdentity.keyCensus(["https://feeds.test/show.xml?utm_source=Mail"]) == Census(),
                "a dropped query name is no part of the key")
        #expect(PodcastIdentity.keyCensus(["https://feeds.test/show.xml", "https://feeds.test/show.xml"]) == Census(),
                "the same address twice shares no key with another")
    }

    @Test("the start of a store writes the census of its rows once: three numbers, nothing of an address or a key")
    func theStartWritesOneLineOfNumbers() async throws {
        let own = OwnDefaults()
        defer { own.remove() }
        let folder = try OwnFolder()
        defer { folder.remove() }
        // Two keys: one with a capital in its token, one free feed.
        let addresses = ["https://feeds.test/show.xml?token=AbC", "https://feeds.test/other.xml"]
        let shows = addresses.map { address in
            PodcastShow(id: "feed:\(PodcastIdentity.feedKey(address))", title: "Show", author: nil, artworkURL: nil,
                        description: nil, feedURL: address, episodes: [])
        }
        try await PodcastRowStore(connection: try folder.database().connection()).replaceAll(shows)

        let subs = PodcastSubscriptions(fileURL: folder.file("podcast_subscriptions.json"), database: folder.database(),
                                        defaults: own.defaults, isTheApp: false)
        var lines: [String] = []
        subs._testCensusLine = { lines.append($0) }
        await subs.ensureLoaded()
        await subs.awaitPendingWrites()
        #expect(lines == ["SUBKEYS census shows=2 withCapitals=1 collisions=0"])
    }
}
#endif
