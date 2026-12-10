// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The letter each title of a sorted list stands under, so the sections cut
/// where the letter changes follow the system's sort and no letter stands
/// twice. Pure.
nonisolated enum LetterSections {
    /// One letter per title of `sortedTitles`, in their order. The letter is
    /// the first character written in Latin (Æ to A, Ø to O, Ł to L, Œ to O,
    /// ß to S), without accents, upper case, as the sort places it; when that
    /// letter's section is already closed, the character's own form; when
    /// that is closed too, the running section. No letter gives `#`.
    /// Before, Æ, Ø, Ł and Œ kept their own form and split their base
    /// letter into two sections (measured: A, L and O twice), and ß opened
    /// a section "SS".
    static func letters(of sortedTitles: [String]) -> [String] {
        var closed: Set<String> = []
        var current: String?
        var out: [String] = []
        for title in sortedTitles {
            let candidates = [written(title, latin: true), written(title, latin: false)]
            let letter = candidates.first { $0 == current || !closed.contains($0) } ?? current ?? "#"
            if letter != current {
                if let current { closed.insert(current) }
                current = letter
            }
            out.append(letter)
        }
        return out
    }

    /// The first character of `title` as a section letter, written in Latin
    /// first when `latin`; `#` for anything that is no letter.
    static func written(_ title: String, latin: Bool) -> String {
        guard let first = title.first else { return "#" }
        var text = String(first)
        if latin, let ascii = text.applyingTransform(StringTransform("Latin-ASCII"), reverse: false),
           let head = ascii.first {
            text = String(head)
        }
        let letter = text.folding(options: .diacriticInsensitive, locale: nil).uppercased()
        return letter.rangeOfCharacter(from: .letters) != nil ? letter : "#"
    }
}
