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

    @Test("the live row asks the rule", .needsTheSources)
    func liveRowAsksTheRule() throws {
        let text = try Self.code("Sources/Providers/OERRLiveStore.swift")
        #expect(text.contains("OERRCuration.liveRowIsLoaded(answers:"))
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

    @Test("favourites and own stations read their statement by the rule", .needsTheSources)
    func syncReadsTheRule() throws {
        let text = try Self.code("Sources/Networking/UserChoiceCloudSync.swift")
        #expect(text.components(separatedBy: "StationStatement.read(").count - 1 == 2)
        // The comment is read in the raw file: the squeezed text drops comments.
        let raw = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Networking/UserChoiceCloudSync.swift"))
        #expect(!raw.contains("the other device writes it again"))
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

    @Test("the last-heard ring reads its statements by the rule, and a station is decoded in one place", .needsTheSources)
    func recentsReadTheRule() throws {
        let sync = try Self.code("Sources/Networking/UserChoiceCloudSync.swift")
        #expect(sync.contains("UserChoiceMerge.recentElements("))
        #expect(sync.components(separatedBy: "decode(RadioStation.self").count - 1 == 0)
        var decoders: [String: Int] = [:]
        for (name, text) in ProjectFileIntegrityTests.sourceTexts() {
            let count = text.components(separatedBy: "decode(RadioStation.self").count - 1
            if count > 0 { decoders[name] = count }
        }
        #expect(decoders == ["StationStatement.swift": 1], "a station decoded beside the statement rule: \(decoders)")
    }

    @Test("a chosen stream statement: a stream, a tombstone, or unreadable")
    func variantStatement() {
        let read = { ChoiceStatement<String>.read($0, \.text) }
        #expect(read(Self.entry(.string("https://example.org/a"), t: 1)) == .value("https://example.org/a"))
        #expect(read(Self.entry(nil, t: 1)) == .tombstone)
        #expect(read(Self.entry(.bool(true), t: 1)) == .unreadable)
        #expect(read(Self.entry(nil, t: 1, unknownKind: true)) == .unreadable)
    }

    @Test("the chosen stream reads its statement by the rule", .needsTheSources)
    func variantReadsTheRule() throws {
        let text = try Self.code("Sources/Networking/UserChoiceCloudSync.swift")
        #expect(text.contains(#"switch ChoiceStatement.read(entry, \.text) { case .value(let url): RadioStore.setSelectedVariantAdopted"#))
    }
}
#endif
