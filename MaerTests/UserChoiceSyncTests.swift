// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
import OSLog
import Synchronization
@testable import Maer

/// The choice family's pure merge core: event-time semantics, tombstones,
/// never-set vs. deliberately-empty, pre-family stock at t = 0.
struct UserChoiceMergeTests {

    private func entry(_ v: UserChoiceValue?, _ t: Double) -> UserChoiceEntry {
        UserChoiceEntry(value: v, t: t)
    }

    @Test func newerCloudWinsAndNewerLocalPushes() {
        #expect(UserChoiceMerge.decide(local: entry(.string("a"), 100),
                                       cloud: entry(.string("b"), 200)) == .adopt)
        #expect(UserChoiceMerge.decide(local: entry(.string("a"), 300),
                                       cloud: entry(.string("b"), 200)) == .push(300))
    }

    @Test("the reconcile counts subscriptions here, in the document, deleted, and in the document but not held here")
    func subscriptionsCounted() {
        let prefix = UserChoiceCatalog.subscriptionPrefix
        let blob: [String: Any] = [
            prefix + "a": entry(.string("https://a.example/feed"), 1).plist,
            prefix + "b": entry(.string("https://b.example/feed?token=x"), 2).plist,
            prefix + "c": entry(nil, 3).plist,
            "playbackRate.x": entry(.double(1.5), 4).plist,
        ]
        let held: [String: UserChoiceEntry] = [prefix + "a": entry(.string("https://a.example/feed"), 1)]
        #expect(UserChoiceMerge.subscriptionCount(local: ["a"], localEntries: held, blob: blob)
                == .init(local: 1, document: 2, removed: 1, unheld: 1, adopt: 1), "b travels, is not followed, and is offered")
        #expect(UserChoiceMerge.subscriptionCount(local: ["a", "b", "z"], localEntries: held, blob: blob)
                == .init(local: 3, document: 2, removed: 1, unheld: 0), "held here and not in the document is not unheld")
        #expect(UserChoiceMerge.subscriptionCount(local: nil, localEntries: [:], blob: blob)
                == .init(local: nil, document: 2, removed: 1, unheld: nil), "an unloaded store is unknown, not empty")
        #expect(UserChoiceMerge.subscriptionCount(local: [], localEntries: [:], blob: [:])
                == .init(local: 0, document: 0, removed: 0, unheld: 0))
        // A newer removal recorded here keeps b away: pushed, never offered.
        let leftHere = held.merging([prefix + "b": entry(nil, 9)]) { $1 }
        #expect(UserChoiceMerge.subscriptionCount(local: ["a"], localEntries: leftHere, blob: blob)
                == .init(local: 1, document: 2, removed: 1, unheld: 1, push: 1))
    }

    /// The round of a runner writes what it found and whether anyone takes
    /// what it offers. The numbers are this case's own, so the lines of a
    /// case that runs beside it are not taken for them.
    @Test("the reconcile says in the log how many subscriptions it found, and that nobody takes what it offers")
    @MainActor
    func theCountsAreSaid() throws {
        let suite = "choice-counts-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let feeds = (0..<137).map { "https://feed-\($0).example/show.xml" }
        let held = PodcastIdentity.feedKey(feeds[0])
        var blob: [String: Any] = [:]
        for feed in feeds {
            blob[UserChoiceCatalog.subscriptionPrefix + PodcastIdentity.feedKey(feed)] = entry(.string(feed), 1_000).plist
        }
        let cloud = UserChoiceFakeCloud()
        cloud.storage[UserChoiceCloudSync.blobKey] = blob
        let sync = UserChoiceCloudSync(defaults: defaults, cloud: cloud, syncEnabled: { true }, now: { 9_000 },
                                       idFormSettled: { true })
        sync.localSubscriptions = { [held: feeds[0]] }
        let since = Date()
        sync.reconcile()
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        let library = NSPredicate(format: "subsystem == %@ AND category == %@", AppLogSubsystem.value, "library")
        let lines = try store.getEntries(at: store.position(date: since), matching: library)
            .compactMap { ($0 as? OSLogEntryLog)?.composedMessage }
        #expect(lines.contains { $0.hasPrefix("CHOICE subscriptions local=1 document=137 removed=0 unheld=136 adopt=136 ") },
                "the counts were not said: \(lines.filter { $0.hasPrefix("CHOICE") })")
        #expect(lines.contains { $0.hasPrefix("CHOICE subscriptions offered=136 left=0 adopter=none") },
                "the hand-over does not say that nobody takes it")
    }

    @Test("Never set beats nothing — and loses against any statement")
    func neverSetSemantics() {
        #expect(UserChoiceMerge.decide(local: nil, cloud: nil) == .none)
        // A device that never chose adopts even pre-family stock (t = 0).
        #expect(UserChoiceMerge.decide(local: nil, cloud: entry(.string("x"), 0)) == .adopt)
        // A device without an entry never overwrites a set value.
        #expect(UserChoiceMerge.decide(local: entry(.string("x"), 0), cloud: nil) == .push(0))
    }

    @Test("A deliberate clear is a tombstone and beats an older value")
    func tombstoneSemantics() {
        // Local cleared later than the cloud value → the clear travels.
        #expect(UserChoiceMerge.decide(local: entry(nil, 500),
                                       cloud: entry(.string("x"), 200)) == .push(500))
        // Foreign clear is newer → adopt (value becomes absent locally).
        #expect(UserChoiceMerge.decide(local: entry(.string("x"), 200),
                                       cloud: entry(nil, 500)) == .adopt)
    }

    @Test("Pre-family stock (t = 0) loses against a real action")
    func stockLosesAgainstAction() {
        #expect(UserChoiceMerge.decide(local: entry(.string("old"), 0),
                                       cloud: entry(.string("new"), 1234)) == .adopt)
        #expect(UserChoiceMerge.decide(local: entry(.string("new"), 1234),
                                       cloud: entry(.string("old"), 0)) == .push(1234))
    }

    @Test("Equal values never write — equal stamps with different values keep local")
    func tieSemantics() {
        #expect(UserChoiceMerge.decide(local: entry(.string("x"), 100),
                                       cloud: entry(.string("x"), 100)) == .none)
        // Same value, cloud stamp newer: align the stamp only.
        #expect(UserChoiceMerge.decide(local: entry(.string("x"), 100),
                                       cloud: entry(.string("x"), 400)) == .adoptStampOnly)
        // Honest tie: both t = 0 with divergent stock. No winner invented.
        #expect(UserChoiceMerge.decide(local: entry(.string("a"), 0),
                                       cloud: entry(.string("b"), 0)) == .none)
    }

    @Test("Bool and Int do not blur through NSNumber")
    func valueTyping() {
        #expect(UserChoiceValue.from(plist: true) == .bool(true))
        #expect(UserChoiceValue.from(plist: 1) == .int(1))
        #expect(UserChoiceValue.from(plist: true) != UserChoiceValue.from(plist: 1))
        #expect(UserChoiceValue.from(plist: 1.5) == .double(1.5))
        #expect(UserChoiceValue.from(plist: ["a", "b"]) == .stringList(["a", "b"]))
        // Round-trip through the plist form survives.
        let entry = UserChoiceEntry(value: .stringList(["ch", "de"]), t: 42)
        #expect(UserChoiceEntry.from(plist: entry.plist) == entry)
        let tomb = UserChoiceEntry(value: nil, t: 7)
        #expect(UserChoiceEntry.from(plist: tomb.plist) == tomb)
    }

    @Test("Search merge: newest first, tombstones out, capped — t = 0 keeps local order")
    func searchMerge() {
        let merged = UserChoiceMerge.mergedSearches(
            elements: [
                ("alt1", UserChoiceEntry(value: .bool(true), t: 0)),
                ("alt2", UserChoiceEntry(value: .bool(true), t: 0)),
                ("neu", UserChoiceEntry(value: .bool(true), t: 900)),
                ("geloescht", UserChoiceEntry(value: nil, t: 950)),
                ("fremd", UserChoiceEntry(value: .bool(true), t: 500)),
            ].map { (term: $0.0, entry: $0.1) },
            localOrder: ["alt2", "alt1"], cap: 3)
        #expect(merged == ["neu", "fremd", "alt2"])
    }

    @Test("search merge: one term in two spellings is one search, the newest statement about it decides")
    func searchMergeFoldsSpellings() {
        func merged(_ elements: [(String, Bool, Double)]) -> [String] {
            UserChoiceMerge.mergedSearches(
                elements: elements.map { (term: $0.0, entry: UserChoiceEntry(value: $0.1 ? .bool(true) : nil, t: $0.2)) },
                localOrder: [], cap: 8)
        }
        #expect(merged([("Krimi", true, 100), ("krimi", true, 900), ("jazz", true, 500)]) == ["krimi", "jazz"])
        #expect(merged([("Krimi", true, 100), ("krimi", false, 900)]).isEmpty, "a removed search came back in its other spelling")
        #expect(merged([("Krimi", true, 950), ("krimi", false, 900)]) == ["Krimi"], "searched again after the removal")
    }

    @Test("a value of a list or a table that does not read is set aside before a choice of another device is written over it")
    @MainActor func anUnreadableListIsSetAside() throws {
        let suite = "choice-aside-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let cloud = UserChoiceFakeCloud()
        let feed = "feed:aside"
        cloud.set([UserChoiceCatalog.searchPrefix + "jazz": UserChoiceEntry(value: .bool(true), t: 500).plist,
                   UserChoiceCatalog.hiddenPrefix + "book": UserChoiceEntry(value: .double(7), t: 500).plist,
                   UserChoiceCatalog.playlistPlayPrefix + "list": UserChoiceEntry(value: .double(400), t: 500).plist,
                   UserChoiceCatalog.feedBlockPrefix + feed: UserChoiceEntry(value: .bool(true), t: 500).plist],
                  forKey: KeyValueChoiceCarrier.blobKey)
        let keys = [RecentSearches.storageKey, AppStorageKeys.continueHiddenMarkers, AppStorageKeys.playlistPlays,
                    AppStorageKeys.blockedFeedKeys]
        for key in keys { defaults.set("not readable", forKey: key) }
        UserChoiceCloudSync(defaults: defaults, cloud: cloud, syncEnabled: { true }, now: { 1_000 }, idFormSettled: { true }).reconcile()
        #expect(defaults.stringArray(forKey: AppStorageKeys.blockedFeedKeys) == [feed], "the precondition: the choices were adopted")
        for key in keys {
            #expect(defaults.string(forKey: key) == nil, "the precondition: \(key) was written")
            #expect(defaults.string(forKey: CorruptStore.asideKey(key)) == "not readable", "the unreadable value of \(key) is gone")
        }
    }

    @Test("Recents merge: a ring without times keeps its local order, a dated foreign station goes first")
    func recentsMergeKeepsLocalOrderOnTies() {
        let a = RadioStation(id: "radio:rb:a", name: "A", streamURL: "http://a")
        let b = RadioStation(id: "radio:rb:b", name: "B", streamURL: "http://b")
        let c = RadioStation(id: "radio:rb:c", name: "C", streamURL: "http://c")
        let foreign = RadioStation(id: "radio:rb:f", name: "F", streamURL: "http://f")
        let merged = UserChoiceMerge.mergedRecents(
            elements: [(a, 0), (b, 0), (c, 0), (foreign, 900)].map { (station: $0.0, t: $0.1) },
            localOrder: ["radio:rb:c", "radio:rb:a", "radio:rb:b"], cap: 8)
        #expect(merged.map(\.station.id) == ["radio:rb:f", "radio:rb:c", "radio:rb:a", "radio:rb:b"],
                "the id decides only after time and local order")
        // Stations this device never held tie by id, and the cap still cuts.
        let unknown = UserChoiceMerge.mergedRecents(
            elements: [(b, 0), (a, 0), (c, 0)].map { (station: $0.0, t: $0.1) }, localOrder: [], cap: 2)
        #expect(unknown.map(\.station.id) == ["radio:rb:a", "radio:rb:b"])
    }

    @Test("Favorites keep local order; adopted stations append, oldest first")
    func favoritesOrder() {
        let a = RadioStation(id: "radio:rb:a", name: "A", streamURL: "http://a")
        let b = RadioStation(id: "radio:rb:b", name: "B", streamURL: "http://b")
        let c = RadioStation(id: "radio:rb:c", name: "C", streamURL: "http://c")
        let d = RadioStation(id: "radio:rb:d", name: "D", streamURL: "http://d")
        let merged = UserChoiceMerge.favoritesAppending(
            local: [a, b],
            adopted: [(d, 900), (c, 100), (a, 50)])
        #expect(merged.map(\.id) == ["radio:rb:a", "radio:rb:b", "radio:rb:c", "radio:rb:d"])
    }

    @Test func overflowDropsOldestBeyondCap() {
        let keys = UserChoiceMerge.overflowKeys(
            entries: [("k1", 100), ("k2", 300), ("k3", 200), ("k4", 300)],
            cap: 2)
        // Newest two survive (t=300 pair, tie-broken by key). `k1` and `k3` drop.
        #expect(Set(keys) == ["k1", "k3"])
        #expect(UserChoiceMerge.overflowKeys(entries: [("k1", 1)], cap: 2).isEmpty)
    }
}

