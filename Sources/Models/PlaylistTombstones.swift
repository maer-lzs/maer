// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The deletion marks of the playlists as stored, read and written so that
/// what does not read never reads as empty (rule 11): every number of an
/// entry is a moment, an entry of another kind is not read but stays as it
/// lay at every write. Before, one entry of another kind made the whole
/// read empty, and the next write took every mark with it, so deleted
/// lists came back with the next reconcile. Pure.
nonisolated enum PlaylistTombstones {
    /// The marks of `raw`: each entry whose value is a number.
    static func marks(_ raw: Any?) -> [String: Double] {
        guard let entries = raw as? [String: Any] else { return [:] }
        return entries.compactMapValues { ($0 as? NSNumber)?.doubleValue }
    }

    /// What a write stores: the marks, over the entries of `raw` that are
    /// no marks, kept as they lay.
    static func merged(_ marks: [String: Double], over raw: Any?) -> [String: Any] {
        var out = ((raw as? [String: Any]) ?? [:]).filter { !($0.value is NSNumber) }
        for (id, moment) in marks { out[id] = moment }
        return out
    }

    /// Whether `raw` is a value that is no set of marks at all.
    static func isUnread(_ raw: Any?) -> Bool {
        raw != nil && !(raw is [String: Any])
    }
}
