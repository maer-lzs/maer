// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What the chapter files of the feeds answered in this session.
@MainActor
final class FeedChapterShelf {
    /// The answer kept, nil while the address has none.
    func held(_ url: URL, duration: Double) -> [ABSChapter]? { nil }

    func mayAsk(_ url: URL, now: Date = Date()) -> Bool { true }
}
