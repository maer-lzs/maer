// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The two whole documents, the playlists and the choices, read with outward
/// names in them. What this device writes goes under the name where the
/// document holds it; a name whose episode is not known stays untouched.
@MainActor
@Suite(.ownStores)
struct EpisodeNameDocumentsTests {
    static let id = EpisodeNameStandsTests.id
    static let name = EpisodeNameStandsTests.name
    static let rate = AppStorageKeys.playbackRatePrefix
    static let last = AppStorageKeys.lastPlayedItemId
    static let early = EpisodeNameStandsTests.early, late = EpisodeNameStandsTests.late

    // MARK: - The playlists

    @Test("shared cases: a list from the document under this device's ids", arguments: EpisodeNamesTests.asked("listRead"))
    func listRead(_ c: SharedCase) throws {
        func entry(_ value: JSONValue) throws -> MaerPlaylistMerge.Entry {
            func moments(_ key: String) throws -> [String: Double] {
                try #require(value[key]?.object).mapValues { Double(try #require($0.int)) }
            }
            return .init(name: "Folgen", updatedAt: 1, itemIds: try #require(value["items"]?.strings),
                         removed: try moments("removed"), added: try moments("added"))
        }
        let input = try c.value("input")
        let served = try entry(input), expect = try entry(try c.value("expect"))
        let names = EpisodeNames(document: NavidromeRekey.ids(of: served), known: { input["known"]?.strings ?? [] })
        let read = NavidromeRekey.playlist(served, list: "l", names.own)
        #expect(read.itemIds == expect.itemIds, "\(c.slug)")
        #expect(read.removed == expect.removed && read.added == expect.added, "\(c.slug)")
    }

    private final class RecordingCarrier: PlaylistCarrier {
        let name = "recording"
        var snapshot = MaerPlaylistMerge.Snapshot()
        var stores = 0
        func held() -> MaerPlaylistMerge.Snapshot { snapshot }
        func store(_ snapshot: MaerPlaylistMerge.Snapshot) {
            self.snapshot = snapshot
            stores += 1
        }
        func start(onChange: @escaping @MainActor () -> Void) {}
        func stop() {}
        func refresh(by caller: String) async {}
    }

    @Test("a list with an outward name plays this device's episode, is not answered, and keeps the name when it changes")
    func aListKeepsTheName() async throws {
        let directory = try NavidromeRekeyTests.temporaryDirectory("episode-names-lists")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = MaerPlaylists(database: MaerDatabase(path: directory.appendingPathComponent("maer.sqlite").path))
        let carrier = RecordingCarrier()
        carrier.snapshot.lists["l"] = .init(name: "Folgen", updatedAt: 1_000, itemIds: [Self.name, "sub:song:7"])
        let runner = MaerPlaylistCloudSync(carrier: carrier, playlists: store, itemIdMap: { $0 }, identity: { nil },
                                           idFormSettled: { true }, syncEnabled: { true })
        var known: [String] = []
        let episodes = KnownEpisodes { known }
        runner.episodes = episodes
        runner.reconcile()
        #expect(store.playlist(id: "l")?.itemIds == [Self.name, "sub:song:7"], "an unknown episode keeps its place")
        known = [Self.id]
        // may be nil: then nothing waits, and the list below says so.
        await episodes.changed()?.value
        #expect(store.playlist(id: "l")?.itemIds == [Self.id, "sub:song:7"])
        #expect(carrier.stores == 0, "reading a name is no change of the list")
        _ = store.add(itemId: "rss:a:b", to: "l")
        runner.reconcile()
        #expect(carrier.snapshot.lists["l"]?.itemIds == [Self.name, "sub:song:7", "rss:a:b"], "the id was laid open again")
        #expect(store.playlist(id: "l")?.itemIds == [Self.id, "sub:song:7", "rss:a:b"])
        await store.awaitPendingWrites()
    }

    // MARK: - The choices

