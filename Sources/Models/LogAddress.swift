// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// The address of a feed, a stream or a cover as a line of the log names it,
/// the one place for it: the host, and a short hash of the whole address that
/// tells two of one host apart. Access can stand in the query, in the path or
/// before the host under a name no list knows, so none of them is written. The
/// hash is the `addr` of `PodcastIdentity.addressLine`. The page the person
/// reads shows the address (`PodcastIdentity.shownFeedAddress`).
nonisolated enum LogAddress {
    static func of(_ raw: String) -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let hash = PodcastIdentity.stableHash(raw).prefix(8)
        let scheme = text.range(of: "://").map { String(text[..<$0.upperBound]) } ?? ""
        let whole = text.dropFirst(scheme.count)
        let authority = whole.prefix { $0 != "/" && $0 != "?" && $0 != "#" }
        let host = authority.split(separator: "@", omittingEmptySubsequences: false).last ?? ""
        // A password can hold the sign that ends a host. What stands there as
        // the host is then a part of the sign-in, and it is not named.
        let cutInTheSignIn = host.contains(":") && !host.hasPrefix("[")
            && (host.drop { $0 != ":" }.dropFirst().contains { !$0.isNumber } || whole.dropFirst(authority.count).contains("@"))
        return "\(scheme)\(cutInTheSignIn ? "" : host)/… addr=\(hash)"
    }
}
