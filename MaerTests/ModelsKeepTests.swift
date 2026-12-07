// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Package 7, points 1 to 9: models that overflow, or write over what they
/// could not read.
@Suite(.serialized)
struct ModelsKeepTests {
    private func source(_ path: String) throws -> String {
        try FetchAnswerTests.squeezedSource(path)
    }

    private func suite() throws -> (UserDefaults, String) {
        let name = "models-keep-\(UUID().uuidString)"
        return (try #require(UserDefaults(suiteName: name)), name)
    }

    @Test("point 1: the device's own pot from the cloud is added without overflow", .needsTheSources)
    func theOwnPotAddsWithoutOverflow() throws {
        let sync = try source("Sources/Models/ListeningStatsSync.swift")
        let start = try #require(sync.range(of: "static func addedHeldPot("), "the sum is gone, the witness measures nothing")
        let body = sync[start.upperBound...].prefix(700)
        #expect(!body.contains("uniquingKeysWith: +"), "the own pot is added with a plain +, which stops the app at Int.max")
        #expect(body.contains("plausible("), "the own pot from the cloud is taken unchecked")
        let own = ListeningStatsData(secondsPerDay: ["2026-12-07": 60], secondsPerItem: ["t": 60])
        let pot = ListeningStatsData(secondsPerDay: ["2026-12-07": Int.max], secondsPerItem: ["t": Int.max])
        let added = try #require(ListeningStatsSync.addedHeldPot(own: own, pot: pot))
        #expect(added.secondsPerDay["2026-12-07"] == 60 + ListeningStatsSync.secondsPerDayLimit,
                "a day of Int.max in the own pot is not held to a day: \(String(describing: added.secondsPerDay))")
        #expect(added.secondsPerItem["t"] == 60 + ListeningStatsSync.secondsPerDayLimit)
    }