@MainActor
struct UserChoiceCloudSyncTests {

    private func device(_ cloud: UserChoiceFakeCloud, now: Double)
        -> (sync: UserChoiceCloudSync, defaults: UserDefaults, suite: String) {
        let suite = "choice-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        var clock = now
        let sync = UserChoiceCloudSync(defaults: defaults, cloud: cloud,
                                       syncEnabled: { true },
                                       now: { clock += 1; return clock }, idFormSettled: { true })
        return (sync, defaults, suite)
    }

    @Test("sort and filter per show travel to the second device, a deletion as a tombstone")
    func showSortAndFilterTravel() {
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        let b = device(cloud, now: 2000)
        defer { cleanup(a.suite); cleanup(b.suite) }
        let sort = PodcastShowPreferences.sortKey(showId: "feed:tf5")
        let filter = PodcastShowPreferences.filterKey(showId: "feed:tf5")
        #expect(b.defaults.object(forKey: sort) == nil && b.defaults.object(forKey: filter) == nil,
                "B holds nothing before, or the case measures nothing")

        // A chooses oldest first and only unplayed, two gestures, the way the page stores.
        let chosen = PodcastShowPreferences(newestFirst: false, unplayedOnly: true)
        for choice in PodcastShowPreferences.allChoices {
            chosen.store(choice, showId: "feed:tf5", mode: .subscribed, defaults: a.defaults,
                         note: { value, key in a.sync.noteScalar(key: key, value: value) })
        }
        b.sync.reconcile()
        #expect(b.defaults.object(forKey: sort) as? Bool == false, "the sort arrives")
        #expect(b.defaults.object(forKey: filter) as? Bool == true, "the filter arrives")
        #expect(PodcastShowPreferences.load(showId: "feed:tf5", mode: .subscribed, defaults: b.defaults) == chosen,
                "B's page opens as A left it")

        a.defaults.removeObject(forKey: filter)
        a.sync.noteScalar(key: filter, value: nil)
        b.sync.reconcile()
        #expect(b.defaults.object(forKey: filter) == nil, "a removal travels as a tombstone")
        #expect(b.defaults.object(forKey: sort) as? Bool == false, "and takes nothing else with it")

        // The stock case, the one on the devices today: a sort stored by an
        // older build, never said to anyone. Only the reconcile can carry
        // it, and it carries exactly the travelling families.
        let oldSort = PodcastShowPreferences.sortKey(showId: "feed:tf5-old")
        a.defaults.set(false, forKey: oldSort)
        a.sync.reconcile()
        b.sync.reconcile()
        #expect(b.defaults.object(forKey: oldSort) as? Bool == false, "a sort from before this build arrives too")
    }

    /// A source switch chosen on A arrives on B and takes the one door of
    /// the sources, as a switch flipped on B does; a choice that is no
    /// source switch does not.
    @Test("an adopted source switch acts like one set here, another choice does not")
    func anAdoptedSourceSwitchTakesTheSourceDoor() {
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        let b = device(cloud, now: 2000)
        defer { cleanup(a.suite); cleanup(b.suite) }
        final class Doors { var taken = 0 }
        let doors = Doors()
        b.sync.sourcesAdopted = { doors.taken += 1 }

        a.defaults.set(true, forKey: AppStorageKeys.subsonicEnabled)
        a.sync.noteScalar(key: AppStorageKeys.subsonicEnabled, value: true)
        b.sync.reconcile()
        #expect(b.defaults.object(forKey: AppStorageKeys.subsonicEnabled) as? Bool == true, "the precondition: the switch arrived")
        #expect(doors.taken == 1, "the adopted switch left the clients as they were")

        a.sync.noteScalar(key: "musicSortOption", value: "nameZA")
        b.sync.reconcile()
        #expect(b.defaults.object(forKey: "musicSortOption") as? String == "nameZA", "the precondition: the sort arrived")
        #expect(doors.taken == 1, "a choice that is no source switch took the source door")

        let notTravelling = UserChoiceCatalog.sourceSwitches.filter { UserChoiceCatalog.statics[$0] != .travels }
        #expect(notTravelling.isEmpty, "a source switch that does not travel names nothing: \(notTravelling)")
    }

    /// Plan A: what the adoption announces is what an open show page and its
    /// sheet ask the rule with, and reading again gives B what A chose.
    @Test("An adoption reports the values of the show so that the open page reads them again, and only for this show")
    func anAdoptionTellsTheOpenShowPage() {
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        let b = device(cloud, now: 2000)
        defer { cleanup(a.suite); cleanup(b.suite) }
        let show = "feed:adopt-\(UUID().uuidString)"
        let heard = Mutex<[[String]]>([])
        let token = NotificationCenter.default.addObserver(forName: .userChoicesAdopted, object: nil, queue: nil) { note in
            let keys = PodcastShowPreferences.adoptedKeys(note.userInfo)
            heard.withLock { $0.append(keys) }
        }
        defer { NotificationCenter.default.removeObserver(token) }

        // A chooses oldest first and a speed for the show, the way page and sheet store.
        let chosen = PodcastShowPreferences(newestFirst: false, unplayedOnly: false)
        chosen.store(\.newestFirst, showId: show, mode: .subscribed, defaults: a.defaults,
                     note: { value, key in a.sync.noteScalar(key: key, value: value) })
        a.defaults.set(Float(1.5), forKey: AppStorageKeys.podcastShowRate(show))
        a.sync.noteScalar(key: AppStorageKeys.podcastShowRate(show), value: 1.5)
        #expect(PodcastShowPreferences.load(showId: show, mode: .subscribed, defaults: b.defaults) == .default,
                "B's open page shows the default before, or the case measures nothing")

        b.sync.reconcile()
        let announced = heard.withLock { $0.flatMap { $0 } }
        #expect(PodcastShowPreferences.adoptionTouches(announced, showId: show), "the open page is told")
        #expect(!PodcastShowPreferences.adoptionTouches(announced, showId: show + "-other"), "I3: another show is not")
        #expect(PodcastShowPreferences.load(showId: show, mode: .subscribed, defaults: b.defaults) == chosen,
                "reading again shows what A chose")
        #expect((b.defaults.object(forKey: AppStorageKeys.podcastShowRate(show)) as? NSNumber)?.floatValue == 1.5,
                "and the sheet's speed")
    }

    /// An earlier version cleaned the speed of a book away when the server's
    /// list did not name it, and left the stamp. Nobody clears the speed of a
    /// book, so a stamp without one is no choice: it neither travels nor
    /// holds up the speed another device has.
    @Test("a speed an earlier version cleaned away comes back from the other device, and its removal does not travel")
    func aCleanedSpeedComesBack() {
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        let b = device(cloud, now: 2000)
        defer { cleanup(a.suite); cleanup(b.suite) }
        let book = "cleaned-book-\(UUID().uuidString)"
        let key = AppStorageKeys.playbackRate(book)
        func speed(_ defaults: UserDefaults) -> Float? { (defaults.object(forKey: key) as? NSNumber)?.floatValue }
        func inTheDocument() -> UserChoiceEntry? {
            UserChoiceEntry.from(plist: (cloud.storage[UserChoiceCloudSync.blobKey] as? [String: Any])?[key])
        }

        // A sets a speed the way the player does, B takes it.
        a.defaults.set(Float(1.5), forKey: key)
        a.sync.noteScalar(key: key, value: 1.5)
        b.sync.reconcile()
        #expect(speed(b.defaults) == 1.5, "the precondition: B holds the speed")

        // What the cleanup of an earlier version left on A: the stamp alone.
        a.defaults.removeObject(forKey: key)
        a.sync.reconcile()
        #expect(speed(a.defaults) == 1.5, "A does not take the speed back")
        #expect(inTheDocument()?.value == .double(1.5), "the removal travels")
        b.sync.reconcile()
        #expect(speed(b.defaults) == 1.5, "B lost its speed")

        // Nor where the document has no word of the book.
        a.defaults.removeObject(forKey: key)
        var document = cloud.storage[UserChoiceCloudSync.blobKey] as? [String: Any] ?? [:]
        document[key] = nil
        cloud.storage[UserChoiceCloudSync.blobKey] = document
        a.sync.reconcile()
        #expect(inTheDocument() == nil, "a stamp without a speed went out as a removal")
    }

    private func cleanup(_ suite: String) {
        UserDefaults().removePersistentDomain(forName: suite)
    }

    /// A server address that worked on A is offered on B under the address
    /// field; only address, service and date travel, and a forget travels
    /// as a tombstone. B connects to nothing by itself: the register is a
    /// suggestion, not a configuration.
    @Test("A known server address travels A → B, without credentials; forgetting travels along")
    func knownServerTravels() {
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        let b = device(cloud, now: 2000)
        defer { cleanup(a.suite); cleanup(b.suite) }

        KnownServers.remember("https://music.example", service: .subsonic, now: 1_700_000_000, defaults: a.defaults)
        a.sync.noteKnownServers()
        b.sync.reconcile()
        let offered = KnownServers.suggestions(for: .subsonic, defaults: b.defaults)
        #expect(offered.map(\.url) == ["https://music.example"])
        #expect(offered.first?.lastSuccessAt == 1_700_000_000)
        #expect(b.defaults.string(forKey: AppStorageKeys.subsonicServerURL) == nil,
                "the address is offered, not configured")
        // Nothing in the blob but address, service and date.
        let blob = cloud.storage[UserChoiceCloudSync.blobKey] as? [String: Any] ?? [:]
        let keys = blob.keys.filter { $0.hasPrefix(UserChoiceCatalog.knownServerPrefix) }
        #expect(keys == ["knownServer.subsonic|https://music.example"])
        for key in blob.keys {
            let lower = key.lowercased()
            #expect(!lower.contains("password") && !lower.contains("token") && !lower.contains("username"),
                    "a credential in the blob: \(key)")
        }
        // Forgotten on A: gone on B.
        KnownServers.forget(KnownServer(url: "https://music.example", service: .subsonic, lastSuccessAt: 0),
                            defaults: a.defaults)
        a.sync.noteKnownServers(removed: "subsonic|https://music.example")
        b.sync.reconcile()
        #expect(KnownServers.suggestions(for: .subsonic, defaults: b.defaults).isEmpty)
    }

    /// A server removed on A reaches B through the choices; its headers,
    /// which may carry an access secret, leave B's keychain with it, and
    /// the header table does not bring the server back.
    @Test("a server forgotten through the choices takes its headers along, and the table names it no more")
    func forgottenServerTakesItsHeaders() throws {
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        let b = device(cloud, now: 2000)
        defer { cleanup(a.suite); cleanup(b.suite) }
        let base = try #require(URL(string: "https://headers-\(UUID().uuidString.prefix(6)).example/abs"))
        let keys = ServerHeadersWayTests.MemoryKeys()
        try ServerHeaders.$witness.withValue(keys.keys()) {
            try #require(ServerHeaders.set([.init(name: "X-Maer-Gate", value: "secret")], for: base))
            KnownServers.remember(base.absoluteString, service: .audiobookshelf, now: 1_700_000_000, defaults: a.defaults)
            a.sync.noteKnownServers()
            b.sync.reconcile()
            #expect(KnownServers.suggestions(for: .audiobookshelf, defaults: b.defaults).map(\.url) == [base.absoluteString])
            KnownServers.forget(KnownServer(url: base.absoluteString, service: .audiobookshelf, lastSuccessAt: 0),
                                defaults: a.defaults)
            a.sync.noteKnownServers(removed: "audiobookshelf|\(base.absoluteString)")
            b.sync.reconcile()
            #expect(KnownServers.suggestions(for: .audiobookshelf, defaults: b.defaults).isEmpty)
            // The items of headers; the moment of the removal stays beside them as its tombstone.
            #expect(keys.state.withLock { $0.items.keys.filter { $0.hasPrefix(ServerHeaders.accountPrefix) } }.isEmpty,
                    "the headers stayed after the server was removed")
            #expect(keys.state.withLock { $0.bases }.isEmpty, "the register still names the server")
            #expect(ServerHeaders.entries()?.isEmpty == true, "the header table brings the server back")
        }
    }

    /// Subscriptions travel: A subscribes, B (without a server) gets the address to
    /// follow; A unsubscribes, B gets the tombstone. A device WITH a
    /// podcast server applies nothing (the server is its truth) and
    /// leaves the stamp, so that it is still offered later.
    @Test("Subscriptions travel as a family: subscribe, unsubscribe, server device ignored")
    func subscriptionsTravel() {
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        let b = device(cloud, now: 2000)
        defer { cleanup(a.suite); cleanup(b.suite) }
        var adoptedOnB: [(feedURL: String, t: Double)] = []
        var removedOnB: [String] = []
        b.sync.subscriptionAdopter = { added, removed in adoptedOnB += added; removedOnB += removed }
        b.sync.localSubscriptions = { [:] }
        a.sync.localSubscriptions = { ["feedkey-a": "https://example.org/feed.xml"] }

        a.sync.noteSubscription(feedURL: "https://example.org/feed.xml", subscribed: true)
        b.sync.reconcile()
        #expect(adoptedOnB.map(\.feedURL) == ["https://example.org/feed.xml"])
        #expect(removedOnB.isEmpty)
        // Nothing but the address in the blob, under the family's key.
        let blob = cloud.storage[UserChoiceCloudSync.blobKey] as? [String: Any] ?? [:]
        let keys = blob.keys.filter { $0.hasPrefix(UserChoiceCatalog.subscriptionPrefix) }
        #expect(keys == [UserChoiceCatalog.subscriptionPrefix + PodcastIdentity.feedKey("https://example.org/feed.xml")])

        // B followed the feed (its store now lists it). A unsubscribes: the
        // tombstone reaches B.
        adoptedOnB = []
        b.sync.localSubscriptions = { [PodcastIdentity.feedKey("https://example.org/feed.xml"): "https://example.org/feed.xml"] }
        a.sync.localSubscriptions = { [:] }
        a.sync.noteSubscription(feedURL: "https://example.org/feed.xml", subscribed: false)
        b.sync.reconcile()
        #expect(removedOnB == [PodcastIdentity.feedKey("https://example.org/feed.xml")])
        #expect(adoptedOnB.isEmpty)

        // A device with a podcast server applies the family too (and hands
        // the change to its server in the next gpodder round). Its refusal
        // used to be where the family and the server drifted apart.
        let suiteC = "choice-test-\(UUID().uuidString)"
        let defaultsC = UserDefaults(suiteName: suiteC)!
        defer { cleanup(suiteC) }
        var clockC: Double = 3000
        let c = UserChoiceCloudSync(defaults: defaultsC, cloud: cloud, syncEnabled: { true },
                                    now: { clockC += 1; return clockC }, idFormSettled: { true })
        var adoptedOnC = 0
        c.subscriptionAdopter = { added, removed in adoptedOnC += added.count + removed.count }
        c.localSubscriptions = { [:] }
        a.sync.noteSubscription(feedURL: "https://example.org/other.xml", subscribed: true)
        c.reconcile()
        // Two statements stand in the blob for C: A's new subscription and
        // A's tombstone of the first feed; both are handed to the adopter.
        #expect(adoptedOnC == 2, "a server device applies the family like any other")
        // And an unloaded store writes no tombstones: nil says nothing.
        b.sync.localSubscriptions = { nil }
        b.sync.reconcile()
        let after = cloud.storage[UserChoiceCloudSync.blobKey] as? [String: Any] ?? [:]
        let otherKey = UserChoiceCatalog.subscriptionPrefix + PodcastIdentity.feedKey("https://example.org/other.xml")
        #expect(UserChoiceEntry.from(plist: after[otherKey])?.value != nil, "B unloaded must not bury A's subscription")
    }

    /// "Not in the store" is not "unsubscribed": while B still follows the
    /// account's feeds (or one of them failed to load), a second reconcile
    /// must neither bury the missing ones for the whole account nor stamp
    /// them as held. Only the person's unsubscribe writes a tombstone.
    @Test("Unfinished adoption: no tombstones, no stamps, open subscriptions are offered again; only unsubscribing buries")
    func unfinishedAdoptionWritesNoTombstones() {
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        let b = device(cloud, now: 2000)
        defer { cleanup(a.suite); cleanup(b.suite) }
        let feeds = (1...5).map { "https://example.org/feed\($0).xml" }
        let keys = feeds.map { PodcastIdentity.feedKey($0) }
        func cloudKey(_ i: Int) -> String { UserChoiceCatalog.subscriptionPrefix + keys[i] }
        a.sync.localSubscriptions = { Dictionary(uniqueKeysWithValues: zip(keys, feeds)) }
        for feed in feeds { a.sync.noteSubscription(feedURL: feed, subscribed: true) }

        var offeredOnB: [String] = []
        b.sync.subscriptionAdopter = { added, _ in offeredOnB += added.map(\.feedURL) }
        // B's store is loaded and empty, then follows 3 of 5 (2 still open:
        // slow, dead or waiting for a login).
        b.sync.localSubscriptions = { [:] }
        b.sync.reconcile()
        #expect(offeredOnB.count == 5)
        b.sync.localSubscriptions = { Dictionary(uniqueKeysWithValues: zip(keys.prefix(3), feeds.prefix(3))) }
        offeredOnB = []
        b.sync.reconcile()
        // (a) No tombstone in the blob, all five statements unchanged.
        let blob = cloud.storage[UserChoiceCloudSync.blobKey] as? [String: Any] ?? [:]
        for i in 0..<5 {
            #expect(UserChoiceEntry.from(plist: blob[cloudKey(i)])?.value == .string(feeds[i]),
                    "statement \(i) must survive an unfinished adoption")
        }
        // (b) The two open ones are offered again, and carry no stamp on B.
        #expect(Set(offeredOnB) == Set(feeds.suffix(2)), "open statements are re-offered")
        #expect(b.sync.localStamps() != nil, "the precondition: the stamps are read")
        #expect(b.sync.localStamps()?[cloudKey(3)] == nil && b.sync.localStamps()?[cloudKey(4)] == nil,
                "no stamp before the feed is held")
        // Once held, nothing is offered any more.
        b.sync.localSubscriptions = { Dictionary(uniqueKeysWithValues: zip(keys, feeds)) }
        offeredOnB = []
        b.sync.reconcile()
        #expect(offeredOnB.isEmpty)
        // (c) The person's unsubscribe on B is the ONE way to a tombstone,
        // stamped with B's now, and A follows.
        var removedOnA: [String] = []
        a.sync.subscriptionAdopter = { _, removed in removedOnA += removed }
        b.sync.localSubscriptions = { Dictionary(uniqueKeysWithValues: zip(keys.prefix(4), feeds.prefix(4))) }
        b.sync.noteSubscription(feedURL: feeds[4], subscribed: false)
        let after = cloud.storage[UserChoiceCloudSync.blobKey] as? [String: Any] ?? [:]
        let tombstone = UserChoiceEntry.from(plist: after[cloudKey(4)])
        #expect(tombstone?.value == nil && (tombstone?.t ?? 0) > 2000, "tombstone from the unsubscribe, stamped now")
        a.sync.reconcile()
        #expect(removedOnA == [keys[4]])
    }

    /// A tombstone that carries the value's own stamp (an old install's
    /// derived loop) must not freeze the account: the device that holds the
    /// value writes it back, the other device adopts it. Stamp zero stays
    /// the honest tie (pre-family stock against a legacy removal).
    @Test("Tie of value against tombstone with the same stamp: the held value travels, stamp zero stays")
    func heldValueBeatsATombstoneWithTheSameStamp() {
        let value = UserChoiceEntry(value: .string("https://example.org/feed.xml"), t: 5000)
        let tombstone = UserChoiceEntry(value: nil, t: 5000)
        #expect(UserChoiceMerge.decide(local: value, cloud: tombstone) == .push(5000))
        // Red probes: a NEWER tombstone still wins, and stamp zero ties.
        #expect(UserChoiceMerge.decide(local: value, cloud: UserChoiceEntry(value: nil, t: 6000)) == .adopt)
        #expect(UserChoiceMerge.decide(local: UserChoiceEntry(value: .bool(true), t: 0),
                                       cloud: UserChoiceEntry(value: nil, t: 0)) == .none)
        // The whole way: the blob holds the frozen tombstone, A holds the
        // value with the same stamp, B holds nothing.
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        let b = device(cloud, now: 2000)
        defer { cleanup(a.suite); cleanup(b.suite) }
        let feed = "https://example.org/frozen.xml"
        let key = UserChoiceCatalog.subscriptionPrefix + PodcastIdentity.feedKey(feed)
        cloud.storage[UserChoiceCloudSync.blobKey] = [key: UserChoiceEntry(value: nil, t: 5000).plist]
        a.sync._seedStampsForWitness([key: 5000.0])
        a.sync.localSubscriptions = { [PodcastIdentity.feedKey(feed): feed] }
        a.sync.reconcile()
        let blob = cloud.storage[UserChoiceCloudSync.blobKey] as? [String: Any] ?? [:]
        #expect(UserChoiceEntry.from(plist: blob[key])?.value == .string(feed), "A writes the held value back")
        var offeredOnB: [String] = []
        b.sync.subscriptionAdopter = { added, _ in offeredOnB += added.map(\.feedURL) }
        b.sync.localSubscriptions = { [:] }
        b.sync.reconcile()
        #expect(offeredOnB == [feed], "B adopts the value that was frozen behind the tombstone")
    }

    /// Absence is not deletion: the cloud carries an address B has not
    /// adopted yet; B signs in somewhere else in that window. The address
    /// must survive, because only a forget on a device may bury it.
    @Test("An entry that B has not adopted yet does not die at B's next sign-in, whether it stands in B's store already or is still on its way",
          arguments: [true, false])
    func absenceIsNotDeletion(standsInBsStore: Bool) {
        let phone = UserChoiceFakeCloud(), tablet = phone.anotherDevice()
        let a = device(phone, now: 1000)
        let b = device(tablet, now: 2000)
        defer { cleanup(a.suite); cleanup(b.suite) }
        KnownServers.remember("https://y.example", service: .gpodder, now: 1_700_000_000, defaults: a.defaults)
        a.sync.noteKnownServers()
        if standsInBsStore { tablet.deliver() }
        // B has not reconciled; it signs in at Z.
        KnownServers.remember("https://z.example", service: .jellyfin, now: 1_700_000_500, defaults: b.defaults)
        b.sync.noteKnownServers()
        #expect(KnownServers.all(defaults: b.defaults).map(\.url) == ["https://z.example"], "the precondition: B adopted nothing yet")
        #expect(phone.deliver() == [UserChoiceCloudSync.blobKey], "the precondition: B's document reached A")
        a.sync.reconcile()
        // Y survives on A (Z arrives beside it, not instead of it).
        #expect(KnownServers.all(defaults: a.defaults).contains { $0.url == "https://y.example" && $0.service == .gpodder })
        #expect(Set(KnownServers.all(defaults: a.defaults).map(\.url)) == ["https://y.example", "https://z.example"])
        tablet.deliver()
        b.sync.reconcile()
        #expect(Set(KnownServers.all(defaults: b.defaults).map(\.url)) == ["https://y.example", "https://z.example"])
        // Adopting writes nothing back: no ping-pong.
        let before = tablet.storage[UserChoiceCloudSync.blobKey] as? [String: Any] ?? [:]
        b.sync.noteKnownServers()
        let after = tablet.storage[UserChoiceCloudSync.blobKey] as? [String: Any] ?? [:]
        #expect(!before.isEmpty && NSDictionary(dictionary: before).isEqual(to: after))
    }

    @Test("Credentials in the address never travel: the register remembers the host")
    func userInfoNeverTravels() {
        #expect(KnownServers.normalized("https://name:geheim@abs.example/") == "https://abs.example")
        #expect(KnownServers.normalized("https://abs.example/") == "https://abs.example")
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        defer { cleanup(a.suite) }
        KnownServers.remember("https://name:geheim@abs.example", service: .audiobookshelf, defaults: a.defaults)
        a.sync.noteKnownServers()
        let blob = cloud.storage[UserChoiceCloudSync.blobKey] as? [String: Any] ?? [:]
        #expect(blob.keys.contains("knownServer.audiobookshelf|https://abs.example"))
        // Neither the keys nor the values of the document, and nothing this
        // device keeps of it, names the person or the password.
        let kept = defaults(of: a.suite)
        for (place, text) in [("the document", "\(cloud.storage)"), ("the device", "\(kept)")] {
            #expect(!text.contains("geheim") && !text.contains("@abs"), "\(place): \(text)")
        }
        #expect(!kept.isEmpty, "the precondition: the register was kept")
        #expect(KnownServers.all(defaults: a.defaults).map(\.url) == ["https://abs.example"])
    }

    /// Everything the settings of a device hold, a stored body as its text.
    private func defaults(of suite: String) -> [String: String] {
        (UserDefaults().persistentDomain(forName: suite) ?? [:])
            .mapValues { ($0 as? Data).map { String(decoding: $0, as: UTF8.self) } ?? "\($0)" }
    }

    @Test("A scalar choice travels A → B; B's never-set does not overwrite")
    func scalarTravels() {
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        let b = device(cloud, now: 2000)
        defer { cleanup(a.suite); cleanup(b.suite) }

        a.defaults.set("author", forKey: AppStorageKeys.librarySortOption)
        a.sync.noteScalar(key: AppStorageKeys.librarySortOption, value: "author")
        b.sync.reconcile()
        #expect(b.defaults.string(forKey: AppStorageKeys.librarySortOption) == "author")

        // B never chose anything else. A plain reconcile on A changes nothing.
        a.sync.reconcile()
        #expect(a.defaults.string(forKey: AppStorageKeys.librarySortOption) == "author")
    }

    @Test("The adoption echo does not re-stamp — a later foreign action still wins")
    func adoptionEchoDoesNotRestamp() {
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        let b = device(cloud, now: 2000)
        defer { cleanup(a.suite); cleanup(b.suite) }

        a.defaults.set("title", forKey: AppStorageKeys.podcastSortOption)
        a.sync.noteScalar(key: AppStorageKeys.podcastSortOption, value: "title")
        b.sync.reconcile()
        // The surface's onChange fires after adoption and re-notes the same
        // value. The note must align, not advance, the stamp.
        b.sync.noteScalar(key: AppStorageKeys.podcastSortOption, value: "title")
        let blob = cloud.storage[UserChoiceCloudSync.blobKey] as? [String: Any]
        let entry = UserChoiceEntry.from(plist: blob?[AppStorageKeys.podcastSortOption])
        #expect((entry?.t ?? -1) < 2000)   // still A's stamp, not B's clock
    }

    @Test("Pre-family stock travels at t = 0 and loses against a real action")
    func stockTravelsWeak() {
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        let b = device(cloud, now: 2000)
        defer { cleanup(a.suite); cleanup(b.suite) }

        // A holds an OLD, unstamped choice (pre-family build) …
        a.defaults.set("author", forKey: AppStorageKeys.librarySortOption)
        a.sync.reconcile()
        // … which reaches a device that never chose:
        b.sync.reconcile()
        #expect(b.defaults.string(forKey: AppStorageKeys.librarySortOption) == "author")
        // B now ACTS. The real action beats the stock everywhere.
        b.defaults.set("duration", forKey: AppStorageKeys.librarySortOption)
        b.sync.noteScalar(key: AppStorageKeys.librarySortOption, value: "duration")
        a.sync.reconcile()
        #expect(a.defaults.string(forKey: AppStorageKeys.librarySortOption) == "duration")
    }

    @Test("Deliberate clear travels as tombstone; never-set stays distinguishable")
    func clearTravels() {
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        let b = device(cloud, now: 2000)
        defer { cleanup(a.suite); cleanup(b.suite) }

        a.defaults.set("X", forKey: AppStorageKeys.radioRegionState)
        a.sync.noteScalar(key: AppStorageKeys.radioRegionState, value: "X")
        b.sync.reconcile()
        #expect(b.defaults.string(forKey: AppStorageKeys.radioRegionState) == "X")

        // B clears deliberately. A follows.
        b.defaults.removeObject(forKey: AppStorageKeys.radioRegionState)
        b.sync.noteScalar(key: AppStorageKeys.radioRegionState, value: nil)
        a.sync.reconcile()
        #expect(a.defaults.string(forKey: AppStorageKeys.radioRegionState) == nil)
    }

    @Test("Adopting a region clears the derived query-name cache")
    func regionAdoptionClearsQueryNames() {
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        let b = device(cloud, now: 2000)
        defer { cleanup(a.suite); cleanup(b.suite) }

        b.defaults.set(["Old Region", "Old Variant"], forKey: AppStorageKeys.radioRegionQueryNames)
        a.defaults.set("Bayern", forKey: AppStorageKeys.radioRegionState)
        a.sync.noteScalar(key: AppStorageKeys.radioRegionState, value: "Bayern")
        b.sync.reconcile()
        #expect(b.defaults.string(forKey: AppStorageKeys.radioRegionState) == "Bayern")
        #expect(b.defaults.array(forKey: AppStorageKeys.radioRegionQueryNames) == nil)
    }

    @Test("Favorites merge element-wise, keep local order, tombstone removes")
    func favoritesTravel() {
        let phone = UserChoiceFakeCloud(), tablet = phone.anotherDevice()
        let a = device(phone, now: 1000)
        let b = device(tablet, now: 2000)
        defer { cleanup(a.suite); cleanup(b.suite) }

        let x = RadioStation(id: "radio:rb:x", name: "X", streamURL: "http://x")
        let y = RadioStation(id: "radio:rb:y", name: "Y", streamURL: "http://y")
        let z = RadioStation(id: "radio:rb:z", name: "Z", streamURL: "http://z")

        RadioStore.replaceFavorites([x, y], defaults: a.defaults)
        a.sync.noteFavorite(x, added: true)
        a.sync.noteFavorite(y, added: true)
        RadioStore.replaceFavorites([z], defaults: b.defaults)
        b.sync.noteFavorite(z, added: true)

        // Neither saw the other's document; B's was the last to arrive.
        phone.deliver()
        a.sync.reconcile()
        tablet.deliver()
        b.sync.reconcile()
        // B keeps its own order first, adopted append in event order.
        #expect(RadioStore.favorites(defaults: b.defaults).map(\.id)
                == ["radio:rb:z", "radio:rb:x", "radio:rb:y"])
        #expect(RadioStore.favorites(defaults: a.defaults).map(\.id)
                == ["radio:rb:x", "radio:rb:y", "radio:rb:z"])

        // Unfavorite on A removes on B. And does not resurrect.
        RadioStore.replaceFavorites([y, z], defaults: a.defaults)
        a.sync.noteFavorite(x, added: false)
        tablet.deliver()
        b.sync.reconcile()
        #expect(!RadioStore.favorites(defaults: b.defaults).map(\.id).contains("radio:rb:x"))
        b.sync.reconcile()
        #expect(!RadioStore.favorites(defaults: b.defaults).map(\.id).contains("radio:rb:x"))
    }

    /// The last-heard stations travel: both devices see both, newest play
    /// first; a removal on one device is a tombstone and takes the station
    /// off the other, and it does not come back on the next reconcile.
    @Test("Radio histories travel: both see both, removing on A is followed by B")
    func recentStationsTravel() {
        let phone = UserChoiceFakeCloud(), tablet = phone.anotherDevice()
        let a = device(phone, now: 1000)
        let b = device(tablet, now: 2000)
        defer { cleanup(a.suite); cleanup(b.suite) }

        let x = RadioStation(id: "radio:rb:x", name: "X", streamURL: "http://x")
        let y = RadioStation(id: "radio:rb:y", name: "Y", streamURL: "http://y")

        RadioStore.recordRecent(x, defaults: a.defaults)
        a.sync.noteRecentStation(x, removed: false)
        RadioStore.recordRecent(y, defaults: b.defaults)
        b.sync.noteRecentStation(y, removed: false)

        // Neither saw the other's document; B's was the last to arrive.
        phone.deliver()
        a.sync.reconcile()
        tablet.deliver()
        b.sync.reconcile()
        #expect(Set(RadioStore.recents(defaults: a.defaults).map(\.id)) == ["radio:rb:x", "radio:rb:y"])
        #expect(Set(RadioStore.recents(defaults: b.defaults).map(\.id)) == ["radio:rb:x", "radio:rb:y"])
        #expect(RadioStore.recents(defaults: b.defaults).first?.id == "radio:rb:y",
                "the newer play stands first")
        #expect(RadioStore.recentTimes(defaults: a.defaults)["radio:rb:y"] != nil,
                "the adopted station carries its play moment")

        RadioStore.removeRecent(id: "radio:rb:x", defaults: a.defaults)
        a.sync.noteRecentStation(x, removed: true)
        tablet.deliver()
        b.sync.reconcile()
        #expect(!RadioStore.recents(defaults: b.defaults).map(\.id).contains("radio:rb:x"))
        b.sync.reconcile()
        phone.deliver()
        a.sync.reconcile()
        #expect(!RadioStore.recents(defaults: a.defaults).map(\.id).contains("radio:rb:x"),
                "the removed station came back")
    }

    @Test("a station heard again and a term searched again come first, here and on the other device")
    func againComesFirst() {
        let phone = UserChoiceFakeCloud(), tablet = phone.anotherDevice()
        let a = device(phone, now: 1000)
        let b = device(tablet, now: 2000)
        defer { cleanup(a.suite); cleanup(b.suite) }
        let x = RadioStation(id: "radio:rb:x", name: "X", streamURL: "http://x")
        let y = RadioStation(id: "radio:rb:y", name: "Y", streamURL: "http://y")
        // The app's encoder leaves the order of the fields open, so the same
        // station is the same statement only now and then.
        a.sync.stationEncode = {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            return try encoder.encode($0)
        }
        for station in [x, y, x] {
            RadioStore.recordRecent(station, defaults: a.defaults)
            a.sync.noteRecentStation(station, removed: false)
        }
        for term in ["dlf", "zeit", "dlf"] {
            a.defaults.set([term] + RecentSearches.list(defaults: a.defaults).filter { $0 != term }, forKey: RecentSearches.storageKey)
            a.sync.noteSearch(term, removed: false)
        }
        tablet.deliver()
        b.sync.reconcile()
        a.sync.reconcile()
        for (name, defaults) in [("here", a.defaults), ("on the other device", b.defaults)] {
            #expect(RadioStore.recents(defaults: defaults).map(\.id) == ["radio:rb:x", "radio:rb:y"], "the station heard last, \(name)")
            #expect(RecentSearches.list(defaults: defaults) == ["dlf", "zeit"], "the term searched last, \(name)")
        }
    }

    @Test("what another device heard is taken without a word of its own: its moment stays")
    func takingIsNoPlay() {
        let phone = UserChoiceFakeCloud(), tablet = phone.anotherDevice()
        let a = device(phone, now: 1000)
        let b = device(tablet, now: 2000)
        defer { cleanup(a.suite); cleanup(b.suite) }
        let x = RadioStation(id: "radio:rb:x", name: "X", streamURL: "http://x")
        a.sync.noteRecentStation(x, removed: false)
        tablet.deliver()
        let before = tablet.storage[UserChoiceCloudSync.blobKey] as? NSDictionary
        b.sync.reconcile()
        b.sync.reconcile()
        #expect(RadioStore.recents(defaults: b.defaults).map(\.id) == ["radio:rb:x"], "the precondition: it was taken")
        #expect(tablet.storage[UserChoiceCloudSync.blobKey] as? NSDictionary == before, "taking the station said it again")
    }

    @Test("Recent searches: union by event time, explicit remove travels")
    func searchesTravel() {
        let phone = UserChoiceFakeCloud(), tablet = phone.anotherDevice()
        let a = device(phone, now: 1000)
        let b = device(tablet, now: 2000)
        defer { cleanup(a.suite); cleanup(b.suite) }

        a.defaults.set(["dlf"], forKey: RecentSearches.storageKey)
        a.sync.noteSearch("dlf", removed: false)
        b.defaults.set(["zeit"], forKey: RecentSearches.storageKey)
        b.sync.noteSearch("zeit", removed: false)

        // Neither saw the other's document; B's was the last to arrive.
        // Both list the later search first.
        phone.deliver()
        a.sync.reconcile()
        #expect(RecentSearches.list(defaults: a.defaults) == ["zeit", "dlf"])
        tablet.deliver()
        b.sync.reconcile()
        #expect(RecentSearches.list(defaults: b.defaults) == ["zeit", "dlf"])

        // Removing on B travels to A.
        b.defaults.set(["dlf"], forKey: RecentSearches.storageKey)
        b.sync.noteSearch("zeit", removed: true)
        phone.deliver()
        a.sync.reconcile()
        #expect(RecentSearches.list(defaults: a.defaults) == ["dlf"])
    }

    @Test("Clearing the searches clears the ones the cap pushed off the list too: none comes back, on neither device, and a new search still travels",
          arguments: [true, false])
    func clearedSearchesStayGone(syncedAtTheClear: Bool) {
        let cloud = UserChoiceFakeCloud()
        let suite = "choice-clear-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        var clock = 1000.0
        var on = true
        let a = UserChoiceCloudSync(defaults: defaults, cloud: cloud, syncEnabled: { on },
                                    now: { clock += 1; return clock }, idFormSettled: { true })
        let b = device(cloud, now: 5000)
        defer { cleanup(suite); cleanup(b.suite) }
        for index in 0..<(RecentSearches.cap + 3) {
            let term = "term-\(index)"
            defaults.set(Array(([term] + RecentSearches.list(defaults: defaults)).prefix(RecentSearches.cap)),
                         forKey: RecentSearches.storageKey)
            a.noteSearch(term, removed: false)
        }
        a.reconcile()
        b.sync.reconcile()
        #expect(RecentSearches.list(defaults: b.defaults).count == RecentSearches.cap, "the precondition: the searches arrived")

        on = syncedAtTheClear
        let listed = RecentSearches.list(defaults: defaults)
        defaults.removeObject(forKey: RecentSearches.storageKey)
        a.noteSearchesCleared(listed)
        on = true
        a.reconcile()
        b.sync.reconcile()
        #expect(RecentSearches.list(defaults: b.defaults).isEmpty, "the other device lists older searches after the clear")
        #expect(RecentSearches.list(defaults: defaults).isEmpty)

        b.defaults.set(["new"], forKey: RecentSearches.storageKey)
        b.sync.noteSearch("new", removed: false)
        a.reconcile()
        #expect(RecentSearches.list(defaults: defaults) == ["new"], "older searches came back with a new one")
    }

    @Test("The standby pointer travels — but never onto a finished item")
    func standbyPointerGuard() {
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        let b = device(cloud, now: 2000)
        defer { cleanup(a.suite); cleanup(b.suite) }

        a.defaults.set("rss:feed:ep1", forKey: AppStorageKeys.lastPlayedItemId)
        a.sync.noteScalar(key: AppStorageKeys.lastPlayedItemId, value: "rss:feed:ep1")

        // B knows the episode as FINISHED by numbers. Adoption is refused.
        b.defaults.set([3600.0, 1000.0, 3600.0],
                       forKey: AppStorageKeys.localPosition("rss:feed:ep1"))
        b.sync.reconcile()
        #expect(b.defaults.string(forKey: AppStorageKeys.lastPlayedItemId) == nil)

        // Unfinished on a third device: adoption goes through.
        let c = device(cloud, now: 3000)
        defer { cleanup(c.suite) }
        c.sync.reconcile()
        #expect(c.defaults.string(forKey: AppStorageKeys.lastPlayedItemId) == "rss:feed:ep1")
    }

    @Test("Continue-hidden markers travel; un-hide travels as tombstone")
    func hiddenMarkersTravel() {
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        let b = device(cloud, now: 2000)
        defer { cleanup(a.suite); cleanup(b.suite) }

        a.defaults.set(["book1": 555.0], forKey: AppStorageKeys.continueHiddenMarkers)
        a.sync.noteHidden(id: "book1", marker: 555.0)
        b.sync.reconcile()
        #expect(ContinueHiddenStore.markers(defaults: b.defaults)["book1"] == 555.0)

        b.defaults.set([:], forKey: AppStorageKeys.continueHiddenMarkers)
        b.sync.noteHidden(id: "book1", marker: nil)
        a.sync.reconcile()
        #expect(ContinueHiddenStore.markers(defaults: a.defaults)["book1"] == nil)
    }

    @Test("Per-title tempo and per-show settings travel as dynamic scalars")
    func dynamicScalarsTravel() {
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        let b = device(cloud, now: 2000)
        defer { cleanup(a.suite); cleanup(b.suite) }

        a.defaults.set(1.25, forKey: AppStorageKeys.playbackRate("bookX"))
        a.sync.noteScalar(key: AppStorageKeys.playbackRate("bookX"), value: 1.25)
        a.defaults.set("latest", forKey: AppStorageKeys.podcastInboxMode("feed:one"))
        a.sync.noteScalar(key: AppStorageKeys.podcastInboxMode("feed:one"), value: "latest")

        b.sync.reconcile()
        #expect(b.defaults.double(forKey: AppStorageKeys.playbackRate("bookX")) == 1.25)
        #expect(b.defaults.string(forKey: AppStorageKeys.podcastInboxMode("feed:one")) == "latest")
    }

    @Test("Budget: a realistic full family stays far below the KVS budget")
    func budgetMeasured() {
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        defer { cleanup(a.suite) }

        // 50 favorites, 500 per-title rates (the cap), 3×50 per-show
        // settings, 8 searches, 20 hidden markers, all scalars. Seeded as
        // STOCK and pushed by ONE reconcile (a note per entry would copy the
        // growing blob 600×, which is not the production shape and starved
        // the parallel wall-clock suites).
        var favorites: [RadioStation] = []
        for i in 0..<50 {
            let s = RadioStation(id: "radio:rb:station-\(UUID().uuidString)",
                                 name: "Station Number \(i) With A Name",
                                 streamURL: "https://example.org/stream/\(i)")
            favorites.append(s)
        }
        RadioStore.replaceFavorites(favorites, defaults: a.defaults)
        for i in 0..<500 {
            a.defaults.set(1.25, forKey: AppStorageKeys.playbackRate("abs-item-\(i)-longer-id"))
        }
        for i in 0..<50 {
            let show = "feed:https-example-org-show-\(i)"
            a.defaults.set("latest", forKey: AppStorageKeys.podcastInboxMode(show))
            a.defaults.set(false, forKey: AppStorageKeys.podcastNotify(show))
        }
        a.defaults.set((0..<8).map { "suchbegriff nummer \($0)" }, forKey: RecentSearches.storageKey)
        a.defaults.set(Dictionary(uniqueKeysWithValues: (0..<20).map { ("abs-book-\($0)", 12345.0) }),
                       forKey: AppStorageKeys.continueHiddenMarkers)
        for key in UserChoiceCatalog.travelingScalars {
            a.defaults.set("some-choice-value", forKey: key)
        }
        a.sync.reconcile()

        let bytes = a.sync.blobBytes()
        // Budget line for the report; hard ceiling far under 1 MB.
        print("CHOICE budget blob bytes: \(bytes)")
        #expect(bytes > 0 && bytes < 120_000, "measured blob: \(bytes) bytes")
    }

    @Test("Rate cap: the 501st rate evicts the oldest, never the newest")
    func rateCapPrunes() {
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        defer { cleanup(a.suite) }
        // Stock + hand-written stamps (distinct event times), one reconcile.
        // Not 501 notes (each copies the growing blob; not the production
        // shape).
        var stamps: [String: Double] = [:]
        for i in 0...UserChoiceCatalog.playbackRateCap {
            a.defaults.set(1.5, forKey: AppStorageKeys.playbackRate("item-\(i)"))
            stamps[AppStorageKeys.playbackRate("item-\(i)")] = 5000 + Double(i)
        }
        a.sync._seedStampsForWitness(stamps)
        a.sync.reconcile()
        let blob = cloud.storage[UserChoiceCloudSync.blobKey] as? [String: Any] ?? [:]
        let rates = blob.keys.filter { $0.hasPrefix("playbackRate.") }
        #expect(rates.count == UserChoiceCatalog.playbackRateCap)
        #expect(!rates.contains("playbackRate.item-0"))
        #expect(rates.contains("playbackRate.item-\(UserChoiceCatalog.playbackRateCap)"))
    }

    @Test("The cap holds on the NOTE path too — no reconcile in between")
    func rateCapPrunesOnNote() {
        let cloud = UserChoiceFakeCloud()
        let a = device(cloud, now: 1000)
        defer { cleanup(a.suite) }
        var stamps: [String: Double] = [:]
        for i in 0..<UserChoiceCatalog.playbackRateCap {
            a.defaults.set(1.5, forKey: AppStorageKeys.playbackRate("item-\(i)"))
            // Below the injected clock (starts at 1000). The fresh note must
            // be the NEWEST entry, or the cap would evict it instead.
            stamps[AppStorageKeys.playbackRate("item-\(i)")] = 100 + Double(i)
        }
        a.sync._seedStampsForWitness(stamps)
        a.sync.reconcile()   // blob at the cap
        // The 501st rate arrives as a plain user NOTE (foregrounded device,
        // no reconcile). The oldest must fall, the newest must land.
        a.sync.noteScalar(key: AppStorageKeys.playbackRate("item-fresh"), value: 1.5)
        let blob = cloud.storage[UserChoiceCloudSync.blobKey] as? [String: Any] ?? [:]
        let rates = blob.keys.filter { $0.hasPrefix("playbackRate.") }
        #expect(rates.count == UserChoiceCatalog.playbackRateCap)
        #expect(rates.contains("playbackRate.item-fresh"))
        #expect(!rates.contains("playbackRate.item-0"))
    }
}

