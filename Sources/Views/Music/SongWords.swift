// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Combine
import Foundation

/// The words of the song that plays; nil while they are asked, and where a
/// song has none.
@MainActor
final class SongWords: ObservableObject {
    @Published private(set) var words: SongLyrics?

    /// An answer that comes after its task was cancelled changes nothing.
    /// `ask` is nil when no song plays.
    func show(_ ask: (() async -> SongLyrics?)?) async {
        guard let ask else { words = nil; return }
        let found = await ask()
        guard !Task.isCancelled else { return }
        words = found
    }
}
