// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The choices follow the account (a new
/// beginning): at a switch the holder's choices rest on the shelf with
/// their stamps, the new account sees none of them and gets no removal of
/// theirs, and the way back brings every value back.
@MainActor
struct UserChoiceOwnerTests {
    /// One document per account: what the runner reads and writes is the
    /// one of the account signed in at that moment.
    private final class AccountCarrier: ChoiceCarrier {
        var name: String { "accounts" }
        let scope: () -> String?
        var pots: [String: [String: Any]] = [:]
        init(scope: @escaping () -> String?) { self.scope = scope }
        func loadBlob() -> [String: Any] { pots[scope() ?? "-"] ?? [:] }
        func storeBlob(_ blob: [String: Any]) { pots[scope() ?? "-"] = blob }
        func flush() {}
        func start(onChange: @escaping @MainActor () -> Void) {}
        func stop() {}
    }

    private struct Rig {
        let suite: String
        let defaults: UserDefaults
        let directory: URL
        var shelf: RestingShelf { RestingShelf(directory: directory) }
        func cleanup() {
            UserDefaults().removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private func rig() -> Rig {
        let suite = "choice-owner-\(UUID().uuidString)"
        return Rig(suite: suite, defaults: UserDefaults(suiteName: suite)!,
                   directory: FileManager.default.temporaryDirectory
                       .appendingPathComponent("choice-owner-\(UUID().uuidString)", isDirectory: true))
    }

    /// Every key and value of a document, as one text to search for names.
    private func text(_ blob: [String: Any]?) -> String {
        (blob ?? [:]).map { "\($0.key)=\($0.value)" }.sorted().joined(separator: "\n")
    }

    @Test("A's choices rest together with stamps, B sees none of them and gets no tombstone from A, the way back brings every value back")
    func theChoicesRestUnderTheirAccount() throws {
        let rig = rig()
        defer { rig.cleanup() }
        let defaults = rig.defaults
        var scope: String? = "account-a"
        var address: String? = "https://sync-a.example"
        var clock = 1000.0
        let carrier = AccountCarrier(scope: { scope })
        let sync = UserChoiceCloudSync(defaults: defaults, carrier: carrier, syncEnabled: { true },
                                       now: { clock += 1; return clock }, identity: { scope },
                                       serviceAddress: { address }, shelf: rig.shelf, idFormSettled: { true })
        sync.sourcesAdopted = {}

        // A's choices: a scalar, a rate of one book, a search, a cleared
        // search (a stamp without a value), a server.
        defaults.set("title", forKey: "librarySortOption")
        sync.noteScalar(key: "librarySortOption", value: "title")
        defaults.set(1.5, forKey: "playbackRate.krimi-buch")
        sync.noteScalar(key: "playbackRate.krimi-buch", value: 1.5)
        defaults.set(["moorleiche"], forKey: RecentSearches.storageKey)
        sync.noteSearch("moorleiche", removed: false)
        sync.noteSearch("geheimsache", removed: true)
        KnownServers.remember("https://music-a.example", service: .subsonic, defaults: defaults)
        KnownServers.remember("https://sync-a.example", service: .maerSync, defaults: defaults)
        sync.noteKnownServers()
        sync.reconcile()
        let ofA = try sync.restingChoices()
        let stampsOfA = try #require(sync.localStamps(), "the precondition: the stamps are read")
        #expect(!stampsOfA.isEmpty, "the precondition: A's choices carry stamps")
        #expect(text(carrier.pots["account-a"]).contains("geheimsache"), "A's document lacks A's removal")

        // The switch to B; the address of the service signed in comes
        // along by itself.
        scope = "account-b"
        address = "https://sync-b.example"
        sync.reconcile()
        #expect(defaults.object(forKey: "librarySortOption") == nil, "B sees A's sort")
        #expect(defaults.object(forKey: "playbackRate.krimi-buch") == nil, "B sees A's rate")
        #expect(RecentSearches.list(defaults: defaults).isEmpty, "B sees A's searches")
        #expect(KnownServers.all(defaults: defaults).map(\.url) == ["https://sync-b.example"],
                "B's register holds more than the service signed in")
        #expect(sync.localStamps()?["librarySortOption"] == nil, "B dates its choices with A's stamps")
        let ofB = text(carrier.pots["account-b"])
        for name in ["librarySortOption", "krimi-buch", "moorleiche", "geheimsache", "music-a", "sync-a"] {
            #expect(!ofB.contains(name), "\(name) of A went to B")
        }

        // B chooses for itself.
        defaults.set("author", forKey: "librarySortOption")
        sync.noteScalar(key: "librarySortOption", value: "author")
        sync.reconcile()

        scope = "account-a"
        address = "https://sync-a.example"
        sync.reconcile()
        let back = try sync.restingChoices()
        for (key, value) in ofA.values where key != KnownServers.storeKey {
            #expect(back.values[key] == value, "\(key) did not come back as it was")
        }
        #expect(Set(back.values.keys) == Set(ofA.values.keys))
        #expect(ofA.values[UserChoiceCloudSync.stampsKey] == nil, "the stamps rest in their rows, not in the rest")
        let stampsBack = try #require(sync.localStamps(), "the stamps are read")
        // The address signed in is remembered afresh; every other stamp is
        // the one A had.
        for (key, t) in stampsOfA where !key.hasPrefix(UserChoiceCatalog.knownServerPrefix) {
            #expect(stampsBack[key] == t, "the stamp of \(key) moved")
        }
        #expect(Set(KnownServers.all(defaults: defaults).map(\.url)) == ["https://music-a.example", "https://sync-a.example"])
        #expect(!text(carrier.pots["account-a"]).contains("author"), "B's choice went to A")
        #expect(text(carrier.pots["account-b"]).contains("author"))
    }