/// The birth gate: every persisted key of the key-bearing files carries a
/// declared sync class, and the travelling set matches the DECIDED member
/// list exactly. A new key without a class, or a silent class change, turns
/// the suite red.
struct UserChoiceGateTests {

    private func sourceText(_ relative: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
    }

    @Test("The travelling set matches the decided member list exactly")
    func travelSetMatchesTheOrder() {
        let decidedScalars: Set<String> = [
            "librarySortOption", "librarySortAscending", "libraryFilterOption",
            "podcastSortOption", "podcastFilterOption", "musicSortOption",
            // The sort of the podcast folders, like the books' sort.
            "podcastFoldersSort",
            // The tile count of the podcast view, like its sort and filter.
            "podcastTileCountMode",
            "radioGenreCountryCodes",
            "radioChosenCountryCode", "radioChosenCountryName",
            "radioRegionCountryCode", "radioRegionCountryName", "radioRegionState",
            "lastPlayedItemId",
            // One account is one person, so what
            // the person chose is identical on both devices. Only downloads
            // and device technique stay behind, each named where it stays.
            "skipInterval", "musicSkipInterval", "defaultPlaybackRate",
            "smartRewind", "autoPlayNextInSeries",
            "appearanceOverride", "bottomBarAccent",
            "audiobooksTabEnabled", "podcastsTabEnabled", "musicTabEnabled", "radioTabEnabled",
            "radioEnabled", "subsonicEnabled", "jellyfinEnabled", "rssEnabled",
            "pinchflatEnabled", "absPodcastsEnabled", "absAudiobooksEnabled",
            "gpodderEnabled", "gpodderSyncsPremiumFeeds",
            "homeRecommendations", "suggestionLanguages", "appleCatalogEnabled",
            "radioLogoChainEnabled", "musicArtistImagesOnline", "musicLyricsOnlineLookup",
            "musicHighResCovers", "librivoxRowsEnabled", "archivePopularEnabled",
            "jamendoRowEnabled", "freeClassicalEnabled", "netlabelsRowEnabled",
            "shellacRowsEnabled", "freeAudiobooksEnabled",
            "gutenbergSourceEnabled", "podcastIndexSourceEnabled", "feedArtworkSourceEnabled",
            "rowHomeDiscoverMusicVisible", "rowHomeRecentlyAddedVisible", "rowBooksRecentVisible",
            "jamendoRowVisible", "rowPodcastsRadioPlaysVisible", "rowPodcastsRecommendedVisible",
            // The Musopen source and its row, like every catalog's two.
            "musopenSourceEnabled", "musopenRowVisible",
            "rowRadioCatalogVisible", "rowHomeDiscoverBooksVisible", "rowHomeRediscoverVisible",
            "rowBooksChartsVisible", "podcastsPinchflatInSubscriptions", "podcastsPremiumInSubscriptions",
            "coListenedHidden", "podcastAutoSaveOnPlay", "podcastSubscribeToServer",
            // The switch is the intent and travels; the iOS permission
            // stays with the device.
            "podcastNewEpisodeNotifications",
            // The value for all shows stands behind a per-show value that
            // travels, so it travels too. The episode limit is retired. The
            // direction of the automatic download is how the person listens
            // and travels.
            "podcastInboxModeAll", "podcastAutoDownloadDirectionAll",
            // How close to the end counts as played, for all shows and books.
            "playedTailSeconds",
            // Where new episodes go in Up Next, for all shows, travels like
            // "Show in New Episodes".
            "podcastUpNextAddAll",
        ]
        let decidedElementFamilies: Set<String> = [
            "radioFavorites", "recentSearches", "continueHiddenMarkers",
            // The last-heard stations and their play moments.
            "radioRecents", "radioRecentTimes",
            // When each own list was last heard (Listen Again), one
            // statement per list like the last-heard stations.
            "playlistPlays",
            "premiumMarkedFeeds", "blockedFeedKeys",
            // Server addresses that once worked; credentials never.
            "knownServers",
            // The podcast subscriptions: one statement per feed.
            "podcastSubscriptions",
            // Stations entered by hand and the chosen stream variant of a
            // station travel element by element, like the favourites.
            "radioManualStations", "radioVariantSelection",
        ]
        let decidedPrefixes: Set<String> = [
            "playbackRate.", "podcastInboxMode.", "podcastNotify.",
            // Every per-show setting travels, the show rate too: no device
            // reason holds it back.
            "podcastShowRate.",
            // A sort is chosen, and "everything chosen travels"
            // holds for the show page as for the tab.
            "podcastSort.", "podcastFilter.",
            // The direction of the automatic download per show (27.09.2026).
            "podcastAutoDownloadDirection.",
            // "Counts as played" per show and per book.
            "playedTail.",
            // The free feed of a paid show travels like a subscription
            // attribute.
            "podcastFreeTwin.",
            // Where a show's new episodes go in Up Next.
            "podcastUpNextAdd.",
            // The three settings of a podcast folder travel with it.
            "folderStart.", "folderCount.", "folderOrder.",
        ]
        let travelingStatics = Set(UserChoiceCatalog.statics.filter { $0.value == .travels }.keys)
        #expect(travelingStatics == decidedScalars.union(decidedElementFamilies))
        #expect(Set(UserChoiceCatalog.travelingScalars) == decidedScalars)
        let travelingPrefixes = Set(UserChoiceCatalog.prefixes.filter { $0.value == .travels }.keys)
        #expect(travelingPrefixes == decidedPrefixes)
        #expect(Set(UserChoiceCatalog.travelingPrefixes) == decidedPrefixes)
    }

