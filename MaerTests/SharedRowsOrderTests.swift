// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Testing
import Foundation
@testable import Maer

/// The car's list of a show asked the order of the show's page, a view,
/// from the shared rows, and read the stored sort always as that of a
/// followed show: a show listened along without following it came in the
/// order of the followed mode, not its own.
struct SharedRowsOrderTests {
    @Test("the shared rows ask the order of the models and the mode of the show", .needsTheSources)
    func theRowsAskTheModels() throws {
        let rows = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/ViewModels/SharedRows.swift"))
        #expect(!rows.contains("PodcastShowView."), "the shared rows ask a view")
        #expect(rows.contains("PodcastEpisodeOrder.ordered(show, newestFirst: preferences.newestFirst)"))
        #expect(rows.contains("PodcastShowPreferences.load(showId: show.id, mode: PodcastEpisodeOrder.mode(of: show))"))
        let page = try SourceTree.text(SourceTree.root.appendingPathComponent("Sources/Views/Podcasts/PodcastShowView.swift"))
        #expect(page.contains("PodcastEpisodeOrder.ordered(show, newestFirst: newestFirst)"), "the page has an order of its own")
    }
}
#endif
