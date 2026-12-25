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

    /// Every item id a blob of choices names.
    static func ids(inChoices blob: [String: Any]) -> [String] {
        let pointers = NavidromeRekey.itemValuedChoices.filter { blob[$0] != nil }
        return blob.keys.compactMap(NavidromeRekey.choiceItemId) + pointers.flatMap { ids(in: $0, UserChoiceEntry.from(plist: blob[$0])) }
    }

    /// The statements under the ids of this device, `map` first. At the same
    /// moment the one under the outward name stands, as with the stands. One
    /// whose key names an unknown episode is left out: taken in, it would lie
    /// under a key no title ever asks for.
    func choices(_ entries: [String: UserChoiceEntry], _ map: (String) -> String) -> [String: UserChoiceEntry] {
        let folded = NavidromeRekey.foldedChoices(entries, first: { isOutward(NavidromeRekey.choiceItemId($0) ?? "") }) { own(map($0)) }
        return named.isEmpty ? folded : folded.filter { !isUnknown(choice: $0.key) }
    }

    /// Whether the key names an episode this device does not know.
    func isUnknown(choice key: String) -> Bool { NavidromeRekey.choiceItemId(key).map { isUnknown($0) } ?? false }

    /// Whether the statement points to an episode this device does not know.
    func pointsToUnknown(_ entry: UserChoiceEntry, at key: String) -> Bool {
        NavidromeRekey.itemValuedChoices.contains(key) && Self.ids(in: key, entry).contains { isUnknown($0) }
    }

    /// The key a choice is written under, and its value: the outward name
    /// where the document holds it.
    func written(choice key: String) -> String { NavidromeRekey.choiceKey(key) { written($0) } }

    func written(_ value: UserChoiceValue?, at key: String) -> UserChoiceValue? {
        guard NavidromeRekey.itemValuedChoices.contains(key), case .string(let id)? = value else { return value }
        return .string(written(id))
    }
}