    @Test("the moments of the playlists stay with the account: B hears nothing of A's lists, the way back brings them back")
    func theListMomentsRestUnderTheirAccount() {
        let rig = rig()
        defer { rig.cleanup() }
        let defaults = rig.defaults
        var scope: String? = "account-a"
        var clock = 1000.0
        let carrier = AccountCarrier(scope: { scope })
        let sync = UserChoiceCloudSync(defaults: defaults, carrier: carrier, syncEnabled: { true },
                                       now: { clock += 1; return clock }, identity: { scope },
                                       serviceAddress: { nil }, shelf: rig.shelf, idFormSettled: { true })
        sync.sourcesAdopted = {}
        defaults.set(["list-of-a": 500.0], forKey: AppStorageKeys.playlistPlays)
        sync.reconcile()
        #expect(text(carrier.pots["account-a"]).contains("list-of-a"), "the precondition: A's moment travels")

        scope = "account-b"
        sync.reconcile()
        #expect(PlaylistPlaysStore.moments(defaults: defaults).isEmpty, "B sees when A heard a list")
        #expect(!text(carrier.pots["account-b"]).contains("list-of-a"), "A's moment went into B's document")
        defaults.set(["list-of-b": 600.0], forKey: AppStorageKeys.playlistPlays)
        sync.reconcile()

        scope = "account-a"
        sync.reconcile()
        #expect(PlaylistPlaysStore.moments(defaults: defaults) == ["list-of-a": 500], "A's moments did not come back as they were")
        #expect(!text(carrier.pots["account-a"]).contains("list-of-b"), "B's moment went into A's document")
    }

    @Test("the title heard last rests with its person: the next one gets their own or none, it comes back, and it never travels")
    func theTitleHeardLastRestsWithItsPerson() {
        let rig = rig()
        defer { rig.cleanup() }
        let defaults = rig.defaults
        let key = AppStorageKeys.heardLastItemId
        var scope: String? = "account-a"
        var clock = 1000.0
        let carrier = AccountCarrier(scope: { scope })
        let sync = UserChoiceCloudSync(defaults: defaults, carrier: carrier, syncEnabled: { true },
                                       now: { clock += 1; return clock }, identity: { scope },
                                       serviceAddress: { nil }, shelf: rig.shelf, idFormSettled: { true })
        sync.sourcesAdopted = {}
        defaults.set("heard-by-a", forKey: key)
        sync.reconcile()

        scope = "account-b"
        sync.reconcile()
        #expect(defaults.string(forKey: key) == nil, "B is told what A heard last")
        defaults.set("heard-by-b", forKey: key)
        sync.reconcile()

        scope = "account-a"
        sync.reconcile()
        #expect(defaults.string(forKey: key) == "heard-by-a", "A's title did not come back")
        scope = "account-b"
        sync.reconcile()
        #expect(defaults.string(forKey: key) == "heard-by-b", "B's title did not come back")
        for (owner, pot) in carrier.pots {
            #expect(!text(pot).contains("heard-by"), "the title of this device went into the document of \(owner)")
        }
    }

