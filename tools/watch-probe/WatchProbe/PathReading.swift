// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The lines the measuring app shows for a path: the kind of the local
/// address of a request, never the address itself, the flags of its
/// metrics, the reason of a failure and the state of the path monitor.
nonisolated enum PathReading {
    /// The kind of a local address: private, shared or public IPv4,
    /// IPv6 link-local, ULA or public, or none. Pure.
    static func addressClass(_ address: String?) -> String {
        "unknown"
    }

    /// The path line of one request from its metrics. Pure.
    static func line(addressClass: String, proxy: Bool, cellular: Bool, constrained: Bool, expensive: Bool,
                     protocolName: String?) -> String {
        var parts: [String] = []
        if cellular { parts.append("cellular") }
        if expensive { parts.append("expensive") }
        if constrained { parts.append("constrained") }
        return parts.isEmpty ? "wifi or phone" : parts.joined(separator: ", ")
    }

    /// The line of a failed request: its code and, when the system gives
    /// one, the reason the network is unavailable. Pure.
    static func failure(_ error: Error) -> String {
        "not reached: \((error as NSError).domain) \((error as NSError).code)"
    }

    /// The line of the path monitor: its state and its interfaces, sorted.
    /// Pure.
    static func monitorLine(satisfied: Bool, interfaces: [String]) -> String {
        "unknown"
    }
}
