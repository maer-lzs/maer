// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Two people of one Audiobookshelf server share one Mär Sync account: the
/// stand of an episode names who heard it, and nobody takes the other's.
@MainActor
@Suite(.serialized, .ownStores, .ownWidgetFiles)
struct StandPersonTests {
    private final class Pot: StandCarrier {
        let name = "stand-person"
        let historyService: SyncHistoryEntry.Service
        let hasRoomLimit = false
        var held: [String: [Double]] = [:]
        var writes = 0
        init(_ service: SyncHistoryEntry.Service = .maerSync) { historyService = service }
        func stands() -> [String: [Double]] { held }
        func write(upserts: [String: [Double]], removing: Set<String>, by caller: String) {
            writes += 1
            for id in removing { held[id] = nil }
            for (id, entry) in upserts { held[id] = entry }
        }
        func start(onChange: @escaping @MainActor () -> Void) {}
        func stop() {}
        func refresh(by caller: String) async {}
    }

    private nonisolated static let anna = "8a1f4a0e-6f0c-4b7e-9a55-0c2d3e4f5a6b"
    private nonisolated static let annasNumber: Double = 3_450_974_208_381_798
    private nonisolated static let ben = "usr_abcdefgh1234567890"
    private nonisolated static let bensNumber: Double = 7_943_692_880_378_838

    private let id = "abspod:show:\(UUID().uuidString)"

    private func signIn(_ user: String?, at server: String = "https://abs.example.test") {
        AppStorageKeys.set(true, for: AppStorageKeys.podcastICloudSync)
        AppStorageKeys.set(server, for: AppStorageKeys.absSignedInServer)
        AppStorageKeys.set(user, for: AppStorageKeys.absSignedInUser)
    }

    private func sync(_ pot: Pot, _ word: @escaping (String) -> StandPerson.ServerWord = { _ in .unanswered }) -> PodcastCloudSync {
        PodcastCloudSync(carrier: pot, defaults: AppStorageKeys.store, serverWord: word)
    }

    private var kept: [Double]? { ListeningStore.backup(id) }
    private func keeps(_ place: Double, at ms: Double) { ListeningStore.store(id, entry: [place, ms, 3_600], epoch: nil) }

    // MARK: The number

    @Test("The number of a user: the fixed values, capitals and spaces around it do not count, no id has none",
          arguments: [(anna, annasNumber), ("  \(anna.uppercased())\n", annasNumber), (ben, bensNumber), ("root", 2_535_925_483_728_834)])
    func theNumber(user: String, number: Double) {
        #expect(StandPerson.number(ofUser: user) == number)
        #expect(StandPerson.number(ofUser: "") == nil && StandPerson.number(ofUser: "  ") == nil && StandPerson.number(ofUser: nil) == nil)
    }

    // MARK: What the pot holds

    @Test("The own stand is taken with its number, at home and on the way under another address", arguments: [true, false])
    func theOwnIsTaken(whole: Bool) {
        for (step, server) in ["https://abs.example.test", "http://home.example.test:13378"].enumerated() {
            signIn(Self.anna, at: server)
            keeps(100, at: 1_000)
            let pot = Pot()
            let entry = [900 + Double(step), 5_000, 3_600, 0, Self.annasNumber]
            pot.held[id] = entry
            if whole { sync(pot).reconcile() } else { sync(pot).reconcile(changedId: id) }
            #expect(kept == entry)
            #expect(pot.writes == 0)
        }
    }

    @Test("The stand of another person is left, here and in the pot, also where this device has none", arguments: [true, false])
    func theOthersIsLeft(whole: Bool) {
        signIn(Self.anna)
        for has in [true, false] {
            if has { keeps(100, at: 1_000) } else { ListeningStore.clearBackup(id) }
            let pot = Pot()
            pot.held[id] = [900, 5_000, 3_600, 0, Self.bensNumber]
            let runner = sync(pot) { _ in .holds(nil) }
            if whole { runner.reconcile() } else { runner.reconcile(changedId: id) }
            #expect(kept?.first == (has ? 100 : nil), "the place of the other one was taken")
            #expect(pot.writes == 0 && pot.held[id]?.first == 900)
        }
    }

    @Test("Heard on here, the own stand goes over the other person's, with the own number, in the pot and in the stock")
    func heardOnHere() {
        signIn(Self.anna)
        let pot = Pot()
        pot.held[id] = [900, 5_000, 3_600, 0, Self.bensNumber]
        ListeningStore.record(id, position: 130, duration: 3_600, atMs: 6_000, person: Self.annasNumber)
        sync(pot).reconcile(changedId: id)
        #expect(kept == [130, 6_000, 3_600, 0, Self.annasNumber])
        #expect(pot.held[id] == [130, 6_000, 3_600, 0, Self.annasNumber])
    }