    @Test("the stations heard most rest with their person: the next one gets their own or none, they come back, and they never travel")
    func theStationsHeardMostRestWithTheirPerson() {
        let rig = rig()
        defer { rig.cleanup() }
        let defaults = rig.defaults
        func plays(_ name: String) {
            RadioStore.recordPlay(RadioStation(id: "radio:rb:\(name)", name: name, streamURL: "https://\(name).example/live"), defaults: defaults)
        }
        func most() -> [String] { RadioStore.mostPlayed(defaults: defaults).map(\.name) }
        var scope: String? = "account-a"
        var clock = 1000.0
        let carrier = AccountCarrier(scope: { scope })
        let sync = UserChoiceCloudSync(defaults: defaults, carrier: carrier, syncEnabled: { true },
                                       now: { clock += 1; return clock }, identity: { scope },
                                       serviceAddress: { nil }, shelf: rig.shelf, idFormSettled: { true })
        sync.sourcesAdopted = {}
        plays("heard-by-a")
        sync.reconcile()

        scope = "account-b"
        sync.reconcile()
        #expect(most().isEmpty, "B sees the stations A heard most: \(most())")
        plays("heard-by-b")
        sync.reconcile()

        scope = "account-a"
        sync.reconcile()
        #expect(most() == ["heard-by-a"], "A's stations did not come back as they were: \(most())")
        for (owner, pot) in carrier.pots {
            #expect(!text(pot).contains("heard-by"), "a station of this list went into the document of \(owner)")
        }
    }

    /// The keys that travel and rest another way, each with its reason.
    private static let restElsewhere = [
        "podcastSubscriptions": "rows of their own store, which follow the account before the choices",
    ]

    @Test("Fence: every stored key that travels rests at a switch of account, or stands here with its reason")
    func everyTravellingKeyRests() {
        let rig = rig()
        defer { rig.cleanup() }
        let sync = UserChoiceCloudSync(defaults: rig.defaults, carrier: AccountCarrier(scope: { nil }), syncEnabled: { true },
                                       now: { 1 }, identity: { nil }, serviceAddress: { nil }, shelf: rig.shelf,
                                       idFormSettled: { true })
        let resting = Set(sync.restingKeys())
        let travelling = Set(UserChoiceCatalog.statics.filter { $0.value == .travels }.keys)
        #expect(travelling.count > 50, "the precondition: the catalogue was read")
        #expect(travelling.subtracting(resting).sorted() == Self.restElsewhere.keys.sorted(),
                "a key that travels would go on into the next account")
    }

