// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The choices of a document whose episodes may stand under two names: an
/// episode's rate or its hidden mark by its key, the title heard last by
/// its value.
nonisolated extension EpisodeNames {
    /// The item ids one choice names, by its key or by its value.
    static func ids(in key: String, _ entry: UserChoiceEntry?) -> [String] {
        if let id = NavidromeRekey.choiceItemId(key) { return [id] }
        guard NavidromeRekey.itemValuedChoices.contains(key), case .string(let id)? = entry?.value else { return [] }
        return [id]
    }

    /// The statements under the ids of this device, `map` first. At the same
    /// moment the one under the outward name stands, as with the stands. One
    /// whose key names an unknown episode is left out: taken in, it would lie
    /// under a key no title ever asks for.
    func choices(_ entries: [String: UserChoiceEntry], _ map: (String) -> String) -> [String: UserChoiceEntry] {
        NavidromeRekey.foldedChoices(entries, map)
    }

    /// Whether the key names an episode this device does not know.
    func isUnknown(choice key: String) -> Bool { false }

    /// Whether the statement points to an episode this device does not know.
    func pointsToUnknown(_ entry: UserChoiceEntry, at key: String) -> Bool {
        false
    }

    /// The key a choice is written under, and its value: the outward name
    /// where the document holds it.
    func written(choice key: String) -> String { key }

    func written(_ value: UserChoiceValue?, at key: String) -> UserChoiceValue? {
        value
    }
}