    @Test("While nobody can say who is signed in, a stand with a number waits, and is taken once it is known")
    func nobodyIsKnown() {
        signIn(nil)
        keeps(100, at: 1_000)
        let pot = Pot()
        pot.held[id] = [900, 5_000, 3_600, 0, Self.annasNumber]
        sync(pot) { _ in .holds(nil) }.reconcile()
        #expect(kept?.first == 100)
        signIn(Self.anna)
        sync(pot).reconcile()
        #expect(kept?.first == 900)
    }

    // MARK: A stand of the version before, without a number

    @Test("A stand without a number is taken once Audiobookshelf answered, unless its place is the later one")
    func withoutANumber() {
        signIn(Self.anna)
        let words: [(StandPerson.ServerWord, Double)] = [(.unanswered, 100), (.holds(6_000), 100), (.holds(5_000), 900), (.holds(4_000), 900), (.holds(nil), 900)]
        for (word, place) in words {
            for whole in [true, false] {
                keeps(100, at: 1_000)
                let pot = Pot()
                pot.held[id] = [900, 5_000, 3_600]
                let runner = sync(pot) { _ in word }
                if whole { runner.reconcile() } else { runner.reconcile(changedId: id) }
                #expect(kept?.first == place, "\(word)")
                #expect(kept.map(\.count) == 3 && pot.writes == 0, "\(word): a person is guessed")
            }
        }
    }

    @Test("The answer that comes later brings the stand that waited; without a waiting one it asks nothing")
    func theAnswerComesLater() {
        signIn(Self.anna)
        keeps(100, at: 1_000)
        let pot = Pot()
        pot.held[id] = [900, 5_000, 3_600]
        var word = StandPerson.ServerWord.unanswered
        let runner = sync(pot) { _ in word }
        runner.reconcile()
        #expect(kept?.first == 100)
        word = .holds(4_000)
        runner.serverAnswered()
        #expect(kept?.first == 900)
        #expect(pot.writes == 0)
    }

    @Test("A feed's episode names nobody and asks nobody")
    func aFeedsEpisode() {
        signIn(Self.anna)
        let feed = "rss:stand-person:\(UUID().uuidString)"
        ListeningStore.store(feed, entry: [100, 1_000, 3_600], epoch: nil)
        let pot = Pot()
        pot.held[feed] = [900, 5_000, 3_600]
        sync(pot).reconcile()
        #expect(ListeningStore.backup(feed) == [900, 5_000, 3_600])
        #expect(StandPerson.now(for: feed, in: AppStorageKeys.store) == nil)
    }

    // MARK: iCloud, which carries four numbers

    @Test("Over iCloud a stand without a number is taken as before and goes on to Mär Sync without one")
    func overICloud() {
        signIn(Self.anna)
        keeps(100, at: 1_000)
        let cloud = Pot(.iCloud)
        cloud.held[id] = [900, 5_000, 3_600]
        sync(cloud).reconcile()
        #expect(kept == [900, 5_000, 3_600])
        let service = Pot()
        sync(service).reconcile()
        #expect(service.held[id] == [900, 5_000, 3_600])
    }

    @Test("iCloud brings the own stand back without its number: the number stays here")
    func theOwnEcho() {
        signIn(Self.anna)
        let own = [900, 5_000, 3_600, 0, Self.annasNumber]
        ListeningStore.store(id, entry: own, epoch: nil)
        let cloud = Pot(.iCloud)
        cloud.held[id] = Array(own.prefix(4))
        sync(cloud).reconcile()
        #expect(kept == own && cloud.writes == 0)
    }

    // MARK: Who heard it

    @Test("A stand names who heard it, never who heard it before; a repaired length and a form leave the name")
    func whoHeardIt() {
        ListeningStore.record(id, position: 100, duration: 3_600, atMs: 1_000, person: Self.annasNumber)
        #expect(kept.flatMap(StandPerson.number(in:)) == Self.annasNumber)
        ListeningStore.record(id, position: 110, duration: 3_600, atMs: 2_000, person: Self.bensNumber)
        #expect(kept.flatMap(StandPerson.number(in:)) == Self.bensNumber)
        ListeningStore.noteStartedForm(id, form: .work, atMs: 3_000)
        #expect(kept == [110, 2_000, 3_600, 2, Self.bensNumber])
        ListeningStore.record(id, position: 120, duration: 3_600, atMs: 4_000)
        #expect(kept == [120, 4_000, 3_600, 2], "the number of the one before was carried on")
        #expect(ProgressMark.supplementing([110, 2_000, 0, 0, Self.bensNumber], duration: 3_600) == [110, 2_000, 3_600, 0, Self.bensNumber])
    }

