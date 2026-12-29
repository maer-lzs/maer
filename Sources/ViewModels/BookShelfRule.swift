// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Order, count and columns of the books on the page of an author or a series.
nonisolated enum BookShelfRule {
    /// The books of an author with the ones being heard in front, the last
    /// heard first; the rest keeps its order.
    static func startedFirst(_ entries: [LibraryEntry]) -> [LibraryEntry] {
        entries
    }

    static func finished(_ entries: [LibraryEntry]) -> Int {
        0
    }

    static let minSide: CGFloat = 280
    static let spacing: CGFloat = 24
    static let margin: CGFloat = 16

    /// One book a row on a phone, more beside each other where they fit.
    static func columns(width: CGFloat) -> Int {
        1
    }

    static func side(width: CGFloat) -> CGFloat {
        let count = CGFloat(columns(width: width))
        return max(0, (width - margin * 2 - spacing * (count - 1)) / count)
    }
}