    @Test("point 2: a search term is never a leftover of the test bench, and the line names no search term")
    func aSearchIsNoSeed() throws {
        #expect(!UserChoiceCatalog.isHarnessSeed(cloudKey: "recentSearch.seed-book thriller"),
                "a search term is removed on every device as a leftover of the test bench")
        #expect(UserChoiceCatalog.isHarnessSeed(cloudKey: UserChoiceCatalog.favoritePrefix + "seed-book-1"),
                "the precondition: a seeded favorite still is one")
        let cloud = try source("Sources/Networking/UserChoiceCloudSync.swift")
        #expect(!cloud.contains("id=\\(key, privacy: .public)"), "the line of a dropped seed names the whole key in clear")
    }

    @Test("points 3 and 4: a name of the device that does not read now is kept, never made new")
    func anUnreadNameIsKept() {
        #expect(StoredIdentity.decide(defaultsValue: "a", defaultsHoldsOther: false, keychainValue: nil, keychainReadable: true) == .use("a"))
        #expect(StoredIdentity.decide(defaultsValue: nil, defaultsHoldsOther: false, keychainValue: "k", keychainReadable: true) == .restore("k"),
                "the keychain holds the name and a new one is made")
        #expect(StoredIdentity.decide(defaultsValue: nil, defaultsHoldsOther: false, keychainValue: nil, keychainReadable: false) == .hold,
                "nothing reads and a new name is written")
        #expect(StoredIdentity.decide(defaultsValue: nil, defaultsHoldsOther: true, keychainValue: nil, keychainReadable: true) == .hold,
                "a value that is no text counts as none")
        #expect(StoredIdentity.decide(defaultsValue: nil, defaultsHoldsOther: false, keychainValue: nil, keychainReadable: true) == .create)
    }

    @Test("points 3 and 4: the device ids and the stock owner ask the rule", .needsTheSources)
    func theNamesAskTheRule() throws {
        let keys = try source("Sources/Models/AppStorageKeys.swift")
        for head in ["static var gpodderDeviceIdValue: String", "static var jellyfinDeviceIdValue: String"] {
            let start = try #require(keys.range(of: head), "\(head) is gone")
            #expect(keys[start.upperBound...].prefix(600).contains("StoredIdentity.decide("), "\(head) makes a new id when it reads none")
        }
        #expect(try source("Sources/Models/StockOwner.swift").contains("StoredIdentity.decide("),
                "the stock owner is written when it reads none")
    }

    @Test("point 5: marks that do not read are not written over")
    func unreadableMarksAreKept() throws {
        let (defaults, name) = try suite()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(7, forKey: ForeignMarks.importedKey)
        ForeignMarks.markImported("rss:new", in: defaults)
        #expect(defaults.object(forKey: ForeignMarks.importedKey) as? Int == 7,
                "the marks that did not read were written over: \(String(describing: defaults.object(forKey: ForeignMarks.importedKey)))")
    }

    @Test("point 6: a server with a date that is no finite number is not taken, and a write that fails says so")
    func anEndlessDateIsNotTaken() throws {
        let (defaults, name) = try suite()
        defer { defaults.removePersistentDomain(forName: name) }
        KnownServers.remember("https://a.example", service: .audiobookshelf, now: 1_700_000_000, defaults: defaults)
        KnownServers.remember("https://b.example", service: .audiobookshelf, now: .infinity, defaults: defaults)
        let urls = KnownServers.all(defaults: defaults).map(\.url)
        #expect(urls.contains { $0.contains("a.example") }, "a server with an endless date threw the whole list away")
        let source = try source("Sources/Models/KnownServers.swift")
        #expect(!source.contains("guard var data = try? JSONEncoder().encode(list) else { return }"),
                "a write that fails returns in silence")
    }

    @Test("point 7: a full radio list is not cut to one station while the play counts do not read")
    func aFullListIsNotCutOverUnreadCounts() throws {
        let (defaults, name) = try suite()
        defer { defaults.removePersistentDomain(forName: name) }
        for index in 0..<RadioStore.mostPlayedStoreCap {
            RadioStore.recordPlay(RadioStation(id: "radio:rb:\(index)", name: "S\(index)", streamURL: "https://s/\(index)"),
                                  defaults: defaults)
        }
        defaults.set(Data("no counts".utf8), forKey: RadioStore.playCountsKey)
        RadioStore.recordPlay(RadioStation(id: "radio:rb:new", name: "New", streamURL: "https://s/new"), defaults: defaults)
        let data = try #require(defaults.data(forKey: RadioStore.mostPlayedKey))
        let kept = try JSONDecoder().decode([RadioStation].self, from: data)
        #expect(kept.count >= RadioStore.mostPlayedStoreCap - 1, "the list was cut over counts that did not read: \(kept.count)")
    }

    @Test("point 8: songs added without one the server counts do not take the server's count")
    func anAdditionShortOfTheCountDoesNotTakeIt() {
        let entry = SongCatalog.Entry(id: "s1", title: "One", artist: nil, album: nil, albumId: nil, duration: nil,
                                      created: nil, played: nil, playCount: nil)
        let held = SongCatalog(entries: [entry], wholeAt: 1, serverCount: 1, serverLastScan: "a")
        let added = SongCatalogRule.adding([], to: held, count: 3, lastScan: "b")
        #expect(added.serverCount != 3, "a list missing songs takes the server's count and counts as current")
    }

    @Test("point 9: a foreign state without an enclosure matches no episode by its enclosure")
    func anEmptyEnclosureMatchesNothing() {
        let target = ForeignMatchTarget(id: "e1", rawGUID: nil, enclosureURL: "", link: nil, title: "A", feedKey: "k")
        let other = ForeignMatchTarget(id: "e2", rawGUID: nil, enclosureURL: "https://x.example/2.mp3", link: nil,
                                       title: "B", feedKey: "k")
        let state = ForeignListeningState(feedURL: nil, episodeGUID: nil, enclosureURL: "", episodeLink: nil,
                                          episodeTitle: nil, position: 10, duration: nil, finished: false, stampedAt: nil)
        let plan = ForeignStateMatcher.plan(states: [state], targets: [target, other], feedKeyOf: { $0 })
        #expect(plan.matches.isEmpty, "an empty enclosure matched the one episode without one")
    }
}
#endif
