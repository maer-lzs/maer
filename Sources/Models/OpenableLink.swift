// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// A link from a feed that a button may open in the browser.
nonisolated enum OpenableLink {
    static func url(_ text: String) -> URL? {
        URL(string: text)
    }
}
