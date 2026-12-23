// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The stands of the carriers live in rows: the blobs move once, with the
/// token and the versions an older build would read beside them; the
/// migration mark stays. One owner's write leaves the other owners' rows.
@MainActor
struct CarrierStandRowsTests {
    private func place() throws -> (UserDefaults, String, String) {
        let suite = "carrier-stand-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("carrier-stand-\(UUID().uuidString).sqlite").path
        return (defaults, suite, path)
    }

    private func blob(_ stands: [String: [Double]]) throws -> Data {
        try JSONEncoder().encode(stands)
    }

    private func storedRows(_ path: String) throws -> [String: [Double]] {
        let reader = try #require(try MaerDatabase(path: path).readerNow())
        return try KeyedRowStore<[Double]>.loadNow(table: .carrierStand, reader: reader).rows
    }

    @Test("the first access moves the blocks of both carriers and all identities into rows; blob, token and version go, the mark of the folding stays")
    func theFirstAccessMovesTheBlobs() async throws {
        let (defaults, suite, path) = try place()
        defer { defaults.removePersistentDomain(forName: suite) }
        let scope = "sync.example/acc"
        defaults.set(try blob(["rss:a": [10, 1_000]]), forKey: "cloudStandMirror")
        defaults.set(try blob(["rss:q": [20, 2_000]]), forKey: "cloudStandQueue")
        defaults.set(try blob(["rss:s": [30, 3_000]]), forKey: "maerSyncStands.\(scope)")
        defaults.set(try blob(["rss:p": [40, 4_000]]), forKey: "maerSyncStandsQueue")
        defaults.set(["rss:gone"], forKey: "maerSyncStandsQueueRemovals")
        defaults.set(Data([1, 2]), forKey: CarrierStandRows.legacyToken)
        defaults.set("v7", forKey: "maerSyncStandsVersion.\(scope)")
        defaults.set("v1", forKey: "maerSyncStandsVersion")
        defaults.set(true, forKey: CloudKitStandCarrier.migratedKey)

        let rows = CarrierStandRows(database: MaerDatabase(path: path), defaults: defaults)
        #expect(rows.rows("cloudStandMirror") == ["rss:a": [10, 1_000]], "the mirror is in memory at once")
        #expect(rows.rows("maerSyncStands.\(scope)") == ["rss:s": [30, 3_000]])
        #expect(rows.rows("maerSyncStandsQueue") == ["rss:p": [40, 4_000]])
        await rows.awaitPendingWrites()

        #expect(try storedRows(path).count == 4, "the rows did not land")
        for key in ["cloudStandMirror", "cloudStandQueue", "maerSyncStands.\(scope)", "maerSyncStandsQueue",
                    CarrierStandRows.legacyToken, "maerSyncStandsVersion.\(scope)", "maerSyncStandsVersion"] {
            #expect(defaults.object(forKey: key) == nil, "an older build still finds \(key)")
        }
        #expect(defaults.bool(forKey: CloudKitStandCarrier.migratedKey), "the migration mark went; an older build would send the blob over the cloud")
        #expect(defaults.stringArray(forKey: "maerSyncStandsQueueRemovals") == ["rss:gone"], "a key that is no blob went")
        #expect(defaults.bool(forKey: CarrierStandRows.movedKey))

        let later = CarrierStandRows(database: MaerDatabase(path: path), defaults: defaults)
        #expect(later.rows("cloudStandQueue") == ["rss:q": [20, 2_000]], "the next start reads the rows")
    }

    @Test("an aborted move merges blob and rows, the rows win")
    func aBrokenMoveMerges() async throws {
        let (defaults, suite, path) = try place()
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = CarrierStandRows(database: MaerDatabase(path: path), defaults: defaults)
        first.set("cloudStandMirror", ["rss:a": [99, 9_000]])
        await first.awaitPendingWrites()
        // The rows stand, the mark of the move does not: the blob is found again.
        defaults.removeObject(forKey: CarrierStandRows.movedKey)
        defaults.set(try blob(["rss:a": [1, 100], "rss:b": [2, 200]]), forKey: "cloudStandMirror")

        let again = CarrierStandRows(database: MaerDatabase(path: path), defaults: defaults)
        #expect(again.rows("cloudStandMirror") == ["rss:a": [99, 9_000], "rss:b": [2, 200]])
        await again.awaitPendingWrites()
        #expect(defaults.object(forKey: "cloudStandMirror") == nil)
    }

