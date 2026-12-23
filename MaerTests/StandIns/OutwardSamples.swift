// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

#if canImport(Testing)
import Foundation
@testable import Maer

/// Two servers, two salts of a device and the register of who owns a title.
enum OutwardSamples {
    nonisolated static let saltA = Data(repeating: 1, count: OutwardServerTag.saltLength)
    nonisolated static let saltB = Data(repeating: 2, count: OutwardServerTag.saltLength)
    nonisolated static let serverA = "https://books.example.org"
    nonisolated static let serverB = "https://other.example.net"

    static func owners(_ pairs: [String: String]) -> ItemOwners {
        var owners = ItemOwners()
        for (server, ids) in Dictionary(grouping: pairs, by: \.value) {
            owners.noteFullLoad(ids: Set(ids.map(\.key)), server: server)
        }
        return owners
    }
}
#endif
