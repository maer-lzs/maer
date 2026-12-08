// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// Before the library has a stock, the rows say nothing; Spotlight must
/// not read that as an empty library and empty its index.
struct SpotlightUnreadTests {
    @Test("no stock yet is no reading; an empty stock is an empty library")
    func noStockIsNoReading() {
        #expect(BookQuery.readItems(nil) == nil, "no stock read as an empty library")
        #expect(BookQuery.readItems([])?.isEmpty == true, "an empty stock is no empty library")
    }

    @Test("the reading of the rows asks the rule", .needsTheSources)
    func theReadingAsksTheRule() throws {
        let text = try FetchAnswerTests.squeezedSource("Sources/AppShortcuts.swift")
        #expect(text.contains("guard let items = readItems(try await rows.loadAll()?.items) else"),
                "the rows' reading makes an empty library of no stock")
    }
}
#endif