    /// The move asked only whether the start failed as
    /// a whole; a row that did not decode was missing from what the rows
    /// held, and the blob's value for the same entry was written over it.
    @Test("a move over a row that does not decode does not write the blob's value over it")
    func aMoveLeavesAnUndecodedRow() async throws {
        let (defaults, suite, path) = try place()
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = CarrierStandRows(database: MaerDatabase(path: path), defaults: defaults)
        first.set("cloudStandMirror", ["rss:b": [5, 500]])
        await first.awaitPendingWrites()
        let key = "cloudStandMirror\u{1F}rss:a"
        try await MaerDatabase(path: path).connection().run(
            "INSERT OR REPLACE INTO \(KeyedRowStore<[Double]>.Table.carrierStand.rawValue) (key, payload) VALUES (?, ?)",
            [.text(key), .blob(Data("a newer form".utf8))])
        // A move broken off before: the blob is found again.
        defaults.removeObject(forKey: CarrierStandRows.movedKey)
        defaults.set(try blob(["rss:a": [1, 100]]), forKey: "cloudStandMirror")

        let again = CarrierStandRows(database: MaerDatabase(path: path), defaults: defaults)
        await again.awaitPendingWrites()
        let reader = try #require(try MaerDatabase(path: path).readerNow())
        let raw = try KeyedRowStore<[Double]>.undecodedNow(table: .carrierStand, reader: reader)
        #expect(raw[key] == Data("a newer form".utf8), "the blob's value was written over the row that did not decode")
    }

    @Test("an owner writes only its rows; renaming carries them to the new name")
    func oneOwnerLeavesTheOthers() async throws {
        let (defaults, suite, path) = try place()
        defer { defaults.removePersistentDomain(forName: suite) }
        let rows = CarrierStandRows(database: MaerDatabase(path: path), defaults: defaults)
        rows.set("maerSyncStands.a", ["rss:1": [1, 1]])
        rows.set("maerSyncStands.b", ["rss:2": [2, 2]])
        rows.set("maerSyncStands.a", [:])
        rows.rename(owner: "maerSyncStands.b", to: "maerSyncStands.c")
        await rows.awaitPendingWrites()
        let stored = try storedRows(path)
        #expect(stored == ["maerSyncStands.c\u{1F}rss:2": [2, 2]], "\(stored)")
    }

    /// A table whose columns are not `key` and `payload`: the start read
    /// fails as a whole, and the file is no fresh install.
    private func unreadable(_ path: String) async throws -> MaerDatabase {
        let database = MaerDatabase(path: path)
        let connection = try database.connection()
        try await connection.execute("CREATE TABLE carrier_stand (other TEXT)")
        try await connection.execute("INSERT INTO carrier_stand (other) VALUES ('x')")
        _ = try await connection.checkpoint()
        return database
    }

    /// The table readable again, with the given rows.
    private func healed(_ database: MaerDatabase, rows: [String: [Double]]) async throws {
        let connection = try database.connection()
        try await connection.execute("DROP TABLE carrier_stand")
        let store = try await KeyedRowStore<[Double]>(connection: connection, table: .carrierStand)
        _ = try await store.apply(previous: [:], current: rows)
    }

    /// The invariant of the move: rows the start could not read are an
    /// unknown mirror, not an empty one. The token goes, so the next round
    /// fetches from the start, and once the rows are read they join the
    /// mirror instead of leaving with the next write.
    @Test("if the start cannot read the rows, the token of the CloudKit carrier drops, and once read no row is lost")
    func anUnreadStartDropsTheTokenAndLosesNoRow() async throws {
        let (defaults, suite, path) = try place()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: CarrierStandRows.movedKey)
        defaults.set(Data("7".utf8), forKey: CloudKitStandCarrier.tokenKey)
        let database = try await unreadable(path)
        let rows = CarrierStandRows(database: database, defaults: defaults)
        let carrier = CloudKitStandCarrier(database: CloudKitStandCarrierTests.FakeDatabase(),
                                           fallback: KeyValueStandCarrier(cloud: InMemoryCloudStore(), spacingSeconds: 0),
                                           defaults: defaults, rows: rows)
        #expect(rows.unread, "the precondition: the start read failed")
        #expect(defaults.data(forKey: CloudKitStandCarrier.tokenKey) == nil, "the token stayed over an unknown mirror")

