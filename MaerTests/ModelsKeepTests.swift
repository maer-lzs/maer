// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import Synchronization
@testable import Maer

/// Models that overflow, or write over what they
/// could not read.
struct ModelsKeepTests {
    private func suite() throws -> (UserDefaults, String) {
        let name = "models-keep-\(UUID().uuidString)"
        return (try #require(UserDefaults(suiteName: name)), name)
    }

    @Test("point 1: the device's own pot from the cloud is added without overflow")
    func theOwnPotAddsWithoutOverflow() throws {
        let own = ListeningStatsData(secondsPerDay: ["2026-12-07": 60], secondsPerItem: ["t": 60])
        let pot = ListeningStatsData(secondsPerDay: ["2026-12-07": Int.max], secondsPerItem: ["t": Int.max])
        let added = try #require(ListeningStatsSync.addedHeldPot(own: own, pot: pot))
        #expect(added.secondsPerDay["2026-12-07"] == 60 + ListeningStatsSync.secondsPerDayLimit,
                "a day of Int.max in the own pot is not held to a day: \(String(describing: added.secondsPerDay))")
        #expect(added.secondsPerItem["t"] == 60 + ListeningStatsSync.secondsPerDayLimit)
    }

    @Test("point 2: a search term is never a leftover of the test bench, and its family is what a line may name")
    func aSearchIsNoSeed() {
        #expect(!UserChoiceCatalog.isHarnessSeed(cloudKey: "recentSearch.seed-book thriller"),
                "a search term is removed on every device as a leftover of the test bench")
        #expect(UserChoiceCatalog.isHarnessSeed(cloudKey: UserChoiceCatalog.favoritePrefix + "radio:rb:seed-1"),
                "the precondition: a seeded station with its namespace still is one")
        // Only an id with a namespace is a seed: a bare name stays, in every family.
        for family in UserChoiceCatalog.familyPrefixes {
            #expect(!UserChoiceCatalog.isHarnessSeed(cloudKey: family + "seed-book-1"), "\(family): a bare name counts as a seed")
        }
        #expect(UserChoiceCatalog.family(ofCloudKey: UserChoiceCatalog.searchPrefix + "x") == UserChoiceCatalog.searchPrefix)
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

    @MainActor
    @Test("points 3 and 4: a device id that reads nowhere now is held, one the keychain holds comes back", .ownStores,
          arguments: ["gpodderDeviceId", AppStorageKeys.jellyfinDeviceId])
    func theNamesAskTheRule(_ key: String) throws {
        func id() -> String? {
            key == AppStorageKeys.jellyfinDeviceId ? AppStorageKeys.jellyfinDeviceIdValue : AppStorageKeys.gpodderDeviceIdValue
        }
        let own = try #require(OwnStores.current)
        own.keychain.lock()
        let held = id()
        #expect(held == nil && own.defaults.object(forKey: key) == nil, "a new id was made while the keychain does not read")
        own.keychain.lock(false)
        #expect(own.keychain.accounts.isEmpty, "a held id was written")
        let made = try #require(id())
        #expect(own.keychain.accounts.count == 1, "a new id is not kept in the keychain")
        own.defaults.removeObject(forKey: key)
        #expect(id() == made, "the keychain's id did not come back")
    }

    /// A runner that counts what it hears.
    @MainActor
    private final class Runner: AccessFollower {
        let followerName = "witness"
        private(set) var handOvers: [String?] = []
        func followAccess(signedIn: Bool, identityChanged: Bool, by caller: String) {}
        func followOwner(previous: String?) { handOvers.append(previous) }
    }

    @MainActor
    @Test("point 3: while the stock owner does not read, enrolling takes no owner and a change of account judges nothing")
    func aHeldOwnerJudgesNothing() throws {
        let (defaults, name) = try suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let kept = Shelf()
        StockOwner.setOwner("scope-a", in: defaults, shelf: kept.shelf)
        defaults.removeObject(forKey: StockOwner.key)
        kept.readable.withLock { $0 = false }
        var switches = 0
        let register = AccessRegister(identity: { "scope-b" }, defaults: defaults, shelf: kept.shelf) { switches += 1 }
        let runner = register.enroll(Runner())
        #expect(defaults.object(forKey: StockOwner.key) == nil, "an owner that is held was taken as none")
        register.followAll(by: "witness")
        #expect(runner.handOvers.isEmpty && switches == 0, "a held owner judged a change of account")
        kept.readable.withLock { $0 = true }
        register.followAll(by: "witness")
        #expect(runner.handOvers == ["scope-a"] && switches == 1, "the change was not judged once the owner read")
    }

    /// A keychain of the witness's own.
    final class Shelf: Sendable {
        let items = Mutex<[String: String]>([:])
        let readable = Mutex(true)
        var shelf: IdentityShelf {
            IdentityShelf(read: { key in
                guard self.readable.withLock({ $0 }) else { return .unreadable }
                return self.items.withLock { $0[key] }.map { .value($0) } ?? .missing
            }, write: { value, key in
                self.items.withLock { $0[key] = value }
                return true
            })
        }
    }

    @Test("points 3 and 4: a name only in the keychain comes back, a name nowhere readable is held, a new one goes to both places")
    func theSecondPlaceKeepsTheName() throws {
        let (defaults, name) = try suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let kept = Shelf()
        func resolve() -> String? {
            StoredIdentity.resolve(defaultsKey: "id", shelfKey: "id", label: "witness",
                                   defaults: defaults, shelf: kept.shelf) { "new" }
        }
        kept.readable.withLock { $0 = false }
        #expect(resolve() == nil, "a name was made while nothing reads")
        #expect(defaults.object(forKey: "id") == nil, "a held name wrote the defaults")
        kept.readable.withLock { $0 = true }
        kept.items.withLock { $0["id"] = "k" }
        #expect(resolve() == "k", "the keychain's name did not come back")
        #expect(defaults.string(forKey: "id") == "k")
        // Data: a number would read as text (`string(forKey:)` turns it into one).
        defaults.set(Data([7]), forKey: "id")
        kept.items.withLock { $0 = [:] }
        #expect(resolve() == nil, "a value that is no text was made new")
        #expect(defaults.data(forKey: "id") == Data([7]))
        defaults.removeObject(forKey: "id")
        #expect(resolve() == "new")
        #expect(kept.items.withLock { $0["id"] } == "new", "a new name is not kept in the keychain")
        defaults.set("old", forKey: "id")
        _ = resolve()
        #expect(kept.items.withLock { $0["id"] } == "old", "a name of the defaults does not reach the keychain")
    }

    @Test("point 3: an owner that does not read is held, never none; a store of its own has no keychain")
    func aHeldOwnerIsNotNone() throws {
        let (defaults, name) = try suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let kept = Shelf()
        kept.readable.withLock { $0 = false }
        #expect(StockOwner.read(in: defaults, shelf: kept.shelf) == .held)
        kept.readable.withLock { $0 = true }
        #expect(StockOwner.read(in: defaults, shelf: kept.shelf) == .none)
        StockOwner.setOwner("scope-a", in: defaults, shelf: kept.shelf)
        defaults.removeObject(forKey: StockOwner.key)
        #expect(StockOwner.read(in: defaults, shelf: kept.shelf) == .owner("scope-a"), "the owner in the keychain is lost")
        #expect(AppStorageKeys.identityShelf(for: defaults).read(StoredIdentity.ShelfKey.stockOwner) == .missing,
                "a store of its own reaches the device's keychain")
    }

    @Test("point 5: marks that do not read are not written over")
    func unreadableMarksAreKept() throws {
        let (defaults, name) = try suite()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(7, forKey: ForeignMarks.importedKey)
        ForeignMarks.markImported("rss:new", in: defaults)
        // Set aside, as the radio counts are: the old value stays readable
        // under its aside key, and the new mark is kept.
        #expect(defaults.object(forKey: CorruptStore.asideKey(ForeignMarks.importedKey)) as? Int == 7,
                "the marks that did not read were written over: \(String(describing: defaults.object(forKey: ForeignMarks.importedKey)))")
        #expect(defaults.stringArray(forKey: ForeignMarks.importedKey) == ["rss:new"])
        defaults.removeObject(forKey: CorruptStore.asideKey(ForeignMarks.importedKey))
        ForeignMarks.markImported("rss:second", in: defaults)
        #expect(defaults.object(forKey: CorruptStore.asideKey(ForeignMarks.importedKey)) == nil,
                "a readable list was set aside")
    }

    @Test("point 6: a server with a date that is no finite number is not taken")
    func anEndlessDateIsNotTaken() throws {
        let (defaults, name) = try suite()
        defer { defaults.removePersistentDomain(forName: name) }
        KnownServers.remember("https://a.example", service: .audiobookshelf, now: 1_700_000_000, defaults: defaults)
        KnownServers.remember("https://b.example", service: .audiobookshelf, now: .infinity, defaults: defaults)
        let urls = KnownServers.all(defaults: defaults).map(\.url)
        #expect(urls.contains { $0.contains("a.example") }, "a server with an endless date threw the whole list away")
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
        // The next play reads the counts again (only the new station has
        // one): the stations without a count still stay.
        RadioStore.recordPlay(RadioStation(id: "radio:rb:next", name: "Next", streamURL: "https://s/next"), defaults: defaults)
        let again = try JSONDecoder().decode([RadioStation].self, from: try #require(defaults.data(forKey: RadioStore.mostPlayedKey)))
        #expect(again.count == RadioStore.mostPlayedStoreCap, "the second play cut the list: \(again.count)")
        #expect(Set(again.prefix(2).map(\.id)) == ["radio:rb:new", "radio:rb:next"], "the counted stations do not come first")
    }

    @Test("point 8: songs added without one the server counts do not take the server's count")
    func anAdditionShortOfTheCountDoesNotTakeIt() {
        let entry = SongCatalog.Entry(id: "s1", title: "One", artist: nil, album: nil, albumId: nil, duration: nil,
                                      created: nil, played: nil, playCount: nil)
        let held = SongCatalog(entries: [entry], wholeAt: 1, serverCount: 1, serverLastScan: "a")
        let added = SongCatalogRule.adding([], to: held, count: 3, lastScan: "b")
        let next = SongCatalogRule.step(kept: added, count: 3, lastScan: "b", now: 2)
        #expect({ if case .whole = next { true } else { false } }(),
                "a list missing songs takes the server's count and counts as current: \(next)")
        let full = SongCatalogRule.adding([], to: held, count: 1, lastScan: "b")
        #expect({ if case .keep = SongCatalogRule.step(kept: full, count: 1, lastScan: "b", now: 2) { true } else { false } }(),
                "a list that holds the server's count is loaded again")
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
