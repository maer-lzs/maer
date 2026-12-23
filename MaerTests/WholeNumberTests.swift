// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// A number a server sends as a whole number: one the device cannot count
/// is no number, never a stop of the app.
struct WholeNumberTests {
    @Test("a number beyond what the device counts is none")
    func aYearBeyondIntIsEmpty() {
        for value in [1e30, -1e30, Double.infinity, -Double.infinity, Double.nan, 9.3e18] {
            #expect(WholeNumber.of(value) == nil, "\(value)")
        }
    }

    @Test("a whole number as a decimal stays whole, cut toward zero as before")
    func aYearAsDoubleStaysWhole() throws {
        #expect(WholeNumber.of(2024.0) == 2024)
        #expect(WholeNumber.of(2024.7) == 2024)
        #expect(WholeNumber.of(-3.9) == -3)
        func year(_ json: String) throws -> String {
            try JSONDecoder().decode(LenientString.self, from: Data(json.utf8)).value
        }
        #expect(try year("2024") == "2024")
        #expect(try year("\"1999\"") == "1999")
        #expect(try year("2024.5") == "2024")
    }

    @Test("a year beyond what the device counts decodes empty, and its book loads")
    func aHugeYearDecodesEmpty() throws {
        #expect(try JSONDecoder().decode(LenientString.self, from: Data("1e30".utf8)).value == "")
        #expect(try JSONDecoder().decode(LenientString.self, from: Data("-1e30".utf8)).value == "")
        let metadata = #"{"title":"Zauberberg","publishedYear":1e30}"#
        let decoded = try JSONDecoder().decode(LibraryItemMetadata.self, from: Data(metadata.utf8))
        #expect(decoded.title == "Zauberberg", "das Buch laedt mit")
        #expect(decoded.publishedYear?.value == "")
    }

    @Test("the lyrics lookup and the player ask the rule")
    func theSiblingsAskTheRule() {
        #expect(LyricsService.durationItem(1e30) == nil, "keine Dauer, die das Geraet nicht zaehlt")
        #expect(LyricsService.durationItem(245.6)?.value == "245")
        #expect(LyricsService.durationItem(0) == nil)
        #expect(ClockText.position(1e30) == "0:00")
        #expect(ClockText.position(.infinity) == "0:00")
        #expect(ClockText.position(3725) == "1:02:05")
        #expect(ClockText.position(65) == "1:05")
    }

    /// Each way a number of a server or a file takes to a text, asked with
    /// one the device cannot count: each gives its word for "none".
    @Test("no whole number from a server without the rule: the year, the lyrics, the clock and archive.org's lengths",
          arguments: ["1e30", "-1e30", "9.3e18"])
    func noWholeNumberWithoutTheRule(huge: String) async throws {
        let value = try #require(Double(huge))
        #expect(try JSONDecoder().decode(LenientString.self, from: Data(huge.utf8)).value == "")
        #expect(LyricsService.durationItem(value) == nil)
        #expect(ClockText.position(value) == "0:00")
        let suite = "whole-number-\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let wire = RememberedNoneTests.Wire(["huge": .files([(format: "VBR MP3", length: huge)]),
                                             "next": .files([(format: "VBR MP3", length: "600.4")])])
        let service = ArchiveRuntimeService(wire: wire.wire, suiteName: suite)
        await Reachability.$assumed.withValue(true) {
            #expect(await service.runtimeSeconds(identifier: "huge") == nil, "a length nobody can count became a runtime")
            #expect(await service.runtimeSeconds(identifier: "next") == 600.4, "the next title stopped with it")
        }
        #expect(wire.asks("huge") == 1, "the precondition: the length came from the answer")
    }
}
#endif
