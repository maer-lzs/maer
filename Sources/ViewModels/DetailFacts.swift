// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// What a detail page says about its title above its main button.
nonisolated enum DetailFacts {
    /// The media whose facts the page says. The entry that opened the page
    /// carries most of them already; said only once the detail came, their
    /// lines pushed the main button down under the finger.
    static func media(entry: LibraryItem, detail: LibraryItemDetail?) -> LibraryItemMedia? {
        detail?.media ?? entry.media
    }
}
