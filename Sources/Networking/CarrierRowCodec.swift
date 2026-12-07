// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The rows the CloudKit carriers keep of their records: the moment, the
/// tombstone where the record has one, and the payload in base64. One codec
/// for the carriers of the choices, the playlists and the stats; each one
/// spelled it out itself before. Fence `RestCostTwinsTests.theTwinsAreOne`.
nonisolated enum CarrierRowCodec {
    /// A record as its row: three fields with a tombstone, two without.
    static func row(t: Double, tombstone: Bool?, payload: Data) -> [String] {
        let encoded = payload.base64EncodedString()
        guard let tombstone else { return [String(t), encoded] }
        return [String(t), tombstone ? "1" : "0", encoded]
    }

    /// A row read back; nil for a row of another shape or unreadable fields.
    static func record(_ row: [String], withTombstone: Bool) -> (t: Double, tombstone: Bool, payload: Data)? {
        guard row.count == (withTombstone ? 3 : 2), let t = Double(row[0]),
              let payload = Data(base64Encoded: row[withTombstone ? 2 : 1]) else { return nil }
        return (t, withTombstone && row[1] == "1", payload)
    }
}
