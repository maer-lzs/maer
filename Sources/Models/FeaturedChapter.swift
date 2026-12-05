// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The chapter a large Keep Listening card names, the one the player and
/// the mini player name: while the player holds the book, the player's own
/// chapter; otherwise the chapter of the book's stand in the list the
/// player would show (`BookChapterSource`, resolved with the files'
/// fallback). Nil between chapters and without a stand or chapters.
nonisolated enum FeaturedChapter {
    static func title(heldChapter: ABSChapter?, isHeld: Bool,
                      chapters: [ABSChapter]?, position: Double?) -> String? {
        if isHeld { return heldChapter?.title }
        guard let chapters, !chapters.isEmpty, let position else { return nil }
        return ChapterModel.current(at: position, in: chapters)?.title
    }
}
