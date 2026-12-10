// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

nonisolated enum LetterSections {
    static func letters(of sortedTitles: [String]) -> [String] {
        sortedTitles.map { title in
            let first = title.first.map {
                String($0).folding(options: .diacriticInsensitive, locale: nil).uppercased()
            } ?? "#"
            return first.rangeOfCharacter(from: .letters) != nil ? first : "#"
        }
    }
}
