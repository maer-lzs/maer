// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A failed search is not an answer, and an unreadable statement is not a
/// tombstone.
struct CollectedYellowTests {
    private static func code(_ path: String) throws -> String {
        FetchAnswerTests.squeezed(try SourceTree.text(SourceTree.root.appendingPathComponent(path)))
    }

    @Test("the live row is loaded only when no search failed")
    func liveRowLoadedOnlyWithoutFailure() {
        #expect(OERRCuration.liveRowIsLoaded(answers: 3, failures: 0))
        #expect(!OERRCuration.liveRowIsLoaded(answers: 2, failures: 1))
        #expect(!OERRCuration.liveRowIsLoaded(answers: 0, failures: 0))
        #expect(!OERRCuration.liveRowIsLoaded(answers: 0, failures: 2))
    }

    @Test("a row whose search failed asks again at the next open, one that was answered whole does not", .ownStores)
    @MainActor
    func liveRowAsksAgainAfterAFailure() async {
        var asked = 0
        var failing = true
        let languages = ["de", "en"]
        let store = OERRLiveStore { _, _ in
            asked += 1
            // One search of the row fails, the others answer.
            if failing, asked == 1 { throw URLError(.timedOut) }
            return []
        }
        await Reachability.$assumed.withValue(true) {
            await store.ensureLoaded(forLanguages: languages)
            let first = asked
            #expect(first > 1, "the precondition: the row asks more than once, and one of them failed")
            #expect(!store.current(forLanguages: languages).isEmpty, "a failed search empties the row")
            failing = false
            await store.ensureLoaded(forLanguages: languages)
            #expect(asked == 2 * first, "a failed search counts as an answer")
            await store.ensureLoaded(forLanguages: languages)
            #expect(asked == 2 * first, "a row answered whole asks on every open")
        }
    }

    @Test("a station statement: readable, tombstone, unreadable")
    func stationStatement() throws {
        let station = RadioStation(id: "s1", name: "One", streamURL: "https://example.org/s1")
        let data = try JSONEncoder().encode(station)
        #expect(StationStatement.read(.data(data)) == .station(station))
        #expect(StationStatement.read(nil) == .tombstone)
        #expect(StationStatement.read(.data(Data("{".utf8))) == .unreadable)
        #expect(StationStatement.read(.string("s1")) == .unreadable)
    }

    /// What another device said about a station of this one.
    enum Said: CaseIterable, Sendable {
        case unreadable, otherKind, removal
        var value: UserChoiceValue? {
            switch self {
            case .unreadable: .data(Data("{".utf8))
            case .otherKind: .bool(true)
            case .removal: nil
            }
        }
    }

    /// The device holds a favourite, a station entered by hand and a chosen
    /// stream; the other device's newer statements arrive in one round.
    @Test("a statement this build cannot read leaves the favourite, the own station and the chosen stream; a removal takes them",
          arguments: Said.allCases)
    @MainActor
    func anUnreadableStatementTakesNothing(_ said: Said) throws {
        let own = OwnDefaults()
        defer { own.remove() }
        let favorite = Self.station("radio:rb:kept")
        let manual = Self.station("radio:manual:kept")
        RadioStore.replaceFavorites([favorite], defaults: own.defaults)
        RadioStore.addManualAdopted(manual, defaults: own.defaults)
        let chosen = RadioMapping.variantKey(for: favorite)
        RadioStore.setSelectedVariantAdopted(key: chosen, streamURL: "https://example.org/hd", defaults: own.defaults)
        try #require(RadioStore.selectedVariantURL(for: favorite, defaults: own.defaults) == "https://example.org/hd")
        let cloud = UserChoiceFakeCloud()
        let entry = Self.entry(said.value, t: 9_000).plist
        cloud.storage = [UserChoiceCloudSync.blobKey: [
            UserChoiceCatalog.favoritePrefix + favorite.id: entry,
            UserChoiceCatalog.manualStationPrefix + manual.id: entry,
            UserChoiceCatalog.variantPrefix + chosen: entry,
        ]]
        let sync = UserChoiceCloudSync(defaults: own.defaults, cloud: cloud, syncEnabled: { true },
                                       now: { 10_000 }, idFormSettled: { true })
        sync.reconcile()
        let stays = said != .removal
        #expect(RadioStore.favorites(defaults: own.defaults).contains { $0.id == favorite.id } == stays, "\(said): the favourite")
        #expect(RadioStore.manualStations(defaults: own.defaults).contains { $0.id == manual.id } == stays, "\(said): the own station")
        #expect((RadioStore.selectedVariantURL(for: favorite, defaults: own.defaults) != nil) == stays, "\(said): the chosen stream")
    }

    private static func station(_ id: String) -> RadioStation {
        RadioStation(id: id, name: id, streamURL: "https://example.org/\(id)")
    }

    private static func entry(_ value: UserChoiceValue?, t: Double, unknownKind: Bool = false) -> UserChoiceEntry {
        UserChoiceEntry(value: value, t: t, unknownKind: unknownKind)
    }

    @Test("a last-heard statement this build cannot read keeps the station heard here, a tombstone removes it")
    func recentUnreadableKeeps() throws {
        let readable = try JSONEncoder().encode(Self.station("s3"))
        let statements: [(id: String, entry: UserChoiceEntry?)] = [
            ("s1", Self.entry(.data(Data("{".utf8)), t: 9_000)),
            ("s2", Self.entry(nil, t: 9_000, unknownKind: true)),
            ("s3", Self.entry(.data(readable), t: 7_000)),
            ("s4", Self.entry(nil, t: 9_000)),
            ("s5", Self.entry(.string("s5"), t: 9_000)),
            ("s6", nil),
        ]
        let read = UserChoiceMerge.recentElements(
            statements: statements, local: ["s1", "s2", "s4", "s6"].map(Self.station),
            localTimesMs: ["s1": 5_000, "s4": 4_000])
        let kept = read.elements.map { "\($0.station.id)@\(Int($0.t))" }.sorted()
        #expect(kept == ["s1@5000", "s2@0", "s3@7000", "s6@0"])
        #expect(read.unreadable.sorted() == ["s1", "s2", "s5", "s6"])
    }

    @Test("a chosen stream statement: a stream, a tombstone, or unreadable")
    func variantStatement() {
        let read = { ChoiceStatement<String>.read($0, \.text) }
        #expect(read(Self.entry(.string("https://example.org/a"), t: 1)) == .value("https://example.org/a"))
        #expect(read(Self.entry(nil, t: 1)) == .tombstone)
        #expect(read(Self.entry(.bool(true), t: 1)) == .unreadable)
        #expect(read(Self.entry(nil, t: 1, unknownKind: true)) == .unreadable)
    }
}
#endif
