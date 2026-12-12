// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The title a new bookmark is offered with: the name of the chapter at
/// that time, else the time itself.
nonisolated enum BookmarkTitle {
    static func suggested(at time: Double, chapters: [ABSChapter]) -> String {
        // The chapter the player names at this time: none in a gap or past
        // the last chapter's end.
        if let chapter = ChapterModel.current(at: time, in: chapters), !chapter.title.isEmpty {
            return chapter.title
        }
        return ClockText.position(time)
    }
}