    @Test("What stays with the device stays with a reason; the sync switch itself never travels")
    func whatStaysWithTheDeviceIsNamed() {
        let staying = Set(UserChoiceCatalog.statics.filter { $0.value == .device }.keys)
        // Each of these has its reason written at the entry: the switch
        // that decides travelling, the connection of THIS device, the car
        // it pairs with, a permission granted per device, a window state,
        // what is missing here, and the two lists that are not scalars yet.
        #expect(staying == [
            "podcastICloudSync", "warnCellularDownload",
            "driveModeCarRouteUID", "driveModeCarRouteName", "driveModeAutoStart",
            "lastSelectedTab",
            // The public plain http addresses the person agreed to send to on
            // this device, and the marks of the steps of the update: another
            // device asks its own question.
            "cleartextConsents", "cleartextConsentsSeeded", "cleartextSignedInServerSeeded",
            "cleartextFeedConsentsSeeded", "cleartextFeedStepSince",
            // This device signed out of the sync service at an address; a
            // sign-in on another device does not sign this one in.
            "maerSyncSignedOut",
            // The Audiobookshelf servers this device transfers private feeds
            // to: it decides what leaves this device.
            "absPrivateFeedsServers",
            "podcastFeedsNeedingSignIn", "podcastFeedRefusals", "serverlessMode",
            "podcastFreeTwinSearched", "podcastFreeTwinDeclined", "podcastPaidTwin",
            "nextStepsDismissed", "foreignImportsDone",
            "sleepTimerLastMinutes",
            // The sound filter per output device: a Bluetooth id names the
            // device for the phone it is paired with.
            "soundBook",
            // Automatic downloads stay on the device that downloads
            // for all shows as for each show: whether
            // they run and how many they keep. The one value of
            // the builds before is only read.
            "podcastAutoDownloadModeAll", "podcastAutoDownloadSinceAll",
            "podcastAutoDownloadOnAll", "podcastAutoDownloadKeepAll",
            // Up Next stays on each device, so the moment its new episodes
            // count from is the device's own.
            "podcastUpNextAddAllSince",
            // Repeat in music belongs to this device, like shuffle.
            "musicRepeatMode",
            // What this device did when podcast lists became folders: its
            // own Up Next and its own notice.
            "podcastFoldersEnqueued", "podcastFoldersNoticePending",
            // The sync queue's hold and owed forgets: this device's queue.
            "syncQueueHeldServers", "syncQueueOwedForgets",
            // The hint to suggest folders, put away on this device.
            "smartFoldersHintDismissed",
            // The server stamps of this device's own rows.
            "musicServerStamps",
            // Downloading audiobooks while you listen, on the device that
            // downloads.
            "audiobookPreloadEnabled", "audiobookPreloadBudgetGB", "audiobookPreloadNextInSeries",
            // The names in the tab bar fit the screen of this device.
            "tabBarWords",
            // What this device heard to its end, named by its idle mini
            // player; the standby that travels stays empty.
            "heardLastItemId",
            // The rating prompt asks this device's person, from this
            // device's own showings: its mark and its last date stay here.
            "reviewPromptDue", "reviewPromptLastShown",
        ])
        // The switch that decides whether anything travels can never
        // travel itself: one device would silence the other.
        #expect(UserChoiceCatalog.statics["podcastICloudSync"] == .device)
        #expect(!UserChoiceCatalog.travelingScalars.contains("podcastICloudSync"))
    }
}
#endif
