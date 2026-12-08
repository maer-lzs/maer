// Mär — an audio player for self-hosted open ecosystems
// Copyright (C) 2026 Laurenz Schröder
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms apply — see LICENSE-ADDITIONAL-TERMS

import Foundation

/// How a typed server address is reached: encrypted, unencrypted inside a
/// private network or a mesh, or unencrypted across the open internet. Only
/// the last is said at the source and asked before a sign-in; inside a home
/// network or a mesh the person chose plain http on purpose.
///
/// Read from what is typed, by the one reading of an address (no scheme is
/// https). No name is looked up: a name that points to a home address from
/// inside the home counts as public, because nothing typed says otherwise.
nonisolated enum CleartextAddress {
    enum Reach: Equatable {
        case encrypted
        case privateOrMesh
        case `public`
    }

    /// An address that does not read is no request yet, and says nothing.
    static func reach(of typed: String) -> Reach {
        guard let url = ServerAddressSwitch.address(of: typed), url.scheme?.lowercased() == "http" else {
            return .encrypted
        }
        let host = (url.host ?? "").lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return insideHomeOrMesh(host) ? .privateOrMesh : .public
    }

    /// Whether a sign-in at this address asks first: a public address
    /// without the person's consent (`CleartextConsent`).
    static func asksBeforeSignIn(_ typed: String) -> Bool {
        reach(of: typed) == .public && !CleartextConsent.isGiven(typed)
    }

    /// The names of a home network that no public resolver answers, and the
    /// names of a Tailscale mesh. A real public ending (`.box`, `.de`) is
    /// none of them; `fritz.box` is the home network of a Fritz!Box.
    private static let homeSuffixes = [".lan", ".home", ".localdomain", ".home.arpa", ".internal",
                                       ".fritz.box", ".ts.net"]

    private static func insideHomeOrMesh(_ host: String) -> Bool {
        // The private ranges, link-local and `.local` stay written once.
        if LocalNetworkAccess.isLocal(host: host) { return true }
        if host == "localhost" || host == "::1" || host == "fritz.box" { return true }
        if homeSuffixes.contains(where: host.hasSuffix) { return true }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        let parts = labels.compactMap { Int($0) }
        if labels.count == 4, parts.count == 4, parts.allSatisfy({ (0...255).contains($0) }) {
            // Loopback, and 100.64.0.0/10, the shared range meshes use.
            return parts[0] == 127 || (parts[0] == 100 && (64...127).contains(parts[1]))
        }
        // A name without a dot cannot resolve publicly.
        return !host.contains(".") && !host.contains(":")
    }
}
