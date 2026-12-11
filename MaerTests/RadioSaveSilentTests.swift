// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// A list of stations that does not encode is not saved, and says so in a
/// line: before, the change was lost without a word.
struct RadioSaveSilentTests {
    @Test("the save of a station list says when it does not encode", .needsTheSources)
    func theSaveSpeaks() throws {
        let text = SyncContractFenceTests.stripped(try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Models/RadioModels.swift")))
        let start = try #require(text.range(of: "private static func save(_ stations: [RadioStation]"))
        let body = text[start.upperBound...].prefix(900)
        #expect(!body.contains("try? JSONEncoder().encode(stations)"), "the save swallows the failure")
        #expect(body.contains("Logger.library.error(\"RADIO"), "the save has no line for the failure")
    }
}
#endif
