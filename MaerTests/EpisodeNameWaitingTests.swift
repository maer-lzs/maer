// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// What waits to go out while another device replaces the id of an episode
/// by its outward name: it goes under that name when it is the later one,
/// and the id is not laid open again. The rounds of the runners translate
/// before they write; these are the ways out that no runner sees.
@MainActor
@Suite(.ownStores)
struct EpisodeNameWaitingTests {
    static let id = EpisodeNameStandsTests.id
    static let name = EpisodeNameStandsTests.name
    static let early = EpisodeNameStandsTests.early, late = EpisodeNameStandsTests.late, last = late + 1_000

    @Test("a waiting stand goes under the name the document holds, only when it is later; the others stay as they are")
    func whatWaitsTakesTheName() {
        let other = "rss:a:b"
        let document = [Self.name: [900, Self.late, 3_600]]
        #expect(EpisodeNames.settled([Self.id: [950, Self.last], other: [1, 1]], in: document)
            == [Self.name: [950, Self.last, 3_600], other: [1, 1]], "the length survives from the document")
        #expect(EpisodeNames.settled([Self.id: [100, Self.early]], in: document).isEmpty, "an older one goes over a newer one")
        #expect(EpisodeNames.settled([Self.id: [100, Self.late]], in: document).isEmpty, "a tie moves the name's entry")
        #expect(EpisodeNames.settled([Self.id: [1, Self.early], Self.name: [2, Self.last]], in: document) == [Self.name: [2, Self.last]])
        #expect(EpisodeNames.settled([Self.id: [950, Self.last]], in: [other: [1, 1]]) == [Self.id: [950, Self.last]])
    }

    @Test("the service: a stand written while the name came in goes out under it", arguments: [true, false])
    func theServiceTakesItUnderTheName(waitingIsLater: Bool) async throws {
        let suite = "episode-names-service-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let transport = MaerSyncCarrierTests.FakeTransport()
        let access = MaerSyncAccess(baseURL: try #require(URL(string: "https://sync.example.test")), token: "a-token")
        let session = MaerSyncSession(transport: transport, announcer: MaerSyncCarrierTests.FakeAnnouncer(), access: { access },
                                      deviceId: { "dev-a" }, defaults: defaults)
        let carrier = MaerSyncStandCarrier(session: session)
        transport.foreignWrite(kind: MaerSyncSession.standsKind, scope: "",
                               body: try MaerSyncStandsWire.encode([Self.id: [100, Self.early]]))
        await carrier.refresh(by: "witness")
        #expect(carrier.stands() == [Self.id: [100, Self.early]], "the precondition: the id stands in the pot")
        transport.foreignWrite(kind: MaerSyncSession.standsKind, scope: "",
                               body: try MaerSyncStandsWire.encode([Self.name: [900, Self.late]]))
        carrier.write(upserts: [Self.id: waitingIsLater ? [950, Self.last] : [50, Self.early + 1]], removing: [], by: "witness")
        await session.settleStands()
        let stored = try #require(transport.documents[MaerSyncCarrierTests.FakeTransport.key(MaerSyncSession.standsKind, "")])
        #expect(try MaerSyncStandsWire.decode(stored.body) == [Self.name: waitingIsLater ? [950, Self.last] : [900, Self.late]])
        #expect(carrier.stands()[Self.id] == nil)
    }

    @Test("CloudKit: a stand that waited offline goes out under the name another device brought", arguments: [true, false])
    func theZoneTakesItUnderTheName(waitingIsLater: Bool) async throws {
        let suite = "episode-names-zone-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let database = CloudKitStandCarrierTests.FakeDatabase()
        let carrier = CloudKitStandCarrier(database: database, fallback: KeyValueStandCarrier(cloud: InMemoryCloudStore(), spacingSeconds: 0),
                                           defaults: defaults)
        carrier.start {}
        await carrier.refresh(by: "witness")
        database.refuseEveryModify = .transport("offline")
        carrier.write(upserts: [Self.id: waitingIsLater ? [950, Self.last] : [50, Self.early]], removing: [], by: "play")
        await carrier.refresh(by: "tick")
        database.foreignWrite(CloudStandRecord(itemId: Self.name, entry: [900, Self.late], tombstone: false))
        database.refuseEveryModify = nil
        await carrier.refresh(by: "tick")
        #expect(database.records[Self.id] == nil, "the id was laid open again")
        #expect(database.records[Self.name]?.record.entry == (waitingIsLater ? [950, Self.last] : [900, Self.late]))
        carrier.stop()
    }

    @Test("two bodies of the choices joined: the later statement under the name, the id not beside it")
    func joinedChoicesKeepTheName() throws {
        let rate = AppStorageKeys.playbackRatePrefix, last = AppStorageKeys.lastPlayedItemId
        func body(_ entries: [String: UserChoiceEntry]) throws -> Data { try MaerSyncChoiceWire.encode(entries.mapValues(\.plist)) }
        func read(_ data: Data?) throws -> [String: UserChoiceEntry] {
            let body = try #require(data)
            return try #require(MaerSyncChoiceWire.decode(body)).compactMapValues(UserChoiceEntry.from(plist:))
        }
        let served = try body([rate + Self.name: .init(value: .double(2), t: 10)])
        let later = try body([rate + Self.id: .init(value: .double(3), t: 20), last: .init(value: .string(Self.id), t: 20)])
        #expect(try read(MaerSyncSession.mergedPending(kind: MaerSyncSession.choicesKind, live: served, other: later))
            == [rate + Self.name: .init(value: .double(3), t: 20), last: .init(value: .string(Self.name), t: 20)])
        let older = try body([rate + Self.id: .init(value: .double(1), t: 5)])
        #expect(MaerSyncSession.mergedPending(kind: MaerSyncSession.choicesKind, live: served, other: older)
            == MaerSyncSession.mergedPending(kind: MaerSyncSession.choicesKind, live: served, other: served),
                "a body that says nothing new would go out again")
    }

    @Test("two bodies of the lists joined: the episode stands once, under the name")
    func joinedListsKeepTheName() throws {
        func body(_ ids: [String], at moment: Double) throws -> Data {
            try MaerSyncPlaylistWire.encode(.init(lists: ["l": .init(name: "Folgen", updatedAt: moment, itemIds: ids)]))
        }
        let joined = try #require(MaerSyncSession.mergedPending(kind: MaerSyncSession.playlistsKind,
                                                                live: body([Self.name], at: 1_000), other: body([Self.id, "rss:a:b"], at: 2_000)))
        #expect(MaerSyncPlaylistWire.decode(joined)?.lists["l"]?.itemIds == [Self.name, "rss:a:b"])
    }
}
#endif
