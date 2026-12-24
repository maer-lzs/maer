// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The map of areas. What Mär consists of and what each area needs.
///
/// It exists because the first screen used to be an Audiobookshelf login with
/// an emergency exit: nowhere did it say what Mär is, and the exit advertised
/// podcasts only, although THREE of five areas run without any account. The map
/// answers both at once, and it is the same list in two places (first run and
/// settings). One component, never two lists of the same thing.
///
/// Pure and Foundation-only on purpose: the states are derived facts, and a
/// derived fact belongs in a place a test can reach without a screen.
nonisolated enum SourceMapArea: String, CaseIterable, Identifiable, Sendable {
    case audiobooks
    case music
    case podcasts
    case radio
    case freeCatalogs

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .audiobooks: return "books.vertical"
        case .music: return "music.note"
        case .podcasts: return "mic"
        case .radio: return "dot.radiowaves.left.and.right"
        case .freeCatalogs: return "building.columns"
        }
    }
}

/// What the map knows about the user's servers. Hosts only. A display line
/// never carries credentials, the same rule the Pinchflat logging follows.
nonisolated struct SourceMapFacts: Equatable, Sendable {
    var absConnected = false
    var absServer = ""
    var subsonicConfigured = false
    var subsonicServer = ""
    var jellyfinConfigured = false
    var jellyfinServer = ""
    var gpodderConfigured = false
    /// The gpodder switch: credentials alone are no sync.
    var gpodderEnabled = false
    var gpodderServer = ""
    /// The Mär sync service: its standing and host, from the one reader the
    /// service's page reads too. Never credentials.
    var syncStanding: MaerSyncStanding = .notInUse
    var syncHost: String?
    /// The sign-in of the audiobook server could not be read at the start
    /// (the device not unlocked since it started): the stored address is
    /// not known, and the line must not name the placeholder.
    var absAccessUnread = false
    /// The same for the music servers: the sign-in of Subsonic or Jellyfin
    /// is stored but cannot be read yet.
    var musicAccessUnread = false

    init() {}
}

/// The one line of the map's Mär Sync row: what the service does for this
/// device, and whether it carries (the tick). Not a media area.
nonisolated enum SourceMapSyncLine {
    static func of(_ standing: MaerSyncStanding, host: String?) -> (text: String, connected: Bool) {
        let name = host ?? "Mär Sync"
        switch standing {
        case .carrying: return (String(localized: "Connected to \(name)"), true)
        case .notInUse: return (String(localized: "Not set up · tap to set up"), false)
        case .accessUnread:
            return (String(localized: "The access to the service cannot be read on this device right now, so nothing travels."), false)
        case .tokenRefused: return (String(localized: "Sign-in refused · tap to fix"), false)
        case .serviceOlder: return (String(localized: "The service is older than this app"), false)
        case .keyChangeOpen: return (String(localized: "New service key · tap to decide"), false)
        case .switchedOff: return (String(localized: "Syncing between devices is off"), false)
        case .failing(let status, _, _):
            return (ErrorSentence.with(String(localized: "The service is not answering properly."), code: status), false)
        case .silent: return (String(localized: "The service did not answer."), false)
        case .keyNotStored(let status):
            return (ErrorSentence.keyNotStored(status: status), false)
        }
    }
}

nonisolated enum SourceMapState: Equatable, Sendable {
    /// A server of the user's own answers for this area.
    case connected(host: String)
    /// Works, but is empty until a server is attached.
    case needsServer
    /// Works right away, no account at all.
    case ready
    /// Works right away AND is synced (the Mär sync service, or gpodder).
    case readySynced(host: String)
    /// The sign-in is stored but cannot be read until the device is unlocked.
    case accessUnread
}

extension SourceMapFacts {
    func state(of area: SourceMapArea) -> SourceMapState {
        switch area {
        case .audiobooks:
            if absAccessUnread { return .accessUnread }
            let host = SourceMap.host(from: absServer)
            return absConnected && !host.isEmpty ? .connected(host: host) : .needsServer
        case .music:
            // The line names one host: the Subsonic server when it is set
            // up, else Jellyfin. With both on, the tab asks both servers;
            // the line still names only the first. A music sign-in that
            // cannot be read yet says so, as the audiobooks do.
            if musicAccessUnread { return .accessUnread }
            if subsonicConfigured, case let host = SourceMap.host(from: subsonicServer), !host.isEmpty {
                return .connected(host: host)
            }
            if jellyfinConfigured, case let host = SourceMap.host(from: jellyfinServer), !host.isEmpty {
                return .connected(host: host)
            }
            return .needsServer
        case .podcasts:
            // The sync service, where it carries, carries the podcasts'
            // subscriptions, positions and feed access: the line names it.
            // Otherwise gpodder, only while its switch is on.
            if syncStanding == .carrying { return .readySynced(host: syncHost ?? "Mär Sync") }
            let host = SourceMap.host(from: gpodderServer)
            return gpodderConfigured && gpodderEnabled && !host.isEmpty ? .readySynced(host: host) : .ready
        case .radio, .freeCatalogs:
            return .ready
        }
    }
}

nonisolated enum SourceMap {
    /// Host of a stored server address, for the "connected with …" line.
    /// Strips scheme, path and, deliberately, any `user:pass@` part: a
    /// stored address may carry credentials, and a screen line must not.
    static func host(from urlString: String) -> String {
        var rest = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if let scheme = rest.range(of: "://") { rest = String(rest[scheme.upperBound...]) }
        if let slash = rest.firstIndex(of: "/") { rest = String(rest[..<slash]) }
        if let at = rest.lastIndex(of: "@") { rest = String(rest[rest.index(after: at)...]) }
        return rest
    }
}