        try await healed(database, rows: [CarrierStandRows.key(CloudKitStandCarrier.mirrorKey, "rss:old"): [1, 100]])
        carrier.write(upserts: ["rss:new": [2, 200]], removing: [], by: "play")
        await rows.awaitPendingWrites()
        #expect(!rows.unread)
        #expect(carrier.stands()["rss:old"] == [1, 100], "the read row did not join the mirror")
        let stored = try storedRows(path)
        #expect(stored[CarrierStandRows.key(CloudKitStandCarrier.mirrorKey, "rss:old")] == [1, 100], "a read row left with the write")
        #expect(stored[CarrierStandRows.key(CloudKitStandCarrier.mirrorKey, "rss:new")] == [2, 200])
        carrier.stop()
    }

    @Test("rows read late under another account than theirs are not taken: what waited for the one before goes nowhere")
    func rowsOfTheAccountBeforeAreNotTaken() async throws {
        let (defaults, suite, path) = try place()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: CarrierStandRows.movedKey)
        defaults.set("the account before", forKey: CloudKitStandCarrier.tokenKey + "Owner")
        let database = try await unreadable(path)
        let rows = CarrierStandRows(database: database, defaults: defaults)
        let zone = CloudKitStandCarrierTests.FakeDatabase()
        let carrier = CloudKitStandCarrier(database: zone,
                                           fallback: KeyValueStandCarrier(cloud: InMemoryCloudStore(), spacingSeconds: 0),
                                           defaults: defaults, rows: rows)
        #expect(rows.unread, "the precondition: the start read failed")
        await carrier.refresh(by: "other account")
        #expect(rows.unread, "the precondition: the rows are still unread at the change")

        let before = [CarrierStandRows.key(CloudKitStandCarrier.mirrorKey, "rss:old"): [1.0, 100],
                      CarrierStandRows.key(CloudKitStandCarrier.queueKey, "rss:old"): [1.0, 100]]
        try await healed(database, rows: before)
        carrier.write(upserts: ["rss:new": [2, 200]], removing: [], by: "play")
        await rows.awaitPendingWrites()
        #expect(!rows.unread)
        await carrier.refresh(by: "tick")
        await rows.awaitPendingWrites()
        #expect(zone.records["rss:new"] != nil, "the precondition: a stand of this account goes out")
        #expect(zone.records["rss:old"] == nil, "what waited for the account before went to this one")
        #expect(carrier.stands()["rss:old"] == nil)
        #expect(try storedRows(path).keys.allSatisfy { !$0.contains("rss:old") }, "the rows still hold the account before")
        carrier.stop()
    }

    @Test("if the start cannot read the rows, the version of Mär Sync drops, and once read no row is lost")
    func anUnreadStartDropsTheVersionAndLosesNoRow() async throws {
        let (defaults, suite, path) = try place()
        defer { defaults.removePersistentDomain(forName: suite) }
        let identity = MaerSyncIdentityTests.identityA
        defaults.set(true, forKey: CarrierStandRows.movedKey)
        defaults.set("v7", forKey: identity.keyed(MaerSyncSession.versionKey))
        let database = try await unreadable(path)
        let rows = CarrierStandRows(database: database, defaults: defaults)
        let session = MaerSyncSession(transport: MaerSyncCarrierTests.FakeTransport(), announcer: MaerSyncCarrierTests.FakeAnnouncer(),
                                      access: { MaerSyncIdentityTests.accessA }, identity: { identity },
                                      deviceId: { "dev-a" }, defaults: defaults, rows: rows)
        #expect(rows.unread, "the precondition: the start read failed")
        #expect(defaults.string(forKey: identity.keyed(MaerSyncSession.versionKey)) == nil, "the version stayed over unknown stands")

        let owner = identity.keyed(MaerSyncSession.mirrorKey)
        try await healed(database, rows: [CarrierStandRows.key(owner, "rss:old"): [1, 100]])
        session.enqueue(upserts: ["rss:new": [2, 200]], removing: [], by: "witness")
        await rows.awaitPendingWrites()
        #expect(session.stands["rss:old"] == [1, 100], "the read row did not join the stands")
        #expect(try storedRows(path)[CarrierStandRows.key(owner, "rss:old")] == [1, 100], "a read row left with the write")
    }

    @Test("only the blocks of the states count as an old owner, not the neighboring keys")
    func theLegacyOwnersAreTheBlobs() {
        for key in ["cloudStandMirror", "cloudStandQueue", "maerSyncStands", "maerSyncStands.x/y", "maerSyncStandsQueue", "maerSyncStandsQueue.x"] {
            #expect(CarrierStandRows.isLegacyOwner(key), "\(key)")
        }
        for key in ["maerSyncStandsQueueRemovals", "maerSyncStandsQueueRemovals.x", "maerSyncStandsVersion.x",
                    "cloudStandQueueRemovals", "cloudStandToken", "maerSyncPlaylists"] {
            #expect(!CarrierStandRows.isLegacyOwner(key), "\(key)")
        }
    }

    /// The keys the move takes out of the defaults, from every spec: whole
    /// owners, owners per identity (`<owner>.<scope>`), and the prefixes of
    /// keys with one entry each.
    nonisolated static let legacySpecs: [CarrierRowsSpec] = [.stands, .records, .stamps, .documents, .jumpRings, .bookmarks]

    nonisolated static func isLegacyKey(_ key: String) -> Bool {
        legacySpecs.contains { spec in
            spec.legacyOwners.contains(key)
                || spec.legacyScopedOwners.contains { key == $0 || key.hasPrefix($0 + ".") }
                || spec.legacyPrefixes.contains { key.hasPrefix($0) }
        }
    }

    /// The names a source declares for an old key: a constant whose value
    /// is one, or a function whose text begins with one (a key per entry).
    nonisolated static func legacyNames(declaredIn code: String) -> Set<String> {
        let patterns = [#"let\s+(\w+)\s*(?::\s*String\s*)?=\s*"([^"\\]*)"#, #"func\s+(\w+)\([^)]*\)\s*->\s*String\s*\{\s*"([^"\\]*)"#]
        var names: Set<String> = []
        for pattern in patterns {
            let regex = try! NSRegularExpression(pattern: pattern)
            for match in regex.matches(in: code, range: NSRange(code.startIndex..., in: code)) {
                guard let name = Range(match.range(at: 1), in: code), let value = Range(match.range(at: 2), in: code) else { continue }
                if isLegacyKey(String(code[value])) { names.insert(String(code[name])) }
            }
        }
        return names
    }

    /// Whether a source reads an old key from the defaults, through any
    /// door: a read of the defaults by key, or a read of the house door
    /// `AppStorageKeys`. The key is an old name as text, a name the same
    /// source declares for one (`own`, also as `Self.`), or `Type.name`
    /// of a type whose source declares it (`byType`). The value decides,
    /// not the name: the same name for another key is no reader. Writes and
    /// removals are no reads.
    nonisolated static func readsALegacyKey(_ code: String, own: Set<String>, byType: [String: Set<String>]) -> Bool {
        let defaults = #"\.(?:data|object|dictionary|array|stringArray|string|integer|double|float|bool|url)\(forKey:\s*"#
        let door = #"AppStorageKeys\.(?:data|object|dictionary|array|stringArray|string|int|double|float|bool|exists)\(\s*"#
        let regex = try! NSRegularExpression(pattern: "(?:" + defaults + "|" + door + #")("[^"\\]*|[A-Za-z_][\w.]*)"#)
        for match in regex.matches(in: code, range: NSRange(code.startIndex..., in: code)) {
            guard let range = Range(match.range(at: 1), in: code) else { continue }
            let key = String(code[range])
            if key.hasPrefix("\"") {
                if isLegacyKey(String(key.dropFirst())) { return true }
                continue
            }
            let parts = key.split(separator: ".").map(String.init)
            guard let name = parts.last else { continue }
            if parts.count == 1 || (parts.count == 2 && parts[0] == "Self") {
                if own.contains(name) { return true }
            } else if byType[parts[parts.count - 2]]?.contains(name) == true {
                return true
            }
        }
        return false
    }

    @Test("the reader of old keys sees every door and the value of the constant, not its name; writing and deleting do not read")
    func theLegacyReaderSeesEveryDoorAndTheValue() {
        let carrier = "struct OldCarrier {\n    static let mirrorKey = \"cloudStandMirror\"\n    static let queueKey: String = \"cloudStandQueue\"\n"
            + "    static func ring(_ id: String) -> String { \"jumpRing.\\(id)\" }\n}"
        let own = Self.legacyNames(declaredIn: carrier)
        #expect(own == ["mirrorKey", "queueKey", "ring"], "the declared names of old keys: \(own.sorted())")
        let byType = ["OldCarrier": own]
        #expect(Self.readsALegacyKey("let d = defaults.data(forKey: Self.mirrorKey)", own: own, byType: [:]), "a read by key")
        #expect(Self.readsALegacyKey("let m = AppStorageKeys.dictionary(mirrorKey)", own: own, byType: [:]), "the house door")
        #expect(Self.readsALegacyKey("let d = store.object(forKey: OldCarrier.mirrorKey)", own: [], byType: byType), "a type's constant")
        #expect(Self.readsALegacyKey("let d = defaults.data(forKey: \"maerSyncStandsQueue\")", own: [], byType: [:]), "an old name as text")
        #expect(Self.readsALegacyKey("let d = defaults.data(forKey: \"maerSyncChoices.\\(scope)\")", own: [], byType: [:]), "an owner per identity")
        #expect(!Self.isLegacyKey("maerSyncStandsQueueRemovals"), "a key of this build that begins like an old one")
        #expect(Self.readsALegacyKey("let r = defaults.data(forKey: \"bookmarkCache.\\(id)\")", own: [], byType: [:]), "a key per entry")
        #expect(Self.readsALegacyKey("let r = AppStorageKeys.data(OldCarrier.ring(id))", own: [], byType: byType), "a function of a key per entry")
        let feed = "enum FeedAuth {\n    static let stampsKey = \"feedAuthStamps\"\n}"
        #expect(Self.legacyNames(declaredIn: feed).isEmpty, "another key under a shared name")
        #expect(!Self.readsALegacyKey("let s = defaults.dictionary(forKey: FeedAuth.stampsKey)", own: [],
                                      byType: ["FeedAuth": [], "UserChoiceCloudSync": ["stampsKey"]]), "the name decided, not the value")
        #expect(!Self.readsALegacyKey("defaults.set(data, forKey: Self.mirrorKey)\ndefaults.removeObject(forKey: Self.mirrorKey)",
                                      own: own, byType: [:]), "a write or a removal")
        #expect(!Self.readsALegacyKey("ablage.loadNow([String: [String]].self, name: document)", own: own, byType: [:]), "a store's own document")
    }

    @Test("the tokens and versions this build keeps carry names of their own, none an older build would read")
    func theNamesOfThisBuildAreNoOldOnes() {
        let tokens = [CloudKitStandCarrier.tokenKey, CloudKitChoiceCarrier.tokenKey, CloudKitPlaylistCarrier.tokenKey,
                      CloudKitStatsCarrier.tokenKey]
        let old = CarrierRowsSpec.stands.legacyTokens + CarrierRowsSpec.records.legacyTokens
        #expect(old.count == 4 && Set(tokens).isDisjoint(with: old), "a token of this build carries an old name")
        let versions = CarrierRowsSpec.stands.legacyScopedVersions + CarrierRowsSpec.documents.legacyScopedVersions
        #expect(versions.count == 3)
        #expect(Set([MaerSyncSession.versionKey, MaerSyncSession.playlistsVersionKey, MaerSyncSession.choicesVersionKey])
            .isDisjoint(with: versions), "a version of this build carries an old name")
        #expect(!MaerSyncSession.identityKeys.isEmpty)
        #expect(!MaerSyncSession.identityKeys.contains { key in
            CarrierStandRows.isLegacyOwner(key) || CarrierDocumentRows.isLegacyOwner(key) || versions.contains(key)
        }, "an old name is kept per identity in the defaults")
    }

    @Test("a blob that does not read moves as empty and is set aside, one that reads leaves nothing aside")
    func anUnreadableBlobIsSetAside() throws {
        let suite = "carrier-aside-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let broken = Data("{\"rss:a\": [10".utf8)
        defaults.set(broken, forKey: "cloudStandMirror")
        defaults.set(try JSONEncoder().encode(["rss:q": [20.0, 2_000]]), forKey: "cloudStandQueue")
        let rows = CarrierStandRows.matching(defaults)
        #expect(rows.rows("cloudStandMirror").isEmpty)
        #expect(rows.rows("cloudStandQueue") == ["rss:q": [20, 2_000]])
        #expect(defaults.data(forKey: CorruptStore.asideKey("cloudStandMirror")) == broken, "the unreadable blob went for good")
        #expect(defaults.object(forKey: CorruptStore.asideKey("cloudStandQueue")) == nil)
    }
}
#endif
