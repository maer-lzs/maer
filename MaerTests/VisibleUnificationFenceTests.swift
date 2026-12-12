// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The places that did one thing in two ways with a visible difference
/// now do it in one: each fence holds the one way.
struct VisibleUnificationFenceTests {
    private static func code(_ path: String) throws -> String {
        try FetchAnswerTests.squeezedSource(path)
    }

    @Test("the downloads of the podcast tab do not expand in place: the heading leads to the page with all", .needsTheSources)
    func downloadsLeadToTheirPage() throws {
        let text = try Self.code("Sources/Views/PodcastsView.swift")
        #expect(!text.contains("Show All (\\(downloaded.count))"))
    }
}
#endif
