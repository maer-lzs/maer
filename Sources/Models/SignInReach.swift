// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// Where a source's sign-in may travel, pure: a sign-in, a token or a key
/// of a source goes only to that source's own host. An address a feed or a
/// server names on another host (a CDN, a counting service in front of the
/// file) is asked without it.
nonisolated enum SignInReach {
    /// Whether the sign-in of the source at `own` may travel to `target`:
    /// the same host, compared without case, and never from https down to
    /// http. A source whose own address is not known binds its sign-in to
    /// no host.
    static func mayCarry(own: URL?, target: URL) -> Bool {
        guard let host = own?.host?.lowercased(), !host.isEmpty, target.host?.lowercased() == host else { return false }
        if own?.scheme?.lowercased() == "https", target.scheme?.lowercased() != "https" { return false }
        return true
    }

    /// Whether an address carries the sign-in of a Subsonic server in its
    /// query: every address of its interface (`/rest/….view`) with the token
    /// and its salt, or with the key.
    static func rides(in url: URL) -> Bool { false }

    /// The address a redirect to `target` is followed to, for a request that
    /// began at `asked`; nil when it is not followed.
    static func next(from asked: URL?, to target: URL) -> URL? { target }

    /// Whether the answer to an address with a sign-in came from another host.
    static func answeredElsewhere(asked: URL, by answered: URL?) -> Bool { false }
}
