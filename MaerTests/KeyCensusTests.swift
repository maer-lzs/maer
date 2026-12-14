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
                == Census(withCapitals: 1, sharedKeys: 1), "a path in two spellings: one with capitals, one key shared")
        #expect(PodcastIdentity.keyCensus(["https://feeds.test/show.xml?token=AbC"])
                == Census(withCapitals: 1, sharedKeys: 0), "a kept value with capitals")
        #expect(PodcastIdentity.keyCensus(["https://Feeds.Test/show.xml"]) == Census(),
                "capitals in the host are no loss: a host has no case")
        #expect(PodcastIdentity.keyCensus(["https://feeds.test/show.xml?utm_source=Mail"]) == Census(),
                "a dropped query name is no part of the key")
        #expect(PodcastIdentity.keyCensus(["https://feeds.test/show.xml", "https://feeds.test/show.xml"]) == Census(),
                "the same address twice shares no key with another")
    }
}

struct KeyCensusFenceTests {
    private static func store() throws -> String {
        SyncContractFenceTests.stripped(try SourceTree.text(
            SourceTree.root.appendingPathComponent("Sources/Providers/PodcastSubscriptions.swift")))
    }

    @Test("Fence: the line of the census names numbers only, no address and no key", .needsTheSources)
    func theLineNamesNumbersOnly() throws {
        let line = try Self.store().components(separatedBy: "\"SUBKEYS census").dropFirst().first?
            .components(separatedBy: "\")").first ?? ""
        #expect(!line.isEmpty && !line.contains("feedURL") && !line.contains("feedKey") && !line.contains("address"),
                "the census line names an address or a key: \(line)")
    }

    @Test("Fence: the store counts the census once, when its subscriptions are loaded", .needsTheSources)
    func theCensusRunsAtLoad() throws {
        let store = try Self.store()
        #expect(store.components(separatedBy: "PodcastIdentity.keyCensus(").count - 1 == 1,
                "the census is counted nowhere or more than once")
    }
}
#endif