    @Test("an open replacement of an earlier run and a third account: B's rest carries no choice of A, A's stay with A")
    func aThirdAccountAfterAnOpenReplacement() throws {
        let rig = rig()
        defer { rig.cleanup() }
        let defaults = rig.defaults
        let shelf = rig.shelf
        func plist(_ value: Any) throws -> Data {
            try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
        }
        let restOfA = UserChoiceCloudSync.Resting(values: ["librarySortOption": try plist("title")])
        let restOfB = UserChoiceCloudSync.Resting(values: ["librarySortOption": try plist("author")])
        try shelf.lay(restOfA, of: "choices", owner: "account-a")
        try shelf.lay(restOfB, of: "choices", owner: "account-b")
        try shelf.setHolding(.init(owner: "account-b", replacing: true, from: "account-a", replacement: "open"), of: "choices")
        // The replacement of a run before never landed: A's choice is live.
        defaults.set("title", forKey: "librarySortOption")
        let carrier = AccountCarrier(scope: { "account-c" })
        var clock = 1000.0
        let sync = UserChoiceCloudSync(defaults: defaults, carrier: carrier, syncEnabled: { true },
                                       now: { clock += 1; return clock }, identity: { "account-c" },
                                       serviceAddress: { nil }, shelf: shelf, idFormSettled: { true })
        sync.sourcesAdopted = {}
        sync.reconcile()
        #expect(try shelf.rest(UserChoiceCloudSync.Resting.self, of: "choices", owner: "account-b") == restOfB,
                "A's choices were laid as B's")
        #expect(try shelf.rest(UserChoiceCloudSync.Resting.self, of: "choices", owner: "account-a") == restOfA)
        #expect(defaults.object(forKey: "librarySortOption") == nil, "C sees a choice of another account")
    }

    @Test("the notice of the adoption also names the keys that left at the switch")
    func theAnnouncementNamesTheKeysThatLeft() throws {
        let rig = rig()
        defer { rig.cleanup() }
        let defaults = rig.defaults
        var scope: String? = "account-a"
        let carrier = AccountCarrier(scope: { scope })
        var clock = 1000.0
        let sync = UserChoiceCloudSync(defaults: defaults, carrier: carrier, syncEnabled: { true },
                                       now: { clock += 1; return clock }, identity: { scope },
                                       serviceAddress: { nil }, shelf: rig.shelf, idFormSettled: { true })
        sync.sourcesAdopted = {}
        defaults.set(1.5, forKey: "playbackRate.krimi-buch")
        sync.noteScalar(key: "playbackRate.krimi-buch", value: 1.5)
        sync.reconcile()
        @MainActor final class Heard { var keys: [String] = [] }
        let heard = Heard()
        let token = NotificationCenter.default.addObserver(forName: .userChoicesAdopted, object: nil, queue: nil) { note in
            let keys = (note.userInfo?["keys"] as? [String]) ?? []
            MainActor.assumeIsolated { heard.keys += keys }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        scope = "account-b"
        sync.reconcile()
        #expect(defaults.object(forKey: "playbackRate.krimi-buch") == nil, "the precondition: A's rate left")
        #expect(heard.keys.contains("playbackRate.krimi-buch"), "the announcement left out a key that left")
    }

    /// What a switch away from an account that chose one thing tells the
    /// sources and the lists of stations.
    @Test("a switch tells the sources and the stations only of what the account before or the next one had",
          arguments: [("librarySortOption", false, false), ("rssEnabled", true, false), (RadioStore.favoritesKey, false, true)])
    func aSwitchTellsWhatChanged(key: String, sources: Bool, stations: Bool) throws {
        let rig = rig()
        defer { rig.cleanup() }
        let defaults = rig.defaults
        var scope: String? = "account-a"
        let carrier = AccountCarrier(scope: { scope })
        var clock = 1000.0
        let sync = UserChoiceCloudSync(defaults: defaults, carrier: carrier, syncEnabled: { true },
                                       now: { clock += 1; return clock }, identity: { scope },
                                       serviceAddress: { nil }, shelf: rig.shelf, idFormSettled: { true })
        @MainActor final class Heard { var sources = 0, stations = 0 }
        let heard = Heard()
        sync.sourcesAdopted = { heard.sources += 1 }
        if key == RadioStore.favoritesKey {
            RadioStore.replaceFavorites([RadioStation(id: "station-a", name: "A", streamURL: "https://stream.example/a")], defaults: defaults)
        } else {
            let chosen: [String: Any] = ["rssEnabled": false, "librarySortOption": "title"]
            defaults.set(chosen[key], forKey: key)
        }
        sync.reconcile()
        #expect(defaults.object(forKey: key) != nil, "the precondition: A chose")
        heard.sources = 0
        // The round runs without a pause on the main thread, so whatever is
        // said there meanwhile is its own; another case speaks elsewhere.
        let token = NotificationCenter.default.addObserver(forName: .radioStationsChanged, object: nil, queue: nil) { _ in
            guard Thread.isMainThread else { return }
            MainActor.assumeIsolated { heard.stations += 1 }
        }
        scope = "account-b"
        sync.reconcile()
        NotificationCenter.default.removeObserver(token)
        #expect(defaults.object(forKey: key) == nil, "the precondition: A's choice left")
        #expect((heard.sources > 0) == sources, "the sources heard \(heard.sources) times")
        #expect((heard.stations > 0) == stations, "the stations heard \(heard.stations) times")
    }

    @Test("if the rest cannot be laid, the choices stay and nothing goes to B")
    func anUnlaidRestHoldsTheChoices() throws {
        let rig = rig()
        defer { rig.cleanup() }
        let defaults = rig.defaults
        var scope: String? = "account-a"
        var clock = 1000.0
        let carrier = AccountCarrier(scope: { scope })
        let sync = UserChoiceCloudSync(defaults: defaults, carrier: carrier, syncEnabled: { true },
                                       now: { clock += 1; return clock }, identity: { scope }, shelf: rig.shelf, idFormSettled: { true })
        sync.sourcesAdopted = {}
        defaults.set("title", forKey: "librarySortOption")
        sync.noteScalar(key: "librarySortOption", value: "title")
        sync.reconcile()

        // The shelf's place of the account is a folder: nothing can be laid.
        try FileManager.default.createDirectory(
            at: rig.directory.appendingPathComponent("choices").appendingPathComponent("account-a.json"),
            withIntermediateDirectories: true)
        scope = "account-b"
        sync.reconcile()
        sync.noteScalar(key: "librarySortOption", value: "title")
        #expect(defaults.string(forKey: "librarySortOption") == "title", "the choices left without a rest")
        #expect(carrier.pots["account-b"] == nil, "a held round or note carried A's choices to B")
    }

    private func signedIn(_ rig: Rig, scope: @escaping () -> String?, _ carrier: AccountCarrier) -> UserChoiceCloudSync {
        var clock = 1000.0
        let sync = UserChoiceCloudSync(defaults: rig.defaults, carrier: carrier, syncEnabled: { true },
                                       now: { clock += 1; return clock }, identity: scope, shelf: rig.shelf, idFormSettled: { true })
        sync.sourcesAdopted = {}
        return sync
    }

    /// The hand-over could not happen at the switch and is still owed when
    /// the next word is said: the lists of A stand here until then.
    @Test("a list of A read before a hand-over still owed is not said for B: the known servers, a forgotten one and the cleared searches",
          arguments: ["servers", "forgotten", "searches"])
    func aListOfTheHolderIsNotSaidForTheNext(_ list: String) throws {
        let rig = rig()
        defer { rig.cleanup() }
        var scope: String? = "account-a"
        let carrier = AccountCarrier(scope: { scope })
        let sync = signedIn(rig, scope: { scope }, carrier)
        KnownServers.remember("https://music-a.example", service: .subsonic, defaults: rig.defaults)
        KnownServers.remember("https://books-a.example", service: .audiobookshelf, defaults: rig.defaults)
        rig.defaults.set(["moorleiche", "geheimsache"], forKey: RecentSearches.storageKey)
        sync.reconcile()
        let terms = RecentSearches.list(defaults: rig.defaults)
        scope = "account-b"
        switch list {
        case "servers": sync.noteKnownServers()
        case "forgotten": sync.noteKnownServers(removed: "subsonic|https://music-a.example")
        default: sync.noteSearchesCleared(terms)
        }
        let ofB = text(carrier.pots["account-b"])
        for name in ["music-a", "books-a", "moorleiche", "geheimsache"] {
            #expect(!ofB.contains(name), "\(name) of A was said for B")
        }
    }

    @Test("a search made while the hand-over is still owed stands with the account signed in, in its list and in its document, and A's list rests without it")
    func aSearchGoesToOneAccount() throws {
        let rig = rig()
        defer { rig.cleanup() }
        let defaults = rig.defaults
        var scope: String? = "account-a"
        let carrier = AccountCarrier(scope: { scope })
        let sync = signedIn(rig, scope: { scope }, carrier)
        RecentSearches.record("moorleiche", defaults: defaults, sync: sync)
        scope = "account-b"
        RecentSearches.record("leuchtturm", defaults: defaults, sync: sync)
        #expect(RecentSearches.list(defaults: defaults) == ["leuchtturm"], "B's word is not in B's list")
        #expect(text(carrier.pots["account-b"]).contains("leuchtturm"))
        #expect(!text(carrier.pots["account-b"]).contains("moorleiche"))
        scope = "account-a"
        sync.reconcile()
        #expect(RecentSearches.list(defaults: defaults) == ["moorleiche"], "B's word came to A")
        #expect(!text(carrier.pots["account-a"]).contains("leuchtturm"), "B's word is in A's document")
    }

    @Test("a search made while the hand-over cannot happen is kept nowhere: neither in A's list nor in a document")
    func aSearchDuringAHeldHandOver() throws {
        let rig = rig()
        defer { rig.cleanup() }
        var scope: String? = "account-a"
        let carrier = AccountCarrier(scope: { scope })
        let sync = signedIn(rig, scope: { scope }, carrier)
        RecentSearches.record("moorleiche", defaults: rig.defaults, sync: sync)
        sync.subscriptionsFollow = { _, _ in false }
        scope = "account-b"
        RecentSearches.record("leuchtturm", defaults: rig.defaults, sync: sync)
        #expect(RecentSearches.list(defaults: rig.defaults) == ["moorleiche"], "B's word lies in A's list")
        #expect(carrier.pots["account-b"] == nil)
    }

    @Test("clearing or removing while the hand-over is still owed touches no list of B; without a switch both do what they say", arguments: [true, false])
    func aClearLeavesTheNextList(all: Bool) throws {
        let rig = rig()
        defer { rig.cleanup() }
        let defaults = rig.defaults
        var scope: String? = "account-b"
        let carrier = AccountCarrier(scope: { scope })
        let sync = signedIn(rig, scope: { scope }, carrier)
        func clear() {
            if all { RecentSearches.clear(defaults: defaults, sync: sync) } else { RecentSearches.remove("leuchtturm", defaults: defaults, sync: sync) }
        }
        RecentSearches.record("leuchtturm", defaults: defaults, sync: sync)
        scope = "account-a"
        sync.reconcile()
        RecentSearches.record("leuchtturm", defaults: defaults, sync: sync)
        scope = "account-b"
        clear()
        sync.reconcile()
        #expect(RecentSearches.list(defaults: defaults) == ["leuchtturm"], "B lost its own word")
        clear()
        #expect(RecentSearches.list(defaults: defaults).isEmpty)
    }

    @Test("a search made at a cold start, before the subscriptions are read, stays with its account and reaches its document")
    func aSearchAtAColdStartStays() throws {
        let rig = rig()
        defer { rig.cleanup() }
        let carrier = AccountCarrier(scope: { "account-a" })
        RecentSearches.record("moorleiche", defaults: rig.defaults, sync: signedIn(rig, scope: { "account-a" }, carrier))
        let next = signedIn(rig, scope: { "account-a" }, carrier)
        next.subscriptionsFollow = { _, _ in false }
        RecentSearches.record("leuchtturm", defaults: rig.defaults, sync: next)
        #expect(RecentSearches.list(defaults: rig.defaults) == ["leuchtturm", "moorleiche"], "the word is lost")
        next.subscriptionsFollow = { _, _ in true }
        next.reconcile()
        #expect(RecentSearches.list(defaults: rig.defaults).contains("leuchtturm"))
        #expect(text(carrier.pots["account-a"]).contains("leuchtturm"), "the word did not go up")
    }

    @Test("while the hand-over cannot happen, clearing or removing deletes nothing from the list of the account before", arguments: [true, false])
    func aHeldClearLeavesTheHolderList(all: Bool) throws {
        let rig = rig()
        defer { rig.cleanup() }
        var scope: String? = "account-a"
        let sync = signedIn(rig, scope: { scope }, AccountCarrier(scope: { scope }))
        RecentSearches.record("moorleiche", defaults: rig.defaults, sync: sync)
        sync.subscriptionsFollow = { _, _ in false }
        scope = "account-b"
        if all { RecentSearches.clear(defaults: rig.defaults, sync: sync) } else { RecentSearches.remove("moorleiche", defaults: rig.defaults, sync: sync) }
        #expect(RecentSearches.list(defaults: rig.defaults) == ["moorleiche"], "B deleted A's search")
    }

    @Test("a show hidden while the hand-over is still owed stands with the account signed in, in its list and in its document")
    func aHiddenShowGoesToOneAccount() throws {
        let rig = rig()
        defer { rig.cleanup() }
        var scope: String? = "account-a"
        let carrier = AccountCarrier(scope: { scope })
        let sync = signedIn(rig, scope: { scope }, carrier)
        CoListenedShows.hide(feedKey: "moor", defaults: rig.defaults, sync: sync)
        scope = "account-b"
        CoListenedShows.hide(feedKey: "hafen", defaults: rig.defaults, sync: sync)
        #expect(CoListenedHiddenStore.feedKeys(defaults: rig.defaults) == ["hafen"], "B sees what A hid")
        #expect(text(carrier.pots["account-b"]).contains("hafen"))
        #expect(!text(carrier.pots["account-b"]).contains("moor"), "A's show was said for B")
        #expect(!text(carrier.pots["account-a"]).contains("hafen"), "B's show was said for A")
    }
}
#endif
