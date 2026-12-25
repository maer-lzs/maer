// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The id of a feed's episode as it leaves the app toward Siri, Shortcuts
/// and the device's search. An episode without a GUID is named by its
/// enclosure address (`rss:<feedKey>:<address>`), and a private feed's
/// enclosure often carries a token: such an id leaves as
/// `rss:<feedKey>:h:<hash>`. Every other id leaves as it is, so a shortcut
/// saved before keeps finding its episode. The hash is
/// `PodcastIdentity.stableHash`, the same on every launch and device.
nonisolated enum OutwardEpisodeId {
    static let hashed = "h:"

    static func of(_ guid: String) -> String {
        hashed(guid) { PodcastFeedAddress.isAddressWithAccess($0) }
    }

    /// The id for a text the person hands on: every address in it is
    /// hashed, with access or without. The feed's key and a GUID that is no
    /// address stay, so the episode can still be found by it.
    static func withoutAddress(_ guid: String) -> String {
        hashed(guid) { $0.contains("://") || PodcastFeedAddress.carriesAccess($0) }
    }

    private static func hashed(_ guid: String, when hides: (String) -> Bool) -> String {
        guard ItemNamespace.isRSS(guid), let space = ItemNamespace.of(guid) else { return guid }
        let rest = guid.dropFirst(space.count)
        guard let colon = rest.firstIndex(of: ":") else { return guid }
        let original = String(rest[rest.index(after: colon)...])
        guard hides(original) else { return guid }
        return "\(space)\(rest[..<colon]):\(hashed)\(PodcastIdentity.stableHash(original))"
    }

    /// Whether `id` names the episode with this guid: by the id that leaves,
    /// by the id of the app a shortcut saved before still holds, or by the
    /// hash an earlier build gave out for an id this one leaves open.
    static func names(_ id: String, guid: String) -> Bool { id == guid || id == of(guid) || id == hashed(guid) { _ in true } }
}

/// The title of a show as it leaves the app. A feed without a `<title>` is
/// named by its own address in the app; outward it is named by its host
/// alone, without the user, password, path and query the address may carry.
nonisolated enum OutwardShowTitle {
    static func of(title: String, feedURL: String) -> String {
        let address = feedURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty, title.trimmingCharacters(in: .whitespacesAndNewlines) == address else { return title }
        return host(of: address)
    }

    /// A title for a text the person hands on: each address in it is named
    /// by its host alone, whatever feed or episode it belongs to.
    static func withoutAddress(_ title: String) -> String {
        var out = title
        while let range = out.range(of: #"[a-zA-Z][a-zA-Z0-9+.-]*://\S*"#, options: .regularExpression) {
            // The host is cut before a fragment too, and names no scheme, so
            // the search ends.
            let named = host(of: String(out[range])).prefix { $0 != "#" }
            out.replaceSubrange(range, with: named.replacingOccurrences(of: "://", with: ""))
        }
        return out
    }

    /// The host of the address, without a user and password before it
    /// and without `www.`, the way the app names a feed's host.
    private static func host(of address: String) -> String {
        let afterUser = address.replacingOccurrences(of: #"^([a-zA-Z][a-zA-Z0-9+.-]*://)?[^/?#]*@"#,
                                                     with: "$1", options: .regularExpression)
        return PodcastIdentity.feedHost(afterUser)
    }
}
