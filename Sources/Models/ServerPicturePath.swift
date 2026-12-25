// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The path shapes of the pictures an Audiobookshelf and a Jellyfin server
/// serve. The clients build them; what leaves the device or stands in a
/// public line asks here, since such an address carries no sign-in that
/// would give it away.
nonisolated enum ServerPicturePath {
    /// An item's cover (`api/items/<id>/cover`) or an author's image
    /// (`api/authors/<id>/image`).
    static func isAudiobookshelf(_ path: String) -> Bool {
        path.range(of: #"/api/items/[^/]+/cover$"#, options: .regularExpression) != nil
            || path.range(of: #"/api/authors/[^/]+/image$"#, options: .regularExpression) != nil
    }

    /// `Items/<id>/Images/<type>` and the indexed form
    /// `Items/<id>/Images/<type>/<index>`.
    static func isJellyfin(_ path: String) -> Bool {
        path.range(of: #"/Items/[^/]+/Images/[^/]+(/[0-9]+)?$"#, options: .regularExpression) != nil
    }

    /// Whether an address is a picture of such a server.
    static func holds(_ address: String) -> Bool { URL(string: address).map(holds) ?? false }

    static func holds(_ url: URL) -> Bool { isAudiobookshelf(url.path) || isJellyfin(url.path) }

    /// The one name of the server a picture lies on: its address up to the
    /// picture's path. Nil for any other address.
    static func server(of url: URL) -> String? {
        guard holds(url), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let picture = parts.percentEncodedPath.range(of: #"/(api/(items|authors)|Items)/[^/]+/(cover|image|Images/[^/]+(/[0-9]+)?)$"#,
                                                           options: .regularExpression) else { return nil }
        parts.percentEncodedPath = String(parts.percentEncodedPath[..<picture.lowerBound])
        return parts.url.flatMap(ServerHeaderRule.key)
    }

    /// The query names an access stood under in the addresses of earlier
    /// builds, in small letters.
    private static let accessNames: Set<String> = ["token", "apikey", "api_key"]

    /// The address of a server's picture without an access an earlier build
    /// put into it; every other address as it is.
    static func withoutAccess(_ url: URL) -> URL {
        guard holds(url), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = parts.queryItems else { return url }
        let kept = items.filter { !accessNames.contains($0.name.lowercased()) }
        guard kept.count != items.count else { return url }
        parts.setQuery(kept.isEmpty ? nil : kept)
        return parts.url ?? url
    }

    /// The same for a kept address; one without such an access keeps its
    /// spelling.
    static func withoutAccess(_ address: String) -> String {
        guard let url = URL(string: address) else { return address }
        let clean = withoutAccess(url)
        return clean == url ? address : clean.absoluteString
    }
}
