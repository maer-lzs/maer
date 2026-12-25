// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The sign-in inside a station's address (`https://name:password@host`).
/// A key in the query stays: it cannot be told from any other value.
nonisolated enum StationSignIn {
    /// The name and the password of the address, decoded; nil for one
    /// without a sign-in.
    static func of(_ address: String) -> (user: String, password: String)? {
        guard KnownServers.withoutSignIn(address) != address, let parts = URLComponents(string: address),
              let user = parts.user else { return nil }
        return (user, parts.password ?? "")
    }

    /// The station as every list keeps it and every statement carries it,
    /// its variants included.
    static func bare(_ station: RadioStation) -> RadioStation {
        var out = station.at(KnownServers.withoutSignIn(station.streamURL))
        out.variants = station.variants?.map(bare)
        return out
    }
}
