// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The id of a title as a line of the log names it, the one place that
/// decides whether it can be read. An episode without a guid is named by its
/// audio address (`rss:<feedKey>:<address>`), and a private feed's address
/// often carries access: such an id is written as `rss:<feedKey>:h:<hash>`,
/// the form of `OutwardEpisodeId`. An address is hidden for being one, since
/// access can stand in it under a name `PodcastFeedAddress.carriesAccess`
/// does not know; access written without `://` is found by that rule. Every
/// other id stays as it is, so the log can be read. The key of a choice
/// (`playbackRate.<id>`) is asked the same way.
nonisolated enum LogId {
    static func of(_ id: String) -> String {
        if let address = id.range(of: "[A-Za-z][A-Za-z0-9+.-]*://", options: .regularExpression) {
            return hiding(id, from: address.lowerBound)
        }
        let own = ownPart(of: id)
        return PodcastFeedAddress.carriesAccess(String(id[own...])) ? hiding(id, from: own) : id
    }

    private static func hiding(_ id: String, from start: String.Index) -> String {
        "\(id[..<start])\(OutwardEpisodeId.hashed)\(PodcastIdentity.stableHash(String(id[start...])))"
    }

    /// Where the title's own part begins: behind the namespace, and for an
    /// episode of a feed behind the key of its feed too.
    private static func ownPart(of id: String) -> String.Index {
        guard let space = ItemNamespace.of(id) else { return id.startIndex }
        let rest = id.index(id.startIndex, offsetBy: space.count)
        guard ItemNamespace.isRSS(id), let colon = id[rest...].firstIndex(of: ":") else { return rest }
        return id.index(after: colon)
    }
}