    private static func entries(_ value: JSONValue?) throws -> [String: UserChoiceEntry] {
        try #require(value?.object).mapValues { stated in
            let said: UserChoiceValue? = if let number = stated["v"]?["d"]?.int { .double(Double(number)) } else { stated["v"]?["s"]?.string.map(UserChoiceValue.string) }
            return UserChoiceEntry(value: said, t: Double(try #require(stated["t"]?.int)))
        }
    }

    @Test("shared cases: the choices of the document as this device reads them", arguments: EpisodeNamesTests.asked("choiceRead"))
    func choiceRead(_ c: SharedCase) throws {
        let input = try c.value("input")
        let served = try Self.entries(input["entries"])
        let names = EpisodeNames(document: served.flatMap { EpisodeNames.ids(in: $0.key, $0.value) }, known: { input["known"]?.strings ?? [] })
        #expect(try names.choices(served) { $0 } == Self.entries(c["expect"]), "\(c.slug)")
    }

    private static func choices(_ document: [String: UserChoiceEntry], known: [String])
        throws -> (sync: UserChoiceCloudSync, cloud: InMemoryCloudStore, defaults: UserDefaults) {
        let defaults = try #require(UserDefaults(suiteName: "episode-names-choices-\(UUID().uuidString)"))
        let cloud = InMemoryCloudStore()
        cloud.set(document.mapValues(\.plist), forKey: UserChoiceCloudSync.blobKey)
        let sync = UserChoiceCloudSync(defaults: defaults, cloud: cloud, syncEnabled: { true }, now: { late + 1_000 },
                                       itemIdMap: { $0 }, idFormSettled: { true })
        sync.episodes = KnownEpisodes { known }
        return (sync, cloud, defaults)
    }

    private static func document(_ cloud: InMemoryCloudStore) -> [String: UserChoiceEntry] {
        (cloud.dictionary(forKey: UserChoiceCloudSync.blobKey) ?? [:]).compactMapValues(UserChoiceEntry.from(plist:))
    }

    @Test("a rate and the title heard last come in under the id, and the document does not get the id beside the name")
    func choicesComeInUnderTheId() throws {
        let served: [String: UserChoiceEntry] = [Self.rate + Self.name: .init(value: .double(2), t: Self.late),
                                                 Self.last: .init(value: .string(Self.name), t: Self.late)]
        let (sync, cloud, defaults) = try Self.choices(served, known: [Self.id])
        sync.reconcile()
        #expect(defaults.double(forKey: Self.rate + Self.id) == 2)
        #expect(defaults.string(forKey: Self.last) == Self.id)
        #expect(defaults.object(forKey: Self.rate + Self.name) == nil)
        #expect(Self.document(cloud)[Self.rate + Self.id] == nil, "the id was laid open again")
        #expect(Self.document(cloud)[Self.rate + Self.name] == served[Self.rate + Self.name])
        #expect(Self.document(cloud)[Self.last] == served[Self.last])
    }

    @Test("a new choice of the person goes under the name the document holds, at once and in a round")
    func aNewChoiceKeepsTheName() throws {
        let served: [String: UserChoiceEntry] = [Self.rate + Self.name: .init(value: .double(2), t: Self.early)]
        let (sync, cloud, defaults) = try Self.choices(served, known: [Self.id])
        defaults.set(3.0, forKey: Self.rate + Self.id)
        sync.noteScalar(key: Self.rate + Self.id, value: 3.0)
        #expect(Self.document(cloud)[Self.rate + Self.name]?.value == .double(3))
        #expect(Self.document(cloud)[Self.rate + Self.id] == nil)
        // The document goes back to the older statement; the round says the
        // newer one again, under the name.
        cloud.set(served.mapValues(\.plist), forKey: UserChoiceCloudSync.blobKey)
        sync.reconcile()
        #expect(Self.document(cloud)[Self.rate + Self.name]?.value == .double(3))
        #expect(Self.document(cloud)[Self.rate + Self.id] == nil)
    }

    @Test("a choice cleared here long ago does not go over a newer one under the name, though only its stamp names the episode")
    func anOldClearDoesNotWin() throws {
        let served: [String: UserChoiceEntry] = [Self.rate + Self.name: .init(value: .double(2), t: Self.late)]
        let (sync, cloud, defaults) = try Self.choices(served, known: [])
        sync._seedStampsForWitness([Self.rate + Self.id: Self.early])
        sync.reconcile()
        #expect(Self.document(cloud)[Self.rate + Self.name] == served[Self.rate + Self.name], "the newer choice was cleared")
        #expect(defaults.double(forKey: Self.rate + Self.id) == 2, "the episode of a cleared choice counts as unknown")
    }

    @Test("the title heard last goes under the name when the document holds it at any choice")
    func thePointerAsksTheWholeDocument() throws {
        let served: [String: UserChoiceEntry] = [Self.rate + Self.name: .init(value: .double(2), t: Self.early)]
        let (sync, cloud, _) = try Self.choices(served, known: [Self.id])
        sync.noteScalar(key: Self.last, value: Self.id)
        #expect(Self.document(cloud)[Self.last]?.value == .string(Self.name), "the note laid the id open, a round would not")
    }

    @Test("a choice goes under the name at once when the document holds that name at a choice of another kind, or at the title heard last",
          arguments: [false, true])
    func aChoiceOfAnotherKindHoldsTheName(isTheLastTitle: Bool) throws {
        let served: [String: UserChoiceEntry] = isTheLastTitle
            ? [Self.last: .init(value: .string(Self.name), t: Self.early)]
            : [PlayedTail.key(Self.name): .init(value: .double(30), t: Self.early)]
        let (sync, cloud, _) = try Self.choices(served, known: [Self.id])
        sync.noteScalar(key: Self.rate + Self.id, value: 3.0)
        #expect(Self.document(cloud)[Self.rate + Self.id] == nil, "the note laid the id open, a round would not")
        #expect(Self.document(cloud)[Self.rate + Self.name]?.value == .double(3))
        for (key, entry) in served { #expect(Self.document(cloud)[key] == entry) }
    }

    @Test("a choice of an episode nobody knows here stays in the document, no value and no clear")
    func anUnknownEpisodeIsLeftAlone() throws {
        let served: [String: UserChoiceEntry] = [Self.rate + Self.name: .init(value: .double(2), t: Self.late),
                                                 Self.last: .init(value: .string(Self.name), t: Self.late)]
        let (sync, cloud, defaults) = try Self.choices(served, known: [])
        defaults.set("rss:a:b", forKey: Self.last)
        sync._seedStampsForWitness([Self.last: Self.early])
        sync.reconcile()
        #expect(defaults.string(forKey: Self.last) == "rss:a:b", "the pointer went to an episode this device cannot open")
        #expect(defaults.object(forKey: Self.rate + Self.name) == nil)
        #expect(Self.document(cloud)[Self.rate + Self.name] == served[Self.rate + Self.name])
        #expect(Self.document(cloud)[Self.last] == served[Self.last], "the older pointer went over the newer one")
    }
}
#endif
