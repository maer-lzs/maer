// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation
import OSLog

extension CatalogGenreAxis {
    /// The charts of a genre chip: every genre of the chip asked, the shows
    /// this library follows left out. Joined by `FetchAnswer.joined`: what
    /// answered, failed only when none answered, a cancel is no failure.
    @MainActor
    static func chartPool(for chip: Chip,
                          fetch: (Int) async throws -> [PodcastSearchResult] = {
                              try await ITunesDirectory().topPodcasts(genreId: $0)
                          }) async -> FetchAnswer<[PodcastSearchResult]> {
        var answers: [FetchAnswer<[PodcastSearchResult]>] = []
        for genreId in chip.genreIds {
            answers.append(await FetchAnswer.of("chart genre=\(genreId)", logger: .rss) { try await fetch(genreId) })
        }
        switch FetchAnswer.joined(answers) {
        case .value(let pool): return .value(PodcastShowSources.excludingOwned(pool))
        case let other: return other
        }
    }
}
