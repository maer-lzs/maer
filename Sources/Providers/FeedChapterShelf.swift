// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS


import Foundation

/// What the chapter files of the feeds answered in this session, by address
/// and by the length the last chapter was closed with. A file that did not
/// come is asked again after the holdback of every lookup (`FetchHoldback`).
@MainActor
final class FeedChapterShelf {
    nonisolated enum Answer: Equatable, Sendable {
        case named([ABSChapter])
        /// The server answered, and the file names no chapter.
        case noChapters
        case failed

        var chapters: [ABSChapter]? {
            if case .named(let chapters) = self { return chapters }
            return nil
        }
    }

    nonisolated private struct Key: Hashable {
        var url: URL
        var duration: Double
    }

    private var answers: [Key: Answer] = [:]
    private var failedAt: [URL: Date] = [:]

    /// The answer kept, nil while the address has none.
    func held(_ url: URL, duration: Double) -> Answer? { answers[Key(url: url, duration: duration)] }

    func mayAsk(_ url: URL, now: Date = Date()) -> Bool { FetchHoldback.mayAsk(failedAt: failedAt[url], now: now) }

    func take(_ answer: Answer, from url: URL, duration: Double, now: Date = Date()) {
        guard answer != .failed else {
            failedAt[url] = now
            return
        }
        failedAt[url] = nil
        answers[Key(url: url, duration: duration)] = answer
    }
}
