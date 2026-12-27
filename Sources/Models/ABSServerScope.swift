// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Which Audiobookshelf server the per-book state of this device belongs
/// to. A library id carries no server, so the progress queue would hand the
/// unsent stands of one server to whichever is signed in, whose absence
/// answer drops them. This rule keeps the two apart; a server is named by
/// its normalized address, so the same instance under a new address counts
/// as another server.
nonisolated enum ABSServerScope {
    /// The one name of a server: the address without a user, a password,
    /// a query or a fragment (`KnownServers.normalized` strips the
    /// credentials), the scheme and the host in small letters, without the
    /// scheme's default port and a trailing slash. Every place that stores
    /// or compares a server asks here, so one server under two spellings
    /// stays one, and no secret reaches the settings.
    static func identity(of raw: String) -> String {
        let text = KnownServers.normalized(raw)
        guard var components = URLComponents(string: text), let host = components.host else { return text }
        components.user = nil
        components.password = nil
        components.query = nil
        components.fragment = nil
        components.scheme = components.scheme?.lowercased()
        components.host = host.lowercased()
        if (components.scheme == "https" && components.port == 443) || (components.scheme == "http" && components.port == 80) {
            components.port = nil
        }
        var name = components.string ?? text
        while name.hasSuffix("/") { name.removeLast() }
        return name
    }

    /// What the queue does with one waiting stand.
    enum QueueFate: Equatable, Sendable {
        case send
        /// Sent, but an absence answer keeps it: the signed-in server
        /// changed after it was queued, so the answer may be another
        /// server's.
        case sendKeptOnAbsence
        /// Queued under another server: neither sent nor dropped.
        case wait
    }

    /// The addresses a stand can be queued under now, one per family that
    /// owns titles (`ItemNamespace.serverFamily`).
    struct QueueServers: Equatable, Sendable {
        /// The signed-in Audiobookshelf server, for a library id.
        var library: String?
        var jellyfin: String?
        var subsonic: String?

        /// The address of the server that owns `itemId`, nil for a title
        /// without a server of its own.
        func address(of itemId: String) -> String? {
            switch ItemNamespace.serverFamily(of: itemId) {
            case .library: library
            case .jellyfin: jellyfin
            case .subsonic: subsonic
            case nil: nil
            }
        }
    }

    /// The fate of a queued stand of `itemId`. A stand queued under another
    /// server of its family waits for it, for a library id as for a title
    /// of Jellyfin or Subsonic: its id carries no server, and the one there
    /// now would take it or answer its absence. An entry without a server
    /// is from before the rule; a library id without one is kept on an
    /// absence answer when the server changed after it was queued.
    static func queueFate(itemId: String, entryServer: String?, queuedAt: Double?,
                          current: QueueServers, switchedAt: Double?) -> QueueFate {
        if let entryServer {
            return identity(of: entryServer) == current.address(of: itemId).map(identity(of:)) ? .send : .wait
        }
        guard ItemNamespace.of(itemId) == nil, let switchedAt else { return .send }
        return (queuedAt ?? 0) < switchedAt ? .sendKeptOnAbsence : .send
    }

    /// The server a stand of `itemId` is queued under: the one of its family
    /// now, none for a title without a server of its own.
    static func server(of itemId: String, in servers: QueueServers) -> String? {
        servers.address(of: itemId).map(identity(of:))
    }
}