    @Test("The player names the person it plays for, also after another one signed in", .heldTrack)
    func thePlayer() async throws {
        signIn(Self.anna)
        let server = RestoreAsksFirstTests.Server(file: try HeldTrack.address(), id: id, position: 20, minutesAgo: 60)
        let model = PlayerViewModel(provider: server, localTracks: { _ in [:] }, isOnline: { true }, stats: OwnStats.make())
        defer { model.stop() }
        await model.load(item: try await server.fetchItemDetail(itemId: id))
        model.play(caller: "stand person")
        model.saveLocalStand(id)
        #expect(kept.flatMap(StandPerson.number(in:)) == Self.annasNumber, "\(String(describing: kept))")
        signIn(Self.ben)
        model.saveLocalStand(id)
        #expect(kept.flatMap(StandPerson.number(in:)) == Self.annasNumber, "what the one before hears names the next one")
    }

    @Test("Marked as heard and as not heard, the stand names who marked it")
    func marked() {
        signIn(Self.anna)
        let item = LibraryItem(id: id, media: LibraryItemMedia(metadata: nil, duration: 3_600, chapters: nil, tracks: nil), addedAt: nil)
        for played in [true, false] {
            PodcastProgressStore.shared.setPlayed(item, played)
            #expect(kept.flatMap(StandPerson.number(in:)) == Self.annasNumber, "\(played)")
        }
    }
}

/// The number in the table of the stands, and its way from version 1.
struct StandPersonTableTests {
    private static let number: Double = 7_943_692_880_378_838
    private static let five: [Double] = [600, 1_700_000_000_000, 3_600, 0, number]

    /// The table as version 1 lays it.
    private static let versionOne = """
        CREATE TABLE stand (item_id TEXT PRIMARY KEY, position REAL NOT NULL, updated_at_ms REAL NOT NULL, duration REAL, started_form REAL)
        """
    /// How version 1 writes a stand.
    private static let writeOfVersionOne = """
        INSERT INTO stand (item_id, position, updated_at_ms, duration, started_form) VALUES (?, ?, ?, ?, ?)
        ON CONFLICT(item_id) DO UPDATE SET position = excluded.position, updated_at_ms = excluded.updated_at_ms,
            duration = excluded.duration, started_form = excluded.started_form
        """

    private func withFile(_ body: (String) async throws -> Void) async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("stand-person-\(UUID().uuidString).sqlite").path
        defer { for end in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + end) } }
        try await body(path)
    }

    private func old(_ connection: SQLiteConnection, _ id: String, _ place: Double, _ ms: Double) async throws {
        try await connection.run(Self.writeOfVersionOne, [.text(id), .real(place), .real(ms), .real(3_600), .null])
    }

    @Test("The number stands in the table after a restart, for the start and for a later read")
    func afterARestart() async throws {
        try await withFile { path in
            let store = try await StandStore(connection: try SQLiteConnection(path: path))
            try await store.upsert(try #require(Stand(itemId: "abspod:a", entry: Self.five)))
            try await store.upsert(try #require(Stand(itemId: "rss:b", entry: [5, 6])))
            let again = try await StandStore(connection: try SQLiteConnection(path: path))
            #expect(try await again.stand(for: "abspod:a")?.entry == Self.five)
            #expect(try await again.all()["rss:b"]?.entry == [5, 6])
            #expect(try StandStore.loadNow(reader: try SQLiteReader(path: path)).backups["abspod:a"] == Self.five)
        }
    }

    @Test("The rows of version 1 stay and name nobody, before the change of the table, after it and after one that broke off",
          arguments: [false, true])
    func fromVersionOne(brokeOff: Bool) async throws {
        try await withFile { path in
            let connection = try SQLiteConnection(path: path)
            try await connection.execute(Self.versionOne)
            try await connection.setSchemaVersion(1, of: StandStore.family)
            try await old(connection, "abspod:a", 600, 1_000)
            if brokeOff { try await connection.execute("ALTER TABLE stand ADD COLUMN person REAL") }
            #expect(try StandStore.loadNow(reader: try SQLiteReader(path: path)).backups["abspod:a"] == [600, 1_000, 3_600])
            let store = try await StandStore(connection: connection)
            #expect(try await store.stand(for: "abspod:a")?.entry == [600, 1_000, 3_600])
            try await store.upsert(try #require(Stand(itemId: "abspod:c", entry: Self.five)))
            #expect(try await store.stand(for: "abspod:c")?.entry == Self.five)
            #expect(try await connection.schemaVersion(of: StandStore.family) == 2)
        }
    }

    @Test("The version before opens the table of this one, keeps every row, and what it writes names nobody afterwards")
    func theVersionBefore() async throws {
        try await withFile { path in
            let connection = try SQLiteConnection(path: path)
            let store = try await StandStore(connection: connection)
            try await store.upsert(try #require(Stand(itemId: "abspod:a", entry: Self.five)))
            try await store.upsert(try #require(Stand(itemId: "abspod:b", entry: Self.five)))
            try await old(connection, "abspod:a", 700, 1_700_000_009_000)
            let again = try await StandStore(connection: connection)
            #expect(try await again.stand(for: "abspod:a")?.entry == [700, 1_700_000_009_000, 3_600], "the place of now names who heard before")
            #expect(try await again.stand(for: "abspod:b")?.entry == Self.five)
        }
    }
}
#endif
