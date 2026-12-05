// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// Every foreign import says in one line what it read and what it took,
/// as numbers without an address, at every way out: a device's log tells
/// an import that took nothing from one that did.
struct ImportSummaryLineTests {
    @Test("the line names what was read, followed, already held, on the server, not reached, paid, the states and what landed")
    func theLineNamesTheNumbers() {
        var result = PodcastSubscriptions.ImportResult()
        result.subscribed = 3
        result.alreadySubscribed = 2
        result.onServer = 1
        result.failed = 4
        result.paidSkipped = 5
        result.progressApplied = 7
        result.serverUnread = true
        result.showsInSource = 20
        let line = result.summary(read: 15, states: 9)
        #expect(line == "read=15 followed=3 already=2 onServer=1 notReached=4 paid=5 states=9 applied=7 serverUnread=true inSource=20")
        #expect(!line.contains("http"))
    }

    @Test("the import writes the line at every way out, by a defer after its read", .needsTheSources)
    func theImportWritesTheLine() throws {
        let subs = try FetchAnswerTests.squeezedSource("Sources/Providers/PodcastSubscriptions.swift")
        #expect(subs.contains("defer { Logger.rss.notice(\"FOREIGN import summary \\(result.summary(read: feeds.count, states: library.states.count), privacy: .public)\") }"))
    }
}
#endif
