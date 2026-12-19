// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// When the rows of what was heard are read again: Start's Listen Again
/// and the music tab's Recently Played. They are read in a task under this
/// key, not in drawing, so a tab switch reads nothing; the row keeps what
/// it read last until the key changes. A listen bumps the revision; the
/// order of the shelf counts, it is newest first.
nonisolated enum ListenAgainKey {
    static func home(albums: [String], continued: [String], radio: [String], revision: Int, hidden: Int) -> String {
        "\(revision)-\(hidden)-\(albums.joined(separator: ","))-\(continued.joined(separator: ","))-\(radio.joined(separator: ","))"
    }

    static func music(heard: [String], revision: Int) -> String {
        "\(revision)-\(heard.joined(separator: ","))"
    }
}
