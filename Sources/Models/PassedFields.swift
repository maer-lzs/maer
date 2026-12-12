// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Fields of a synced document this build does not know, kept as they
/// arrived so they are written back unchanged.
/// Only values JSON can carry are kept: every wire of a list can write
/// them, the key-value blob and the CloudKit record alike.
nonisolated struct PassedFields: Sendable, Equatable {
    /// The wire a list is written to.
    enum Wire: Sendable { case keyValue, record }

    /// The fields the wire can carry, as they arrived.
    func fields(for wire: Wire) -> [String: Any] { dictionary }

    /// The fields as JSON with sorted keys, so equal fields are equal bytes;
    /// nil when there are none.
    private let json: Data?

    init(_ fields: [String: Any] = [:]) {
        let kept = fields.filter { JSONSerialization.isValidJSONObject([$0.key: $0.value]) }
        // bearable, because only values JSON accepts are left; a failure keeps no fields, as before this type
        json = kept.isEmpty ? nil : try? JSONBody.data(kept, options: [.sortedKeys])
    }

    var dictionary: [String: Any] {
        guard let json else { return [:] }
        // bearable, because the bytes were written by the init above from a valid object
        return ((try? JSONSerialization.jsonObject(with: json)) as? [String: Any]) ?? [:]
    }

    var isEmpty: Bool { json == nil }

    /// These fields, with the other side's added where this side has none.
    func supplemented(by other: PassedFields) -> PassedFields {
        guard !other.isEmpty else { return self }
        return PassedFields(dictionary.merging(other.dictionary) { mine, _ in mine })
    }
}
