// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The rows the CloudKit carriers keep of their records: the moment, the
/// tombstone where the record has one, and the payload. One codec for the
/// carriers of the choices, the playlists and the stats.
nonisolated enum CarrierRowCodec {
    /// A record as its row.
    static func row(t: Double, tombstone: Bool?, payload: Data) -> [String] {
        []
    }

    /// A row read back; nil for a row of another shape.
    static func record(_ row: [String], withTombstone: Bool) -> (t: Double, tombstone: Bool, payload: Data)? {
        nil
    }
}
