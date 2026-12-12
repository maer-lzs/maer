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
}
#endif
