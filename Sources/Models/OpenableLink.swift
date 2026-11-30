// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// A link from remote data (a feed, a catalogue, a station's record, even an
/// address the app builds from such data) that a button may open in the
/// browser or a share may hand on: http or https, with a host, without user
/// or password. Any other is no button at all; cut down it might lead to a
/// page the data did not name. An address the app builds for the system
/// itself goes through `LocalAddress` instead.
nonisolated enum OpenableLink {
    static func url(_ text: String) -> URL? {
        guard let url = URL(string: text),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil else { return nil }
        return url
    }

    /// The same rule for an address already made.
    static func url(_ url: URL?) -> URL? { url.flatMap { Self.url($0.absoluteString) } }
}
