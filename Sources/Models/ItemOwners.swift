// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Which Audiobookshelf server a library id belongs to: the one whose last
/// full load named it. A library id carries no server, so on a device that
/// knew more than one server this is the only way to tell whose book left.
///
/// The register lives beside the id, on this device only, never in a
/// carrier: the ids stay as they are everywhere they are kept or travel.
/// An id no full load named has no owner. An id keeps its owner when a
/// later list does not name it: absent is not gone.
nonisolated struct ItemOwners: Codable, Equatable, Sendable {
    /// Library id → the server's one name (`ABSServerScope.identity`).
    private(set) var owners: [String: String] = [:]

    init(owners: [String: String] = [:]) {
        self.owners = owners
    }

    func owner(of itemId: String) -> String? { owners[itemId] }

    /// A full load of `server` named `ids`: they are its now, also an id
    /// another server named before (the last full load to name it wins).
    /// Ids with a namespace name their source themselves and stay out.
    /// Answers whether anything changed.
    @discardableResult
    mutating func noteFullLoad(ids: Set<String>, server: String) -> Bool {
        let name = ABSServerScope.identity(of: server)
        var changed = false
        for id in ids where ItemNamespace.of(id) == nil && owners[id] != name {
            owners[id] = name
            changed = true
        }
        return changed
    }
}
