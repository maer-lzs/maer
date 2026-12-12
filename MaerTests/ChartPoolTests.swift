// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
import Testing
@testable import Maer

/// The charts of a genre chip, asked by one rule: what answered, failed
/// only when none answered, a cancel is no failure.
@MainActor
struct ChartPoolTests {
    private static let chip = CatalogGenreAxis.Chip(key: "k", title: "K", systemImage: "x", genreIds: [1, 2])
    private static let show = PodcastSearchResult(title: "r", author: nil, artworkURL: nil,
                                                  feedURL: "https://chart.example/\(UUID().uuidString).xml")

    @Test("one genre timed out beside one that answered: the answer")
    func anAnswerBesideAFailure() async {
        let pool = await CatalogGenreAxis.chartPool(for: Self.chip) { genre in
            if genre == 1 { throw URLError(.timedOut) }
            return [Self.show]
        }
        #expect(pool.value?.map(\.feedURL) == [Self.show.feedURL])
    }

    @Test("both cancelled: cancelled, no failure")
    func bothCancelled() async {
        let pool = await CatalogGenreAxis.chartPool(for: Self.chip) { _ in throw CancellationError() }
        #expect(!pool.failed)
        #expect(pool.value == nil)
    }

    @Test("both timed out: failed")
    func bothFailed() async {
        let pool = await CatalogGenreAxis.chartPool(for: Self.chip) { _ in throw URLError(.timedOut) }
        #expect(pool.failed)
    }
}
#endif
